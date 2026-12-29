import AppKit

/// Only change attributes. The original UTF-16 offsets remain valid for
/// selection, undo, image drops, copying and the on-disk Markdown file.
@MainActor
final class LiveMarkdown {
    private var theme = AppTheme.companion
    private var scheduled = false
    private var dirty = true
    private var lastActive: NSRange?
    private var lastWidth: CGFloat = 0
    private var lines: [String: AttributedString] = [:]
    private var images: [URL: NSImage] = [:]
    private var pending: Set<URL> = []
    private var missing: Set<URL> = []
    private var leadingViews: [NSImageView] = []
    private var pictures: [(index: Int, image: NSImage, size: NSSize)] = []
    private var baseSize: CGFloat { NSFont.preferredFont(forTextStyle: .body).pointSize }
    private var accent: NSColor { NSColor(rgb: theme.palette.accent) }
    private var foreground: NSColor { NSColor(rgb: theme.palette.text) }
    private var secondary: NSColor { NSColor(rgb: theme.palette.secondary) }
    private var codeFont: NSFont { .monospacedSystemFont(ofSize: baseSize, weight: .regular) }

    func schedule(_ editor: MarkdownTextView, theme next: AppTheme? = nil, changed: Bool = false) {
        if let next, theme != next {
            theme = next
            dirty = true
        }
        if changed { dirty = true }
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self, weak editor] in
            guard let self, let editor else { return }
            scheduled = false
            render(editor)
        }
    }

    func render(_ editor: MarkdownTextView) {
        guard !editor.hasMarkedText(), let storage = editor.textStorage else { return }
        let source = storage.string as NSString
        let active =
            editor.window?.firstResponder === editor
            ? source.lineRange(for: editor.selectedRange()) : nil
        let width = max(1, editor.bounds.width - 2 * editor.textContainerOrigin.x - 12)
        guard dirty || active != lastActive || width != lastWidth else { return }
        dirty = false
        lastActive = active
        lastWidth = width
        pictures.removeAll(keepingCapacity: true)
        var leadingHeight: CGFloat = 0
        var used: Set<URL> = []
        var fence = 0
        var codeStart = 0
        func styleCode(until end: Int) {
            guard end > codeStart else { return }
            storage.addAttributes(
                [.font: codeFont, .backgroundColor: NSColor(rgb: theme.palette.surface)],
                range: NSRange(location: codeStart, length: end - codeStart))
        }
        let old = lines
        lines = [:]
        storage.beginEditing()
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: baseSize), .foregroundColor: foreground,
        ]
        storage.setAttributes(base, range: NSRange(location: 0, length: storage.length))
        var offset = 0
        while offset < source.length {
            var end = 0
            var contents = 0
            source.getLineStart(
                nil, end: &end, contentsEnd: &contents, for: NSRange(location: offset, length: 0))
            let range = NSRange(location: offset, length: contents - offset)
            offset = end
            guard range.length > 0 else { continue }
            let line = source.substring(with: range)
            let ticks = line.prefix { $0 == "`" }.count
            let editing = active.map { NSIntersectionRange($0, range).length > 0 } ?? false
            if ticks >= max(fence, 3) {
                if fence == 0 {
                    codeStart = end
                    fence = ticks
                } else {
                    styleCode(until: range.location)
                    fence = 0
                }
                storage.addAttributes([.foregroundColor: secondary, .font: codeFont], range: range)
                continue
            }
            guard fence == 0 else { continue }
            let hashes = line.prefix { $0 == "#" }.count
            let heading = (1...6).contains(hashes) && line.dropFirst(hashes).first == " "
            let size = heading ? baseSize * [1.65, 1.4, 1.22, 1.12, 1.06, 1][hashes - 1] : baseSize
            let start = heading ? hashes + 1 : 0
            if heading {
                storage.addAttribute(
                    .font, value: NSFont.systemFont(ofSize: size, weight: .bold), range: range)
                mark(storage, NSRange(location: range.location, length: start), editing)
            }
            let body = String(line.dropFirst(start))
            guard body.contains(where: { "*_~[]`<>".contains($0) }) else { continue }
            let options = AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace,
                appliesSourcePositionAttributes: true)
            guard
                let parsed = old[body] ?? lines[body]
                    ?? (try? AttributedString(markdown: body, options: options))
            else { continue }
            lines[body] = parsed
            var space: CGFloat = 0
            var unresolved = false
            for (url, _) in parsed.runs[\.imageURL] {
                guard let url else { continue }
                used.insert(url)
                guard let image = images[url] else {
                    load(url, editor)
                    unresolved = true
                    continue
                }
                let scale = min(1, width / image.size.width)
                let size = NSSize(
                    width: image.size.width * scale, height: image.size.height * scale)
                space += size.height + 8
                pictures.append((range.location, image, size))
            }
            if space > 0, range.location == 0 {
                leadingHeight = space
            } else if space > 0 {
                let paragraph = NSMutableParagraphStyle()
                paragraph.paragraphSpacingBefore = space + 8
                storage.addAttribute(.paragraphStyle, value: paragraph, range: range)
            }
            let origin = range.location + start
            var cursor = origin
            for run in parsed.runs {
                guard run.imageURL == nil else { continue }
                guard let position = run.markdownSourcePosition,
                    let indices = Range<String.Index>(position, in: body)
                else {
                    unresolved = true
                    continue
                }
                var span = NSRange(indices, in: body)
                span.location += origin
                guard span.location >= cursor, NSMaxRange(span) <= contents else { continue }
                mark(
                    storage, NSRange(location: cursor, length: span.location - cursor),
                    editing || unresolved)
                cursor = NSMaxRange(span)
                let intent = run.inlinePresentationIntent ?? []
                if intent.contains(.code) {
                    storage.addAttributes(
                        [
                            .font: codeFont, .foregroundColor: accent,
                            .backgroundColor: NSColor(rgb: theme.palette.surface),
                        ], range: span)
                } else if intent.contains(.stronglyEmphasized) || intent.contains(.emphasized) {
                    let font = NSFont.systemFont(
                        ofSize: size,
                        weight: heading || intent.contains(.stronglyEmphasized) ? .bold : .regular)
                    storage.addAttribute(
                        .font,
                        value: intent.contains(.emphasized)
                            ? NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
                            : font, range: span)
                }
                if intent.contains(.strikethrough) {
                    storage.addAttribute(.strikethroughStyle, value: 1, range: span)
                }
                if run.link != nil {
                    storage.addAttributes(
                        [.foregroundColor: accent, .underlineStyle: 1], range: span)
                }
            }
            mark(
                storage, NSRange(location: cursor, length: contents - cursor), editing || unresolved
            )
        }
        if fence > 0 { styleCode(until: storage.length) }
        storage.endEditing()
        editor.leadingImageHeight = leadingHeight
        // NSTextView clips its drawing to the text container, so the leading
        // inset uses image views that do not intercept clicks or text drags.
        for view in leadingViews { view.removeFromSuperview() }
        leadingViews.removeAll()
        var top: CGFloat = 8
        for picture in pictures.prefix(while: { $0.index == 0 }) {
            let view = LeadingPicture(
                frame: NSRect(
                    origin: NSPoint(x: editor.textContainerOrigin.x + 5, y: top), size: picture.size
                ))
            view.image = picture.image
            view.imageScaling = .scaleProportionallyUpOrDown
            editor.addSubview(view)
            leadingViews.append(view)
            top += picture.size.height + 8
        }
        pictures.removeFirst(leadingViews.count)
        images = images.filter { used.contains($0.key) }
        missing.formIntersection(used)
        editor.typingAttributes = base
        editor.insertionPointColor = accent
        editor.needsDisplay = true
    }

    private func mark(_ storage: NSTextStorage, _ range: NSRange, _ visible: Bool) {
        guard range.length > 0 else { return }
        if visible {
            storage.addAttribute(.foregroundColor, value: secondary, range: range)
        } else {
            storage.addAttributes(
                [.foregroundColor: NSColor.clear, .font: NSFont.systemFont(ofSize: 0.01)],
                range: range)
        }
    }

    private func load(_ url: URL, _ editor: MarkdownTextView) {
        guard let store = editor.notes?.screenshots, !missing.contains(url),
            pending.insert(url).inserted
        else { return }
        Task { [weak self, weak editor] in
            let bitmap = await Task.detached {
                store.previewURL(for: url).flatMap { ScreenshotStore.thumbnail(at: $0, size: 1280) }
            }.value
            guard let self, let editor else { return }
            pending.remove(url)
            if let bitmap {
                images[url] = NSImage(cgImage: bitmap, size: .zero)
                schedule(editor, changed: true)
            } else {
                missing.insert(url)
            }
        }
    }

    func draw(in editor: MarkdownTextView, dirtyRect: NSRect) {
        guard let window = editor.window else { return }
        var bottom: CGFloat = 0
        var previous: Int?
        for picture in pictures.reversed() where picture.index < editor.string.utf16.count {
            if previous != picture.index {
                let caret = editor.firstRect(
                    forCharacterRange: NSRange(location: picture.index, length: 0), actualRange: nil
                )
                bottom = editor.convert(window.convertFromScreen(caret), from: nil).minY
                previous = picture.index
            }
            bottom -= picture.size.height + 8
            let frame = NSRect(
                origin: NSPoint(x: editor.textContainerOrigin.x + 5, y: bottom), size: picture.size)
            guard frame.intersects(dirtyRect) else { continue }
            picture.image.draw(
                in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                hints: nil)
        }
    }
}

private final class LeadingPicture: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
