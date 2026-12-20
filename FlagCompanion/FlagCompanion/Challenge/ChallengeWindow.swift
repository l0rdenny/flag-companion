import ChallengeLibrary
import SwiftUI
import LogStore

extension FocusedValues {
    /// The workspace of the challenge window in front, read by the menu commands.
    @Entry var challengeWorkspace: ChallengeWorkspace?
}

/// A challenge window: terminal tabs on the left, notes on the right.
struct ChallengeWindow: View {
    let library: LibraryModel
    let challengeFolder: URL
    @State private var budget: StorageBudget?

    init(challengeFolder: URL, library: LibraryModel) {
        self.challengeFolder = challengeFolder
        self.library = library
    }

    var body: some View {
        Group {
            if let budget {
                OpenChallenge(challengeFolder: challengeFolder, library: library, budget: budget)
            } else {
                ProgressView("Checking challenge storage…")
            }
        }
        .task {
            guard budget == nil else { return }
            let limit = library.challenge(at: challengeFolder)?.metadata.storageLimitBytes ?? StorageBudget.defaultLimit
            budget = await Task.detached { [challengeFolder] in
                StorageBudget(folder: challengeFolder, limit: limit)
            }.value
        }
    }
}

private struct OpenChallenge: View {
    let library: LibraryModel
    @State private var workspace: ChallengeWorkspace
    @State private var notes: NotesModel
    @Environment(\.scenePhase) private var phase
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    init(challengeFolder: URL, library: LibraryModel, budget: StorageBudget) {
        self.library = library
        let model = NotesModel(challengeFolder: challengeFolder, library: library, budget: budget)
        _workspace = State(initialValue: ChallengeWorkspace(challengeFolder: challengeFolder, budget: budget, notes: model))
        _notes = State(initialValue: model)
    }

    var body: some View {
        HSplitView {
            TerminalArea(workspace: workspace)
                .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
            NotesPanel(notes: notes)
                .frame(minWidth: 240, idealWidth: 340, maxWidth: 700, maxHeight: .infinity)
        }
        .navigationTitle(challenge?.metadata.name ?? workspace.challengeFolder.lastPathComponent)
        .navigationSubtitle(challenge?.metadata.category ?? "")
        .toolbar {
            ToolbarItem {
                StorageMenu(workspace: workspace) {
                    workspace.expandStorage(using: library)
                    notes.saveNow()
                }
            }
            ToolbarItem(placement: .navigation) {
                Button("Library", systemImage: "chevron.backward") { workspace.requestLeave() }
                    .help("Back to Library (⌘[)")
            }
        }
        .focusedSceneValue(\.challengeWorkspace, workspace)
        .onAppear { if workspace.tabs.isEmpty { workspace.openTab() } }
        .onChange(of: phase) { _, phase in
            if phase == .active { Task.detached { [budget = workspace.budget] in budget.refresh() } }
        }
        .onDisappear { workspace.closeAllTabs() }
        // The challenge went to the Trash, from the library or from Finder.
        .onChange(of: workspace.isLeaving) { _, isLeaving in
            guard isLeaving else { return }
            openWindow(id: "library")
            dismiss()
        }
        .onChange(of: challenge == nil) { _, isGone in if isGone { dismiss() } }
        .frame(minWidth: 760, minHeight: 420)
    }

    private var challenge: LibraryChallenge? { library.challenge(at: workspace.challengeFolder) }
}
