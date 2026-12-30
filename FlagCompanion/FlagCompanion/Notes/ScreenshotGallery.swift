import LogStore
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct ScreenshotGallery: View {
    let store: ScreenshotStore
    @Environment(\.appTheme) private var theme
    @Environment(\.scenePhase) private var phase
    @FocusState private var focused: Bool
    @State private var files: [URL] = []
    @State private var preview: URL?
    @State private var targeted = false
    @State private var failure: String?
    @State private var pending = 0
    @State private var revision = 0
    @State private var copied: URL?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("\(files.count)", systemImage: "photo.stack")
                    .foregroundStyle(.secondary)
                Spacer()
                if pending > 0 { ProgressView().controlSize(.small) }
                PasteButton(supportedContentTypes: [.image, .fileURL], payloadAction: receive)
                    .tint(theme.accent)
            }
            .padding(12)
            if let failure {
                HStack {
                    Text(failure).font(.callout)
                    Spacer()
                    Button("Dismiss", systemImage: "xmark") { self.failure = nil }
                        .labelStyle(.iconOnly)
                }.padding(12).background(theme.surface)
            }
            if files.isEmpty {
                ContentUnavailableView(
                    "No screenshots", systemImage: "photo.on.rectangle",
                    description: Text("Drop an image here or paste with ⌘V.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 136), spacing: 10)], spacing: 10
                    ) {
                        ForEach(files, id: \.self) { url in
                            card(url)
                        }
                    }.padding(.horizontal, 12).padding(.bottom, 12)
                }
                .themedScrollbar()
            }
        }
        .background(theme.base)
        .contentShape(Rectangle())
        .focusable().focusEffectDisabled().focused($focused)
        .onAppear { focused = true }
        .onTapGesture { focused = true }
        .onPasteCommand(of: [.image, .fileURL], perform: receive)
        .onDrop(of: [.image, .fileURL], isTargeted: $targeted) { providers in
            receive(providers)
            return true
        }
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 2).strokeBorder(theme.accent, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .quickLookPreview($preview)
        .task(id: copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { copied = nil }
        }
        .onChange(of: phase) { _, next in if next == .active { revision += 1 } }
        .task(id: revision) {
            do {
                let list = try await Task.detached { [store] in
                    store.budget?.refresh()
                    return try store.files()
                }.value
                if !Task.isCancelled { files = list }
            } catch {
                files = []
                failure = "Could not read the prints folder."
            }
        }
    }

    private func card(_ url: URL) -> some View {
        VStack(spacing: 0) {
            Button {
                preview = url
            } label: {
                ScreenshotThumbnail(url: url)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Preview \(url.lastPathComponent)")
            HStack {
                if let date = ScreenshotStore.captureDate(url) {
                    Text(date, format: .dateTime.month(.abbreviated).day().hour().minute().second())
                        .font(.caption).monospacedDigit().lineLimit(2)
                } else {
                    Text(url.lastPathComponent).font(.caption).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Button("Copy Markdown link", systemImage: copied == url ? "checkmark" : "link") {
                    copy(url)
                }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(theme.accent)
                    .help("Copy Markdown link")
            }.padding(8)
        }
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 2))
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .help(url.lastPathComponent)
        .contextMenu {
            Button("Quick Look") { preview = url }
            Button("Copy Markdown Link") { copy(url) }
            Button("Copy Link Relative to Notes") { copy(url, fromNotes: true) }
        }
    }

    private func copy(_ url: URL, fromNotes: Bool = false) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(
            ScreenshotStore.markdown(url, fromNotes: fromNotes), forType: .string)
        copied = url
    }

    private func receive(_ providers: [NSItemProvider]) {
        failure = nil
        for provider in providers {
            pending += 1
            store.receive(provider) { result in
                let message: String?
                do {
                    _ = try result.get()
                    message = nil
                } catch LogWriterError.budgetExceeded {
                    message = "Check storage or expand the limit before adding screenshots."
                } catch {
                    message = "Could not import the image. Check the file and folder permissions."
                }
                Task { @MainActor in
                    if let message { failure = message }
                    pending -= 1
                    if pending == 0 { revision += 1 }
                }
            }
        }
    }
}

private struct ScreenshotThumbnail: View {
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        Rectangle().fill(.black.opacity(0.18))
            .aspectRatio(1.6, contentMode: .fit)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                } else {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
            .task(id: url) {
                image = await Task.detached { [url] in ScreenshotStore.thumbnail(at: url) }.value
            }
    }
}
