import SwiftUI
import TerminalKit

extension TerminalTab {
    var canRecord: Bool { !isPaused && !recordingOverflow }

    var status: String {
        if recordingOverflow { return "Recording stopped" }
        if isPaused { return "Recording paused" }
        if writeFailed { return "Check recording" }
        if isUntracked { return "Not tracked" }
        return "Recording"
    }

    func show(_ message: String) {
        noticeTask?.cancel()
        notice = message
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { self?.notice = nil }
        }
    }

    private func submit(_ action: TerminalOutput.Action) -> Bool {
        guard terminal.output.enqueue(action) else {
            show("Recorder unavailable. Action not recorded.")
            return false
        }
        return true
    }

    func togglePause() {
        guard submit(.pause(!isPaused)) else { return }
        isPaused.toggle()
        if isPaused { undoManager?.removeAllActions(withTarget: self) }
        notice = nil
    }

    func saveSelection() {
        guard canRecord else { return }
        guard let text = terminal.selection, !text.isEmpty else {
            show("Select terminal text first")
            return
        }
        guard text.utf8.count <= 1024 * 1024 else {
            show("Select at most 1 MiB")
            return
        }
        _ = submit(.evidence(text))
    }

    func highlight(input: Bool) {
        guard let command = lastCommand else { return }
        setMark(
            id: command.id, input: input, enabled: true, title: String(command.command.prefix(80)))
    }

    private func setMark(id: String, input: Bool, enabled: Bool, title: String) {
        let key = id + (input ? ".input" : ".output")
        guard canRecord, marks.contains(key) != enabled,
            submit(.mark(id: id, input: input, enabled: enabled))
        else { return }
        if enabled { marks.insert(key) } else { marks.remove(key) }
        terminal.markCommand(id: id, input: input, enabled: enabled)
        show(enabled ? "Highlighted: \(title)" : "Highlight removed")
        undoManager?.registerUndo(withTarget: self) { target in
            target.setMark(id: id, input: input, enabled: !enabled, title: title)
        }
        undoManager?.setActionName("Highlight")
    }

    func sendToFindings(_ notes: NotesModel?) {
        guard canRecord, let command = lastCommand, let notes,
            notes.appendFinding(command)
        else { return }
        if submit(.sentToNotes(command.id)) { show("Sent to Findings") }
    }
}

struct RecordingBar: View {
    let tab: TerminalTab
    let notes: NotesModel?
    @Binding var showActions: Bool
    @Environment(\.undoManager) private var undoManager

    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(indicator).frame(width: 7, height: 7)
            Text(tab.status).font(.system(.caption, design: .monospaced)).fixedSize()
            Button(tab.isPaused ? "Resume" : "Pause") { tab.togglePause() }
                .disabled(tab.recordingOverflow)
            Spacer(minLength: 0)
            Button {
                showActions.toggle()
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.medium))
                    .frame(width: 36, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Evidence actions")
            .help("Evidence actions")
            .anchorPreference(key: ActionButtonAnchor.self, value: .bounds) { $0 }
            Button("Send to Findings", systemImage: "note.text.badge.plus") {
                tab.sendToFindings(notes)
            }
            .buttonStyle(PrimaryActionStyle())
            .disabled(!tab.canRecord || tab.lastCommand == nil || notes == nil)
            .help("Send to Findings (⌃⌘A)")
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(theme.surface)
        .overlay(alignment: .topTrailing) {
            if let notice = tab.notice {
                Text(notice).font(.caption).lineLimit(2)
                    .padding(8)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 2))
                    .padding(.trailing, 10)
                    .alignmentGuide(.top) { $0[.bottom] + 8 }
                    .allowsHitTesting(false)
            }
        }
        .onAppear { tab.undoManager = undoManager }
        .onChange(of: undoManager) { _, manager in tab.undoManager = manager }
    }

    private var indicator: Color {
        if tab.recordingOverflow || tab.writeFailed { return .orange }
        return tab.isPaused || tab.isUntracked ? .gray : Color(rgb: theme.palette.ansi[9])
    }
}

struct ActionButtonAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

struct EvidenceMenu: View {
    let tab: TerminalTab
    let dismiss: () -> Void
    @Environment(\.appTheme) private var theme
    @State private var hovered: String?
    @FocusState private var focused: Bool

    var body: some View {
        let hasSelection = tab.terminal.selection?.isEmpty == false
        VStack(alignment: .leading, spacing: 0) {
            action("Highlight input", enabled: tab.canRecord && tab.lastCommand != nil) {
                tab.highlight(input: true)
            }
            action("Highlight output", enabled: tab.canRecord && tab.lastCommand != nil) {
                tab.highlight(input: false)
            }
            if hasSelection {
                action("Save selection as evidence", enabled: tab.canRecord) {
                    tab.saveSelection()
                }
            }
        }
        .fixedSize()
        .padding(6)
        .foregroundStyle(Color(rgb: theme.palette.text))
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 2))
        .shadow(color: .black.opacity(0.24), radius: 10, y: 3)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onExitCommand { dismiss() }
    }

    private func action(_ title: String, enabled: Bool, perform: @escaping () -> Void) -> some View
    {
        Button {
            dismiss()
            perform()
        } label: {
            Text(title)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            hovered == title ? theme.accent.opacity(0.15) : .clear,
            in: RoundedRectangle(cornerRadius: 2)
        )
        .onHover { inside in hovered = inside ? title : nil }
        .disabled(!enabled)
    }

}

struct RecordingButtons: View {
    let tab: TerminalTab?
    let notes: NotesModel?

    var body: some View {
        let canMark = tab?.canRecord == true && tab?.lastCommand != nil
        action("Highlight Input", "highlighter", "i", canMark) { tab?.highlight(input: true) }
        action("Highlight Output", "text.alignleft", "o", canMark) {
            tab?.highlight(input: false)
        }
        action("Save Selection as Evidence", "bookmark", "e", tab?.canRecord == true) {
            tab?.saveSelection()
        }
        action("Send to Findings", "note.text.badge.plus", "a", canMark && notes != nil) {
            tab?.sendToFindings(notes)
        }
        let paused = tab?.isPaused == true
        action(
            paused ? "Resume Recording" : "Pause Recording",
            paused ? "play.fill" : "pause.fill",
            "p", tab?.recordingOverflow == false
        ) { tab?.togglePause() }
    }

    @ViewBuilder private func action(
        _ name: String, _ icon: String, _ key: KeyEquivalent,
        _ enabled: Bool, perform: @escaping () -> Void
    ) -> some View {
        Button(name, systemImage: icon, action: perform)
            .disabled(!enabled)
            .keyboardShortcut(key, modifiers: [.control, .command])
    }
}
