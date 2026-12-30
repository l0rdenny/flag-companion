import AppKit
import QuickLook
import SwiftUI

/// The notes column: note tabs on top, then the editor or its preview.
struct NotesPanel: View {
    @Bindable var notes: NotesModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            NoteTabBar(notes: notes)
            Divider()
            if notes.openTabs.isEmpty {
                ContentUnavailableView(
                    "No open notes", systemImage: "note.text",
                    description: Text("Use + to reopen a note or create one.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if notes.showingScreenshots {
                ScreenshotGallery(store: notes.screenshots)
            } else if notes.isPreviewing {
                MarkdownPreview(markdown: notes.text, store: notes.screenshots)
            } else {
                NoteEditor(notes: notes).id(notes.selectedTab)
            }
        }
        .onAppear { notes.reloadFromDisk() }
        .onDisappear { notes.saveNow() }
        // Save before leaving the app and reread on return, so edits in Obsidian show up.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { notes.reloadFromDisk() } else { notes.saveNow() }
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
        ) { _ in
            notes.saveNow()
        }
        .alert("Could Not Update Notes", isPresented: failureBinding) {
        } message: {
            Text(notes.failureMessage ?? "")
        }
    }

    private var failureBinding: Binding<Bool> {
        Binding(
            get: { notes.failureMessage != nil },
            set: { if !$0 { notes.failureMessage = nil } }
        )
    }
}

private struct MarkdownPreview: View {
    let markdown: String
    let store: ScreenshotStore
    @State private var preview: URL?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(Array(MarkdownBlocks.parse(markdown).enumerated()), id: \.offset) {
                    _, block in
                    MarkdownBlockView(block: block, store: store, preview: $preview)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .textSelection(.enabled)
        }
        .themedScrollbar()
        .quickLookPreview($preview)
    }
}

private struct MarkdownBlockView: View {
    let block: MarkdownBlock
    let store: ScreenshotStore
    @Binding var preview: URL?

    var body: some View {
        switch block {
        case .heading(let level, let text):
            inlineMarkdown(text).font(level == 1 ? .title2 : level == 2 ? .title3 : .headline)
        case .code(let code):
            Text(code)
                .font(.body.monospaced())
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 2))
        case .paragraph(let text):
            inlineMarkdown(text)
        }
    }

    private func inlineMarkdown(_ text: String) -> some View {
        ForEach(Array(MarkdownInline.parse(text).enumerated()), id: \.offset) { _, part in
            switch part {
            case .text(let value):
                Text(value)
            case .image(let destination, let alt):
                MarkdownScreenshot(
                    store: store, destination: destination, alt: alt, preview: $preview
                )
                .id(destination)
            }
        }
    }
}

private struct MarkdownScreenshot: View {
    let store: ScreenshotStore
    let destination: URL
    let alt: String
    @Binding var preview: URL?
    @State private var loaded: (URL, CGImage)?
    @State private var failed = false

    var body: some View {
        Group {
            if let (url, image) = loaded {
                Button {
                    preview = url
                } label: {
                    Image(decorative: image, scale: 1)
                        .resizable().scaledToFit()
                        .frame(maxWidth: CGFloat(image.width))
                        .clipShape(RoundedRectangle(cornerRadius: 2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(alt.isEmpty ? url.lastPathComponent : alt)
                .help("Quick Look")
            } else if failed {
                Label(
                    alt.isEmpty ? "Image unavailable · \(destination.lastPathComponent)" : alt,
                    systemImage: "photo.badge.exclamationmark"
                )
                .font(.callout).foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task {
            guard loaded == nil else { return }
            let result = await Task.detached(priority: .userInitiated) {
                [store, destination] () -> (URL, CGImage)? in
                guard let url = store.previewURL(for: destination),
                    let image = ScreenshotStore.thumbnail(at: url, size: 2048)
                else { return nil }
                return (url, image)
            }.value
            guard !Task.isCancelled else { return }
            loaded = result
            failed = result == nil
        }
    }
}
