import SwiftUI
import TerminalKit

/// The tab bar and the terminals below it. Every terminal stays in the view
/// hierarchy and only the selected one is visible, so programs keep running and
/// keep their screen when another tab is shown.
struct TerminalArea: View {
    let workspace: ChallengeWorkspace
    @Environment(\.terminalTheme) private var terminalTheme
    @State private var showActions = false

    var body: some View {
        VStack(spacing: 0) {
            TerminalTabBar(workspace: workspace)
            if let request = workspace.searchRequest, let screen = workspace.selectedScreen,
               let tab = workspace.selectedTab {
                TerminalFindBar(screen: screen, request: request) {
                    workspace.searchRequest = nil
                    tab.terminal.focus()
                }
                .id(tab.id)
            }
            Divider()
            ZStack {
                ForEach(workspace.tabs) { tab in
                    TerminalHost(
                        terminal: tab.terminal, isActive: tab.id == workspace.selectedTabID)
                }
                if let terminal = workspace.selectedTab?.terminal as? SwiftTermTerminal {
                    TerminalScrollbar(terminal: terminal, color: terminalTheme.accent)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                if workspace.tabs.isEmpty {
                    NoTerminalsView(workspace: workspace)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let tab = workspace.selectedTab {
                Divider()
                RecordingBar(tab: tab, notes: workspace.notes, showActions: $showActions).id(tab.id)
            }
        }
        .onChange(of: workspace.selectedTabID) { showActions = false }
        .overlayPreferenceValue(ActionButtonAnchor.self) { anchor in
            if showActions, let anchor, let tab = workspace.selectedTab {
                GeometryReader { geometry in
                    let button = geometry[anchor]
                    ZStack(alignment: .topLeading) {
                        Color.clear.contentShape(Rectangle()).onTapGesture {
                            showActions = false
                            tab.terminal.focus()
                        }
                        EvidenceMenu(tab: tab) {
                            showActions = false
                            tab.terminal.focus()
                        }
                        .alignmentGuide(.leading) { $0.width / 2 - button.midX }
                        .alignmentGuide(.top) { $0.height - button.minY + 4 }
                    }
                    .frame(
                        width: geometry.size.width, height: geometry.size.height,
                        alignment: .topLeading)
                }
            }
        }
    }
}

private struct NoTerminalsView: View {
    let workspace: ChallengeWorkspace

    var body: some View {
        ContentUnavailableView {
            Label("No Terminals", systemImage: "terminal")
        } actions: {
            Button("New Tab") { workspace.openTab() }
        }
    }
}

/// Puts a terminal's AppKit view into SwiftUI and gives it keyboard focus
/// when its tab becomes the selected one.
private struct TerminalHost: NSViewRepresentable {
    let terminal: any TerminalEmulating
    let isActive: Bool
    @Environment(\.terminalTheme) private var theme

    @AppStorage("appearance.fontFamily") private var family = ""
    @AppStorage("appearance.fontSize") private var size = 13

    func makeNSView(context: Context) -> NSView {
        terminal.view
    }

    func updateNSView(_ view: NSView, context: Context) {
        let font = TerminalFont(family: family, size: size)
        if context.coordinator.font != font, let swiftTerm = terminal as? SwiftTermTerminal {
            swiftTerm.applyFont(font.resolved)
            context.coordinator.font = font
        }
        if context.coordinator.theme != theme, let swiftTerm = terminal as? SwiftTermTerminal {
            let palette = theme.palette
            swiftTerm.applyColors(
                background: NSColor(rgb: palette.terminal),
                foreground: NSColor(rgb: palette.text),
                cursor: NSColor(rgb: palette.cursor),
                selection: NSColor(rgb: palette.selection), ansi: palette.ansi)
            context.coordinator.theme = theme
        }
        view.isHidden = !isActive
        guard isActive, !context.coordinator.wasActive else {
            context.coordinator.wasActive = isActive
            return
        }
        context.coordinator.wasActive = true
        // The view may not be in a window yet on the first update; focus on the next turn.
        DispatchQueue.main.async { terminal.focus() }
    }

    func makeCoordinator() -> FocusTracker { FocusTracker() }

    final class FocusTracker {
        var font: TerminalFont?
        var theme: AppTheme?
        var wasActive = false
    }
}

private struct TerminalScrollbar: View {
    let terminal: SwiftTermTerminal
    let color: Color

    var body: some View {
        let state = terminal.scrollState
        if state.fraction < 1 {
            ThemedScrollbar(
                fraction: state.fraction, progress: state.progress, color: color,
                scroll: terminal.scroll)
        }
    }
}

private struct TerminalFindBar: View {
    let screen: any TerminalScreen
    let request: UUID
    let close: () -> Void
    @State private var query = ""
    @State private var missing = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            TextField("Find in terminal", text: $query)
                .focused($focused)
                .onSubmit { find(backwards: false) }
                .onChange(of: query) {
                    screen.endSearch()
                    missing = false
                }
            if missing { Text("No match").foregroundStyle(.secondary) }
            ControlGroup {
                Button("Previous", systemImage: "chevron.up") { find(backwards: true) }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                Button("Next", systemImage: "chevron.down") { find(backwards: false) }
                    .keyboardShortcut("g")
            }
            .labelStyle(.iconOnly)
            .disabled(query.isEmpty)
            Button("Done", action: close)
        }
        .padding(8)
        .onChange(of: request, initial: true) { focused = true }
        .onExitCommand(perform: close)
        .onDisappear { screen.endSearch() }
    }

    private func find(backwards: Bool) {
        guard !query.isEmpty else { return }
        missing = !screen.find(query, backwards: backwards)
    }
}
