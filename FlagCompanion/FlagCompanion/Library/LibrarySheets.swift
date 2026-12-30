import ChallengeLibrary
import SwiftUI

struct RecordFlagSheet: View {
    let model: LibraryModel
    let challengeFolder: URL
    @State private var flag: String
    @State private var failureMessage: String?
    @Environment(\.dismiss) private var dismiss

    init(model: LibraryModel, challengeFolder: URL) {
        self.model = model
        self.challengeFolder = challengeFolder
        _flag = State(initialValue: model.challenge(at: challengeFolder)?.metadata.flag ?? "")
    }

    var body: some View {
        SheetForm(
            title: "Solved: \(model.challenge(at: challengeFolder)?.metadata.name ?? "")",
            actionTitle: "Save Flag",
            failureMessage: failureMessage,
            canCreate: !flag.isBlank
        ) {
            TextField("Flag", text: $flag, prompt: Text("picoCTF{...}"))
                .font(.body.monospaced())
        } create: {
            failureMessage = model.recordFlag(flag, forChallengeAt: challengeFolder)
            if failureMessage == nil { dismiss() }
        }
    }
}

private struct SheetForm<Fields: View>: View {
    let title: String
    var actionTitle = "Create"
    let failureMessage: String?
    let canCreate: Bool
    @ViewBuilder let fields: () -> Fields
    let create: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.headline)
            Form { fields() }
            if let failureMessage {
                Text(failureMessage).foregroundStyle(.red).fixedSize(
                    horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(actionTitle, action: create).keyboardShortcut(.defaultAction).disabled(
                    !canCreate)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}

extension String {
    fileprivate var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
