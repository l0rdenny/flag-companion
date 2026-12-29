import AppKit
import SwiftUI

/// NSTextView owns selection, undo, input methods and caret scrolling. The
/// overlay reads the clip view without taking width from the text container.
struct NoteEditor: View {
    @Bindable var notes: NotesModel
    @State private var scroll = EditorScroll()
    @Environment(\.appTheme) private var theme

    var body: some View {
        EditorView(text: $notes.text, notes: notes, scroll: scroll, theme: theme)
            .overlay(alignment: .trailing) {
                if scroll.fraction < 1 {
                    ThemedScrollbar(
                        fraction: scroll.fraction, progress: scroll.progress,
                        color: theme.accent, scroll: scroll.move)
                }
            }
    }
}

@Observable
private final class EditorScroll {
    @ObservationIgnored weak var view: NSScrollView?
    var fraction: CGFloat = 1
    var progress: CGFloat = 0

    func update() {
        guard let view else { return }
        let clip = view.contentView
        let height = clip.documentRect.height
        let range = height - clip.bounds.height
        fraction = range > 0 ? clip.bounds.height / height : 1
        progress = range > 0 ? max(0, min(1, clip.bounds.minY / range)) : 0
    }

    func move(_ progress: CGFloat) {
        guard let view else { return }
        let clip = view.contentView
        let range = max(0, clip.documentRect.height - clip.bounds.height)
        clip.scroll(to: NSPoint(x: 0, y: progress * range))
        view.reflectScrolledClipView(clip)
    }
}

private struct EditorView: NSViewRepresentable {
    @Binding var text: String
    let notes: NotesModel
    let scroll: EditorScroll
    let theme: AppTheme

    func makeCoordinator() -> Coordinator { Coordinator(text: $text, scroll: scroll) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = MarkdownTextView.scrollableTextView()
        view.hasVerticalScroller = false
        view.hasHorizontalScroller = false
        view.drawsBackground = false
        view.borderType = .noBorder
        scroll.view = view
        guard let editor = view.documentView as? MarkdownTextView else { return view }
        editor.notes = notes
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.drawsBackground = false
        editor.textContainerInset = NSSize(width: 8, height: 8)
        editor.font = .monospacedSystemFont(
            ofSize: NSFont.preferredFont(forTextStyle: .body).pointSize, weight: .regular)
        editor.delegate = context.coordinator
        editor.registerForDraggedTypes(editor.acceptableDragTypes)
        editor.setAccessibilityLabel("Note")
        view.contentView.postsBoundsChangedNotifications = true
        editor.postsFrameChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(
            context.coordinator, selector: #selector(Coordinator.updateScroll),
            name: NSView.boundsDidChangeNotification, object: view.contentView)
        center.addObserver(
            context.coordinator, selector: #selector(Coordinator.updateScroll),
            name: NSView.frameDidChangeNotification, object: editor)
        return view
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        guard let editor = view.documentView as? MarkdownTextView else { return }
        let changed = editor.string != text && !editor.hasMarkedText()
        if changed { editor.string = text }
        editor.live.schedule(editor, theme: theme, changed: changed)
        context.coordinator.updateScroll()
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        let text: Binding<String>
        let scroll: EditorScroll
        private var scheduled = false
        init(text: Binding<String>, scroll: EditorScroll) {
            self.text = text
            self.scroll = scroll
        }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? MarkdownTextView else { return }
            text.wrappedValue = editor.string
            editor.live.schedule(editor, changed: true)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let editor = notification.object as? MarkdownTextView else { return }
            editor.live.schedule(editor)
        }

        @objc func updateScroll() {
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                self?.scheduled = false
                self?.scroll.update()
            }
        }
    }
}
