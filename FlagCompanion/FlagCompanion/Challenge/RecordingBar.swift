import SwiftUI
import TerminalKit

extension TerminalTab {
    var canRecord: Bool { !isPaused && !recordingOverflow }

    var status: String {
        if recordingOverflow { return "Recording stopped" }
        if isPaused { return "Recording paused" }
        if writeFailed { return "Check recording" }
        return notice ?? "Recording"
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
        setMark(id: command.id, input: input, enabled: true, title: String(command.command.prefix(80)))
    }

    private func setMark(id: String, input: Bool, enabled: Bool, title: String) {
        let key = id + (input ? ".input" : ".output")
        guard canRecord, marks.contains(key) != enabled,
            submit(.mark(id: id, input: input, enabled: enabled)) else { return }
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
            notes.appendFinding(command) else { return }
        if submit(.sentToNotes(command.id)) { show("Sent to Findings") }
    }
}

struct RecordingBar: View {
    let tab: TerminalTab
    let notes: NotesModel?
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        HStack(spacing: 10) {
            RecordingButtons(tab: tab, notes: notes, menu: false)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
            Spacer(minLength: 4)
            Text(tab.status)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .onAppear { tab.undoManager = undoManager }
        .onChange(of: undoManager) { _, manager in tab.undoManager = manager }
    }
}

struct RecordingButtons: View {
    let tab: TerminalTab?
    let notes: NotesModel?
    let menu: Bool

    var body: some View {
        let canMark = tab?.canRecord == true && tab?.lastCommand != nil
        action("Highlight Input", "highlighter", "i", canMark) { tab?.highlight(input: true) }
        action("Highlight Output", "text.alignleft", "o", canMark) {
            tab?.highlight(input: false)
        }
        action("Save Selection as Evidence", "bookmark", "e", tab?.canRecord == true) { tab?.saveSelection() }
        action("Send to Findings", "note.text.badge.plus", "a", canMark && notes != nil) {
            tab?.sendToFindings(notes)
        }
        let paused = tab?.isPaused == true
        action(paused ? "Resume Recording" : "Pause Recording", paused ? "play.fill" : "pause.fill",
            "p", tab?.recordingOverflow == false) { tab?.togglePause() }
    }

    @ViewBuilder private func action(_ name: String, _ icon: String, _ key: KeyEquivalent,
        _ enabled: Bool, perform: @escaping () -> Void) -> some View {
        let button = Button(name, systemImage: icon, action: perform).disabled(!enabled)
        if menu {
            button.keyboardShortcut(key, modifiers: [.control, .command])
        } else {
            button.help(name)
        }
    }
}
