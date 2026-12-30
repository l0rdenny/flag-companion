import SwiftUI

/// The row of terminal tabs with a + button. Double-clicking a tab renames it.
struct TerminalTabBar: View {
    let workspace: ChallengeWorkspace

    @Environment(\.appTheme) private var theme

    var body: some View {
        WorkspaceTabs(
            ids: workspace.tabs.map(\.id), selection: workspace.selectedTabID,
            title: { id in workspace.tabs.first { $0.id == id }?.name ?? "Terminal" },
            select: { workspace.selectedTabID = $0 }, reorder: workspace.reorderTabs
        ) { id in
            if let tab = workspace.tabs.first(where: { $0.id == id }) {
                TerminalTabButton(tab: tab, workspace: workspace)
            }
        } add: {
            Button("New Tab", systemImage: "plus") { workspace.openTab() }
                .help("New Tab (⌘T)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(theme.surface)
    }
}

private struct TerminalTabButton: View {
    let tab: TerminalTab
    let workspace: ChallengeWorkspace
    @Environment(\.appTheme) private var theme
    @State private var isRenaming = false
    @State private var draftName = ""

    private var isSelected: Bool { workspace.selectedTabID == tab.id }

    var body: some View {
        WorkspaceTab(name: tab.name, selected: isSelected, close: { workspace.requestClose(tab) }) {
            HStack(spacing: 4) {
                WorkspaceTabNumber(selected: isSelected)
                if tab.recordingOverflow {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .accessibilityLabel("Recording stopped")
                        .help("Recording stopped. Open a new tab to record again.")
                } else {
                    Circle()
                        .fill(
                            tab.isPaused
                                ? Color.gray
                                : tab.writeFailed ? .orange : Color(rgb: theme.palette.ansi[9])
                        )
                        .frame(width: 7, height: 7)
                        .accessibilityLabel(tab.status)
                    if tab.isUntracked {
                        Image(systemName: "eye.slash")
                            .accessibilityLabel("Not tracked")
                            .help("Full-screen output is excluded from the session log.")
                    }
                }
                TabTitle(tab: tab, isRenaming: $isRenaming, draftName: $draftName)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                draftName = tab.name
                isRenaming = true
            }
            .onTapGesture { workspace.selectedTabID = tab.id }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { workspace.selectedTabID = tab.id }
        }
    }
}

private struct TabTitle: View {
    let tab: TerminalTab
    @Binding var isRenaming: Bool
    @Binding var draftName: String

    var body: some View {
        if isRenaming {
            TextField("Tab name", text: $draftName)
                .textFieldStyle(.plain)
                .frame(minWidth: 20)
                .onSubmit(commitRename)
                .onExitCommand { isRenaming = false }
        } else {
            Text(tab.name).lineLimit(1)
        }
    }

    private func commitRename() {
        tab.name = TabName.renamed(tab.name, to: draftName)
        isRenaming = false
    }
}

/// Rules for renaming a tab: surrounding spaces are dropped and an empty name
/// keeps the old one.
nonisolated enum TabName {
    static func renamed(_ current: String, to typed: String) -> String {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? current : trimmed
    }
}
