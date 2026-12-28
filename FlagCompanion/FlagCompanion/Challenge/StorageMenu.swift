import LogStore
import SwiftUI

/// Low-frequency snapshots keep terminal writes from invalidating the window.
struct StorageMenu: View {
    @Bindable var workspace: ChallengeWorkspace
    @Environment(\.appTheme) private var theme
    let expand: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let status = StorageStatus(
                usage: workspace.budget.usage, failed: workspace.recordingFailed)
            Menu {
                Text(status.summary)
                if let warning = status.warning { Text(warning) }
                Text("Includes logs, notes, screenshots and history. Excludes files/.")
                Divider()
                Button("Add 250 MiB to This Challenge", action: expand)
            } label: {
                HStack(spacing: 5) {
                    if status.warning != nil {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    Text(status.compact).font(.callout).monospacedDigit()
                        .foregroundStyle(Color(rgb: theme.palette.secondary))
                }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .accessibilityLabel(status.warning ?? status.summary)
            .help(status.warning ?? status.summary)
        }
        .alert(
            "Could Not Expand Storage",
            isPresented: Binding(
                get: { workspace.storageError != nil },
                set: { if !$0 { workspace.storageError = nil } }
            )
        ) {
        } message: {
            Text(workspace.storageError ?? "")
        }
    }
}

struct StorageStatus {
    let usage: StorageBudget.Usage
    let failed: Bool

    var compact: String {
        let used = Double(usage.used) / 1_048_576
        let amount = used > 0 && used < 1 ? "<1" : String(format: "%.0f", used)
        return "\(amount) / \(usage.limit / 1_048_576) MiB"
    }

    var summary: String {
        let used = Double(usage.used) / 1_048_576
        let limit = Double(usage.limit) / 1_048_576
        return String(format: "%.2f of %.0f MiB used", used, limit)
    }

    var warning: String? {
        if usage.incomplete { return "Storage scan failed. Check folder access." }
        if usage.used >= usage.limit { return "Storage full. Expand to continue saving." }
        if usage.used >= usage.outputLimit {
            return "Output limit reached. Expand to keep recording."
        }
        if failed { return "Some session events could not be saved." }
        if usage.omitted { return "Some earlier output was omitted due to the storage limit." }
        if Double(usage.used) >= Double(usage.limit) * 0.8 { return "Storage is nearly full." }
        return nil
    }
}
