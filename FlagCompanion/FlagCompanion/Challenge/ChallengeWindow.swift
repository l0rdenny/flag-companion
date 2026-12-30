import ChallengeLibrary
import LogStore
import SwiftUI

extension FocusedValues {
    /// The active challenge, read by the menu commands.
    @Entry var challengeWorkspace: ChallengeWorkspace?
    @Entry var notesVisible: Binding<Bool>?
}

/// The challenge screen: terminal tabs on the left, notes on the right.
struct ChallengeWindow: View {
    let library: LibraryModel
    let challengeFolder: URL
    @State private var budget: StorageBudget?
    @State private var restored: RestoredTerminals?

    init(challengeFolder: URL, library: LibraryModel) {
        self.challengeFolder = challengeFolder
        self.library = library
    }

    var body: some View {
        Group {
            if let budget {
                OpenChallenge(
                    challengeFolder: challengeFolder, library: library, budget: budget,
                    restored: restored)
            } else {
                ProgressView("Checking challenge storage…")
            }
        }
        .task {
            guard budget == nil else { return }
            restored = await ChallengeWorkspace.restoration(for: challengeFolder)
            guard !Task.isCancelled else { return }
            let limit =
                library.challenge(at: challengeFolder)?.metadata.storageLimitBytes
                ?? StorageBudget.defaultLimit
            let result = await Task.detached { [challengeFolder] in
                StorageBudget(folder: challengeFolder, limit: limit)
            }.value
            guard !Task.isCancelled else { return }
            budget = result
        }
    }
}

private struct OpenChallenge: View {
    let library: LibraryModel
    @Environment(\.appTheme) private var theme
    let restored: RestoredTerminals?
    @State private var workspace: ChallengeWorkspace
    @SceneStorage("workspace.notesVisible") private var notesVisible = true
    @State private var notes: NotesModel
    @Environment(\.scenePhase) private var phase

    init(
        challengeFolder: URL, library: LibraryModel, budget: StorageBudget,
        restored: RestoredTerminals?
    ) {
        self.restored = restored
        self.library = library
        let model = NotesModel(challengeFolder: challengeFolder, library: library, budget: budget)
        _workspace = State(
            initialValue: ChallengeWorkspace(
                challengeFolder: challengeFolder, budget: budget, notes: model))
        _notes = State(initialValue: model)
    }

    var body: some View {
        HSplitView {
            TerminalArea(workspace: workspace)
                .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    Rectangle().strokeBorder(Color(rgb: theme.palette.edge))
                        .allowsHitTesting(false)
                }
            if notesVisible {
                NotesPanel(notes: notes)
                    .frame(minWidth: 240, idealWidth: 340, maxWidth: 700, maxHeight: .infinity)
                    .overlay {
                        Rectangle().strokeBorder(Color(rgb: theme.palette.edge))
                            .allowsHitTesting(false)
                    }
            }
        }
        .navigationTitle(title)
        .toolbarBackground(theme.surface, for: .windowToolbar)
        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 12) {
                    Button {
                        workspace.requestLeave()
                    } label: {
                        Image(systemName: "chevron.backward").font(.body.weight(.semibold))
                            .frame(width: 30, height: 30)
                            .background(
                                theme.base.opacity(0.65), in: RoundedRectangle(cornerRadius: 2)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Back to Library")
                    .help("Back to Library (⌘[)")
                    HStack(spacing: 8) {
                        Image(systemName: "flag").foregroundStyle(theme.accent)
                        Text(ctfName).foregroundStyle(Color(rgb: theme.palette.secondary))
                        Text("/").foregroundStyle(Color(rgb: theme.palette.secondary))
                        Text(title).font(.system(.headline, design: .monospaced)).layoutPriority(1)
                    }
                    .lineLimit(1)
                    .help("\(ctfName) / \(title) · \(challenge?.metadata.category ?? "")")
                }
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarSpacer(.flexible, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 14) {
                    StorageMenu(workspace: workspace) {
                        workspace.expandStorage(using: library)
                        notes.saveNow()
                    }
                    Button {
                        notesVisible.toggle()
                    } label: {
                        Label("Notes", systemImage: "sidebar.right")
                            .labelStyle(.titleAndIcon)
                            .padding(.horizontal, 11).padding(.vertical, 6)
                            .background(
                                notesVisible ? Color.primary.opacity(0.09) : .clear,
                                in: RoundedRectangle(cornerRadius: 2)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(notesVisible ? "Hide Notes" : "Show Notes")
                    .keyboardShortcut("0", modifiers: [.command, .option])
                }
                .fixedSize()
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .onChange(of: notes.failureMessage) { _, message in
            if message != nil { notesVisible = true }
        }
        .focusedSceneValue(\.challengeWorkspace, workspace)
        .focusedSceneValue(\.notesVisible, $notesVisible)
        .onAppear { workspace.openInitialTabs(restored) }
        .onChange(of: phase) { _, phase in
            if phase == .active {
                Task.detached { [budget = workspace.budget] in budget.refresh() }
            }
        }
        .onDisappear { workspace.saveAndCloseTabs() }
        .onChange(of: workspace.isLeaving) { _, leaving in
            if leaving { library.returnToLibrary() }
        }
        .onChange(of: challenge == nil) { _, isGone in
            if isGone { library.returnToLibrary() }
        }
        .frame(minWidth: 760, minHeight: 420)
    }

    private var title: String {
        challenge?.metadata.name ?? workspace.challengeFolder.lastPathComponent
    }

    private var ctfName: String {
        let folder = workspace.challengeFolder.deletingLastPathComponent()
        return library.scan.ctfs.first { $0.folder == folder }?.metadata.name
            ?? folder.lastPathComponent
    }

    private var challenge: LibraryChallenge? { library.challenge(at: workspace.challengeFolder) }
}
