import AppKit
import ChallengeLibrary
import LogStore
import UniformTypeIdentifiers

/// Keep AppKit's standard handling of text drags. Images are copied into
/// prints/ instead of becoming text attachments or absolute file paths.
final class MarkdownTextView: NSTextView {
    weak var notes: NotesModel?
    let live = LiveMarkdown()

    // AppKit ignores paragraphSpacingBefore on the very first paragraph.
    // Move both halves of the extra vertical inset above the first line.
    var leadingImageHeight: CGFloat = 0 {
        didSet {
            guard oldValue != leadingImageHeight else { return }
            textContainerInset = NSSize(width: 8, height: 8 + leadingImageHeight / 2)
            invalidateTextContainerOrigin()
        }
    }

    override var textContainerOrigin: NSPoint {
        let origin = super.textContainerOrigin
        return NSPoint(x: origin.x, y: origin.y + leadingImageHeight / 2)
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        live.schedule(self)
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        live.schedule(self)
        return ok
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        live.schedule(self)
    }
    private var dropIndex: Int? {
        didSet { if dropIndex != oldValue { needsDisplay = true } }
    }

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + NSImage.imageTypes.map { .init($0) }
            + NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) } + [
                .fileURL, .png, .tiff,
            ]
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard DroppedImage.accepts(sender.draggingPasteboard) else {
            return super.draggingEntered(sender)
        }
        return updateTarget(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard dropIndex != nil else { return super.draggingUpdated(sender) }
        return updateTarget(sender)
    }

    private func updateTarget(_ sender: NSDraggingInfo) -> NSDragOperation {
        let point = convert(sender.draggingLocation, from: nil)
        dropIndex = characterIndexForInsertion(at: point)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        if dropIndex != nil { dropIndex = nil } else { super.draggingExited(sender) }
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropIndex != nil || super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let index = dropIndex, let notes else { return super.performDragOperation(sender) }
        dropIndex = nil
        let images = DroppedImage.read(sender.draggingPasteboard)
        guard !images.isEmpty else { return false }
        let target = NoteDropTarget(tab: notes.selectedTab, text: string, index: index)
        window?.makeFirstResponder(self)
        Task { [weak self] in
            await target.insert(images, into: notes, editor: self)
        }
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        live.draw(in: self, dirtyRect: dirtyRect)
        guard let index = dropIndex, let window else { return }
        let caret = firstRect(
            forCharacterRange: NSRange(location: index, length: 0), actualRange: nil)
        var line = convert(window.convertFromScreen(caret), from: nil)
        line.size.width = 2
        insertionPointColor.setFill()
        line.fill()
    }
}

@MainActor
enum DroppedImage {
    case file(URL)
    case bytes(Data)
    case promise(NSFilePromiseReceiver)

    static func accepts(_ board: NSPasteboard) -> Bool {
        board.canReadObject(
            forClasses: [NSURL.self],
            options: [
                .urlReadingFileURLsOnly: true,
                .urlReadingContentsConformToTypes: [UTType.image.identifier],
            ]) || board.availableType(from: NSImage.imageTypes.map { .init($0) }) != nil
            || board.canReadObject(forClasses: [NSFilePromiseReceiver.self], options: nil)
    }

    static func read(_ board: NSPasteboard) -> [DroppedImage] {
        let images: [DroppedImage] = (board.pasteboardItems ?? []).compactMap { item in
            if let path = item.string(forType: .fileURL), let url = URL(string: path), url.isFileURL
            {
                guard UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
                else { return nil }
                return .file(url)
            }
            guard
                let type = item.types.first(where: {
                    UTType($0.rawValue)?.conforms(to: .image) == true
                }),
                let data = item.data(forType: type)
            else { return nil }
            return .bytes(data)
        }
        if !images.isEmpty { return images }
        let promises = board.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil)
        return (promises as? [NSFilePromiseReceiver] ?? []).map { .promise($0) }
    }

    func save(in store: ScreenshotStore) async throws -> URL {
        switch self {
        case .bytes(let data):
            return try await Task.detached { try store.save(data) }.value
        case .file(let file):
            return try await Task.detached { try store.importFile(file) }.value
        case .promise(let receiver):
            guard receiver.fileNames.count == 1 else { throw CocoaError(.fileReadUnknown) }
            let temp = FileManager.default.temporaryDirectory.appending(
                component: UUID().uuidString)
            try ProtectedFiles.createFolder(at: temp)
            defer { try? FileManager.default.removeItem(at: temp) }
            let received: URL = try await withCheckedThrowingContinuation { continuation in
                receiver.receivePromisedFiles(
                    atDestination: temp, options: [:], operationQueue: .main
                ) { file, error in
                    if let error {
                        continuation.resume(throwing: error)
                        return
                    }
                    continuation.resume(returning: file)
                }
            }
            return try await Task.detached { try store.importFile(received) }.value
        }
    }
}

/// Capture the tab and UTF-16 insertion point before asynchronous imports begin.
struct NoteDropTarget {
    let tab: String
    let text: String
    let index: Int

    func insert(_ images: [DroppedImage], into notes: NotesModel, editor: NSTextView?) async {
        var links: [String] = []
        for image in images {
            do {
                let url = try await image.save(in: notes.screenshots)
                links.append(ScreenshotStore.markdown(url, fromNotes: true))
            } catch LogWriterError.budgetExceeded {
                notes.failureMessage = "Expand storage before adding more screenshots."
            } catch {
                notes.failureMessage =
                    "Could not import the image. Check the file and folder permissions."
            }
        }
        guard !links.isEmpty else { return }
        let markdown = links.joined(separator: "\n")
        if notes.selectedTab == tab, let editor, editor.window != nil, editor.string == notes.text {
            let location = insertionIndex(in: editor.string)
            editor.breakUndoCoalescing()
            editor.insertText(markdown, replacementRange: NSRange(location: location, length: 0))
            editor.breakUndoCoalescing()
            notes.saveNow()
        } else {
            notes.insertScreenshotLinks(markdown, at: self)
        }
    }

    func insertionIndex(in current: String) -> Int {
        // If the user typed while the import ran, anchor to the unchanged side.
        let original = text as NSString
        let prefix = original.substring(to: index)
        if current.hasPrefix(prefix) { return index }
        let suffix = original.substring(from: index)
        if current.hasSuffix(suffix) { return current.utf16.count - suffix.utf16.count }
        return current.utf16.count
    }
}
