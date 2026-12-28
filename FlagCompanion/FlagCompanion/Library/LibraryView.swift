import ChallengeLibrary
import SwiftUI

/// The home screen: every CTF in the root folder with its challenges.
struct LibraryView: View {
    @Bindable var model: LibraryModel
    @Environment(\.appTheme) private var theme
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        LibraryBrowser(model: model)
            .safeAreaInset(edge: .bottom) { LibraryProblemsBar(problems: model.scan.problems) }
            .navigationTitle("Flag Companion")
            .toolbarBackground(theme.base, for: .windowToolbar)
            .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Text("Flag Companion").font(.title3.weight(.semibold))
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarSpacer(.flexible, placement: .automatic)
            }
            .sheet(item: $model.flagSheet) { sheet in
                RecordFlagSheet(model: model, challengeFolder: sheet.id)
            }
            .confirmationDialog(
                "Move “\(model.itemToTrash?.name ?? "")” to the Trash?",
                isPresented: trashBinding, presenting: model.itemToTrash
            ) { item in
                Button("Move to Trash", role: .destructive) { model.moveToTrash(item) }
            } message: { item in
                Text(item.explanation)
            }
            .alert("Could Not Update the Library", isPresented: $model.isShowingFailure) {
            } message: {
                Text(model.failureMessage ?? "")
            }
            // The spec rereads folders whenever the app becomes active, so edits in Finder show up.
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active { model.reload() }
            }
            .frame(minWidth: 520, minHeight: 360)
    }

    private var trashBinding: Binding<Bool> {
        Binding(
            get: { model.itemToTrash != nil },
            set: { if !$0 { model.itemToTrash = nil } }
        )
    }
}

struct ChallengeMenu: View {
    let challenge: LibraryChallenge
    let model: LibraryModel

    var body: some View {
        Button("Open") {
            model.openChallenge(challenge)
        }
        Button("Open files/ in macOS Terminal") { model.openTerminal(for: challenge) }
        Button("Show in Finder") { model.showInFinder(challenge.folder) }
        Divider()
        Button(challenge.metadata.flag == nil ? "Mark as Solved…" : "Edit Flag…") {
            model.flagSheet = FlagSheet(id: challenge.folder)
        }
        Picker("Status", selection: statusBinding) {
            ForEach(ChallengeStatus.allCases, id: \.self) { status in
                Text(status.title).tag(status)
            }
        }
        Divider()
        Button("Move to Trash…", role: .destructive) {
            model.itemToTrash = .challenge(challenge)
        }
    }

    private var statusBinding: Binding<ChallengeStatus> {
        Binding(
            get: { challenge.metadata.status },
            set: { model.setStatus($0, of: challenge) }
        )
    }
}
