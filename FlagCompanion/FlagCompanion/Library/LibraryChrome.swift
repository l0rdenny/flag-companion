import ChallengeLibrary
import SwiftUI

/// Lists metadata files the scan could not read, so a broken file is visible
/// instead of the CTF or challenge silently disappearing.
struct LibraryProblemsBar: View {
    let problems: [LibraryProblem]

    var body: some View {
        if !problems.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label("Some folders were skipped", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                ForEach(problems, id: \.file) { problem in
                    Text("\(problem.file.path) — \(problem.reason)")
                        .font(.caption)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.bar)
        }
    }
}

/// File menu items for the library, with the shortcuts from the spec.
struct LibraryCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.challengeWorkspace) private var workspace
    let model: LibraryModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New CTF") {
                beginCreation(.ctf)
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("New Challenge") {
                let selected = model.selectedChallengeFolder?.deletingLastPathComponent()
                if let folder = selected ?? model.scan.ctfs.first?.folder {
                    beginCreation(.challenge(folder))
                }
            }
            .keyboardShortcut("n")
            .disabled(!model.canCreateChallenge)
            Divider()
            Button("Open Root Folder in Finder") { model.openRootFolderInFinder() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Button("Choose Root Folder…") { model.chooseRootFolder() }
                .disabled(model.activeChallengeFolder != nil)
        }
        CommandMenu("Challenge") {
            Button("Mark as Solved and Record Flag…") { model.beginRecordingFlag() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(model.activeChallengeFolder != nil || model.selectedChallenge == nil)
            Divider()
            Button("Move to Trash…") { model.beginTrashingSelectedChallenge() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(model.activeChallengeFolder != nil || model.selectedChallenge == nil)
        }
    }

    private func beginCreation(_ target: LibraryCreation) {
        if model.activeChallengeFolder != nil {
            guard let workspace else { return }
            workspace.requestLeave()
            guard workspace.isLeaving else { return }
        } else {
            openWindow(id: "library")
        }
        model.creation = target
    }
}
