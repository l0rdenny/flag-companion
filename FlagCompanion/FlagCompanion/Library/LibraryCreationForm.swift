import ChallengeLibrary
import SwiftUI

struct LibraryCreationForm: View {
    @Bindable var model: LibraryModel
    let ctf: LibraryCTF?
    @Environment(\.appTheme) private var theme
    @FocusState private var nameFocused: Bool
    private var draft: ChallengeDraft { model.draft }
    @State private var failure: String?
    @State private var showPoints = false
    @State private var customCategory = false
    @ScaledMetric private var fieldWidth = 160

    private var ready: Bool {
        if ctf != nil { return draft.isComplete }
        return !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let ctf, model.scan.ctfs.count > 1 {
                Menu {
                    ForEach(model.scan.ctfs) { folder in
                        Button(folder.metadata.name) { model.creation = .challenge(folder.folder) }
                    }
                } label: {
                    Text("New challenge in \(ctf.metadata.name)").font(.title3.weight(.semibold))
                }
                .menuStyle(.borderlessButton)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(ctf.map { "New challenge in \($0.metadata.name)" } ?? "New CTF")
                    .font(.title3.weight(.semibold))
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    fields
                    actions
                }
                VStack(alignment: .leading, spacing: 10) {
                    fields
                    HStack {
                        Spacer()
                        actions
                    }
                }
            }
            if customCategory {
                TextField("Custom category", text: $model.draft.category)
            }
            if showPoints {
                TextField("Points (optional)", text: $model.draft.points).frame(
                    maxWidth: fieldWidth)
                if !draft.points.isEmpty && (Int(draft.points) ?? -1) < 0 {
                    Text("Use a whole number of points, zero or more.").font(.callout)
                }
            }
            if let failure { Text(failure).foregroundStyle(.red).textSelection(.enabled) }
        }
        .textFieldStyle(.roundedBorder)
        .controlSize(.large)
        .padding(18)
        .background(theme.surface)
        .onAppear {
            customCategory = !ChallengeDraft.suggestedCategories.contains(
                draft.category.lowercased())
            showPoints = !draft.points.isEmpty
            nameFocused = true
        }
        .onSubmit { create() }
        .onExitCommand { model.creation = nil }
    }

    @ViewBuilder private var fields: some View {
        TextField(ctf == nil ? "CTF name" : "Challenge name", text: $model.draft.name)
            .focused($nameFocused)
            .frame(minWidth: fieldWidth)
        if ctf != nil {
            Menu {
                ForEach(ChallengeDraft.suggestedCategories, id: \.self) { value in
                    Button(value.capitalized) {
                        customCategory = false
                        model.draft.category = value.capitalized
                    }
                }
                Button("Custom category…") {
                    customCategory = true
                    model.draft.category = ""
                }
                Divider()
                Button(showPoints ? "Remove points" : "Add points…") {
                    showPoints.toggle()
                    if !showPoints { model.draft.points = "" }
                }
            } label: {
                Text(draft.category.isEmpty ? "Category" : draft.category).lineLimit(1)
            }
            .frame(width: fieldWidth * 0.8)
            .help("Choose category or add points")
        }
    }

    @ViewBuilder private var actions: some View {
        Button("Cancel") { model.creation = nil }.buttonStyle(.plain)
        Button(ctf == nil ? "Create CTF" : "Create & open", action: create)
            .buttonStyle(PrimaryActionStyle()).disabled(!ready)
    }

    private func create() {
        guard ready else { return }
        if ctf == nil {
            failure = model.createCTF(named: draft.name)
            if failure == nil, let folder = model.createdCTF {
                model.creation = .challenge(folder)
            }
        } else {
            failure = model.createChallenge(from: draft)
            if failure == nil, let challenge = model.selectedChallenge {
                model.creation = nil
                model.openChallenge(challenge)
            }
        }
    }
}
