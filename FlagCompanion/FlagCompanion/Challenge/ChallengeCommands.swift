import ChallengeLibrary
import SwiftUI
import TerminalKit

/// Terminal commands are available only while a challenge is visible.
struct ChallengeCommands: Commands {
    @FocusedValue(\.challengeWorkspace) private var workspace

    @FocusedBinding(\.notesVisible) private var notesVisible

    private func showNoteTab(_ tab: String) {
        notesVisible = true
        workspace?.notes?.select(tab)
    }

    private func canSelect(_ position: Int) -> Bool {
        guard let workspace else { return false }
        return position == 8 ? !workspace.tabs.isEmpty : workspace.tabs.indices.contains(position)
    }

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Divider()
            Button("New Tab") { workspace?.openTab() }
                .keyboardShortcut("t")
                .disabled(workspace == nil)
            // Listed before the system "Close" item, so ⌘W closes the tab while a
            // challenge is visible and the window otherwise.
            Button("Close Tab") { workspace?.requestCloseSelectedTab() }
                .keyboardShortcut("w")
                .disabled(workspace?.selectedTab == nil)
        }
        CommandGroup(after: .toolbar) {
            Button(notesVisible == true ? "Hide Notes" : "Show Notes") {
                notesVisible = !(notesVisible ?? false)
            }
            .keyboardShortcut("n", modifiers: [.command, .option])
            .disabled(notesVisible == nil)
            Divider()
            ForEach(0..<9, id: \.self) { position in
                Button("Show Tab \(position + 1)") { workspace?.selectTab(atPosition: position) }
                    .keyboardShortcut(KeyEquivalent(Character("\(position + 1)")))
                    .disabled(!canSelect(position))
            }
            Divider()
            Button("Show Context") { showNoteTab("context") }
                .keyboardShortcut("1", modifiers: [.command, .option])
                .disabled(workspace?.notes == nil)
            Button("Show Findings") { showNoteTab("findings") }
                .keyboardShortcut("2", modifiers: [.command, .option])
                .disabled(workspace?.notes == nil)
            Button("Show Screenshots") { showNoteTab(ChallengeNotes.screenshotsTab) }
                .keyboardShortcut("3", modifiers: [.command, .option])
                .disabled(workspace?.notes == nil)
        }
        CommandGroup(after: .pasteboard) {
            Button("Find in Terminal…") { workspace?.searchRequest = UUID() }
                .keyboardShortcut("f")
                .disabled(workspace?.selectedScreen == nil)
        }
        CommandMenu("Terminal") {
            Button("Clear Screen") {
                workspace?.searchRequest = nil
                workspace?.selectedScreen?.clearScreen()
            }
            .keyboardShortcut("k")
            .disabled(workspace?.selectedScreen == nil || workspace?.selectedTab?.isUntracked == true)
            Divider()
            RecordingButtons(tab: workspace?.selectedTab, notes: workspace?.notes)
        }
        CommandGroup(after: .windowArrangement) {
            Button("Back to Library") { workspace?.requestLeave() }
                .keyboardShortcut("[")
                .disabled(workspace == nil)
        }
    }
}
