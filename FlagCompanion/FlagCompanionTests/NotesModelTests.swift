import AppKit
import ChallengeLibrary
import Foundation
import LogStore
import Testing

@testable import FlagCompanion

/// A library in a new temporary root with one challenge, deleted by `cleanUp()`.
@MainActor
struct NotesFixture {
    let root: URL
    let library: LibraryModel
    let challenge: LibraryChallenge

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appending(
                path: "flag-companion-app-tests/\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let ctf = try LibraryFolders.createCTF(named: "pico", in: root)
        challenge = try LibraryFolders.createChallenge(
            Challenge(name: "enc", category: "crypto", createdAt: .now), in: ctf)
        library = LibraryModel(rootFolder: root)
        library.reload()
    }

    func makeNotes(saveDelay: Duration = .seconds(60)) -> NotesModel {
        let notes = NotesModel(
            challengeFolder: challenge.folder, library: library, saveDelay: saveDelay)
        notes.load()
        return notes
    }

    func fileText(_ tab: String) throws -> String {
        try String(contentsOf: ChallengeNotes.noteFile(tab: tab, of: challenge), encoding: .utf8)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: root) }
}

@MainActor
@Test func typingIsSavedAfterTheDelay() async throws {
    let fixture = try NotesFixture()
    defer { fixture.cleanUp() }
    let notes = fixture.makeNotes(saveDelay: .milliseconds(20))
    notes.text = "xor key 0x42"
    #expect(try fixture.fileText("context") == "")
    // Other tests can occupy the main actor before the debounce task even starts.
    let deadline = ContinuousClock.now + .seconds(10)
    while notes.hasUnsavedChanges && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(try fixture.fileText("context") == "xor key 0x42")
    #expect(!notes.hasUnsavedChanges)
}

@MainActor
@Test func switchingTabSavesAndLoadsTheOtherNote() throws {
    let fixture = try NotesFixture()
    defer { fixture.cleanUp() }
    try ChallengeNotes.write("found it", tab: "findings", of: fixture.challenge)
    let notes = fixture.makeNotes()
    notes.text = "context text"
    notes.select("findings")
    #expect(try fixture.fileText("context") == "context text")
    #expect(notes.text == "found it")
}

@MainActor
@Test func externalEditIsPickedUpWhenNothingIsPending() throws {
    let fixture = try NotesFixture()
    defer { fixture.cleanUp() }
    let notes = fixture.makeNotes()
    try ChallengeNotes.write("edited in Obsidian", tab: "context", of: fixture.challenge)
    notes.reloadFromDisk()
    #expect(notes.text == "edited in Obsidian")
}

@MainActor
@Test func unsavedTypingWinsOverExternalEdit() throws {
    let fixture = try NotesFixture()
    defer { fixture.cleanUp() }
    let notes = fixture.makeNotes()
    notes.text = "typing here"
    try ChallengeNotes.write("edited in Obsidian", tab: "context", of: fixture.challenge)
    notes.reloadFromDisk()
    #expect(notes.text == "typing here")
}

@MainActor
@Test func addingTabOpensIt() throws {
    let fixture = try NotesFixture()
    defer { fixture.cleanUp() }
    let notes = fixture.makeNotes()
    notes.addTab(named: "Tools")
    #expect(notes.tabs == ["context", "findings", "prints", "tools"])
    #expect(notes.selectedTab == "tools")
    notes.addTab(named: "tools")
    #expect(notes.failureMessage == "A tab named “tools” already exists.")
}

@MainActor
@Test func removingOpenTabReturnsToContext() throws {
    let fixture = try NotesFixture()
    defer { fixture.cleanUp() }
    let notes = fixture.makeNotes()
    notes.addTab(named: "tools")
    notes.removeTab("tools")
    #expect(notes.tabs == ["context", "findings", "prints"])
    #expect(notes.selectedTab == "context")
}

@Test func markdownIsSplitIntoHeadingsCodeAndParagraphs() {
    let note = "# Enc\nfirst line\nsecond line\n\n```\nxxd enc\n\n00: 41\n```\n##no space"
    #expect(
        MarkdownBlocks.parse(note) == [
            .heading(level: 1, text: "Enc"),
            .paragraph("first line\nsecond line"),
            .code("xxd enc\n\n00: 41"),
            .paragraph("##no space"),
        ])
}

@Test func unclosedCodeFenceStillShowsCode() {
    #expect(MarkdownBlocks.parse("```\nnc host 1337") == [.code("nc host 1337")])
}

@MainActor
@Test func noteRemainsInEditorUntilExpansionAndLimitSurvivesReload() throws {
    let f = try NotesFixture()
    defer { f.cleanUp() }
    let folder = f.challenge.folder
    let other = try LibraryFolders.createChallenge(
        Challenge(name: "other", category: "misc", createdAt: .now), in: f.library.scan.ctfs[0])
    let budget = StorageBudget(folder: folder, limit: 4)
    let notes = NotesModel(challengeFolder: folder, library: f.library, budget: budget)
    notes.text = "hello"
    notes.select("findings")
    #expect(notes.hasUnsavedChanges && notes.selectedTab == "context")
    let workspace = ChallengeWorkspace(
        challengeFolder: folder, budget: budget, shellIntegration: nil)
    workspace.expandStorage(using: f.library)
    notes.saveNow()
    #expect(try f.fileText("context") == "hello")
    f.library.reload()
    #expect(
        f.library.challenge(at: folder)?.metadata.storageLimitBytes == 4
            + StorageBudget.defaultLimit)
    #expect(f.library.challenge(at: other.folder)?.metadata.storageLimitBytes == nil)
    notes.text = "é"
    notes.saveNow()
    #expect(budget.usage.used == 2)
}

@MainActor
@Test func findingsKeepUnsavedTextAndNestedFences() throws {
    let fixture = try NotesFixture()
    defer { fixture.cleanUp() }
    let notes = fixture.makeNotes()
    notes.select("findings")
    notes.text = "draft"
    var command = RecordedCommand(id: "c1", command: "cat test")
    command.append("first\n```\nlast\n")
    #expect(notes.appendFinding(command))
    #expect(!notes.hasUnsavedChanges)
    #expect(try fixture.fileText("findings") == notes.text)
    #expect(
        MarkdownBlocks.parse(notes.text) == [
            .paragraph("draft"), .code("$ cat test\nfirst\n```\nlast"),
        ])
    notes.select("context")
    notes.text = "keep this draft"
    #expect(notes.appendFinding(command))
    #expect(notes.text == "keep this draft")
    #expect(notes.hasUnsavedChanges)
    #expect(try fixture.fileText("findings").contains("draft"))
}

@Test func findingsLimitDoesNotBreakUTF8WithinTheBuffer() {
    var command = RecordedCommand(id: "c1", command: "show")
    let output = String(repeating: "a", count: 32767) + "é"
    command.append(output)
    #expect(command.markdown.contains(output))
    command.append(String(repeating: "b", count: 65536) + "tail")
    #expect(command.markdown.contains("bytes omitted"))
    #expect(command.markdown.contains("tail"))
}

@MainActor
@Test func backSavesNotesAndStaysInChallengeIfSavingFails() throws {
    let f = try NotesFixture()
    defer { f.cleanUp() }
    let folder = f.challenge.folder
    let budget = StorageBudget(folder: folder, limit: 4)
    let notes = NotesModel(challengeFolder: folder, library: f.library, budget: budget)
    let workspace = ChallengeWorkspace(
        challengeFolder: folder, budget: budget, notes: notes, shellIntegration: nil)
    notes.text = "too long"
    workspace.requestLeave()
    #expect(!workspace.isLeaving)
    #expect(notes.hasUnsavedChanges)
    notes.text = "ok"
    workspace.requestLeave()
    #expect(workspace.isLeaving)
    #expect(try f.fileText("context") == "ok")
}

@MainActor
@Test func closingNoteTabsSavesAndReopensWithoutRemovingFiles() throws {
    let fixture = try NotesFixture()
    defer { fixture.cleanUp() }
    let notes = fixture.makeNotes()
    notes.addTab(named: "tools")
    notes.text = "my commands"
    notes.closeTab("context")
    #expect(notes.selectedTab == "tools")
    notes.closeTab("tools")
    #expect(notes.showingScreenshots)
    notes.closeTab("prints")
    #expect(notes.selectedTab == "findings")
    #expect(try fixture.fileText("tools") == "my commands")
    notes.closeTab("findings")
    #expect(notes.openTabs.isEmpty)
    #expect(notes.reopenableTabs == ["context", "findings", "prints", "tools"])
    notes.select("tools")
    #expect(notes.openTabs == ["tools"])
    #expect(notes.text == "my commands")
    notes.select("context")
    #expect(notes.selectedTab == "context")
    #expect(notes.reopenableTabs == ["findings", "prints"])
}

@MainActor
@Test func closingUnsavedNoteStaysOpenOnFailure() throws {
    let fixture = try NotesFixture()
    defer { fixture.cleanUp() }
    let folder = fixture.challenge.folder
    let notes = NotesModel(
        challengeFolder: folder, library: fixture.library,
        budget: StorageBudget(folder: folder, limit: 4))
    notes.text = "does not fit"
    notes.closeTab("context")
    #expect(notes.selectedTab == "context")
    #expect(notes.openTabs == ["context", "findings", "prints"])
    #expect(notes.hasUnsavedChanges)
}

@MainActor
@Test func galleryPreservesNotesWithoutCreatingMarkdown() throws {
    let fixture = try NotesFixture()
    defer { fixture.cleanUp() }
    let notes = fixture.makeNotes()
    notes.text = "Saved before switching"
    notes.select("prints")
    #expect(notes.showingScreenshots && !notes.isCustomTab("prints"))
    #expect(notes.text.isEmpty)
    notes.reloadFromDisk()
    notes.select("context")
    #expect(notes.text == "Saved before switching")
    #expect(notes.failureMessage == nil)
    #expect(
        !FileManager.default.fileExists(
            atPath: fixture.challenge.folder.appending(path: "notes/prints.md").path))
}

@MainActor
@Test func screenshotImportsArePrivateUniqueAndBudgeted() throws {
    let f = try NotesFixture()
    defer { f.cleanUp() }
    let png = try samplePNG()
    let budget = StorageBudget(folder: f.challenge.folder, limit: 10000)
    let store = ScreenshotStore(folder: f.challenge.folder, budget: budget)
    let before = budget.usage.used
    let url = try store.save(png)
    let second = try store.save(png)
    #expect(url != second)
    #expect(ScreenshotStore.captureDate(url) != nil)
    #expect(ScreenshotStore.thumbnail(at: url) != nil)
    #expect(try store.files().count == 2)
    #expect(ScreenshotStore.markdown(url) == "![](prints/\(url.lastPathComponent))")
    #expect(
        ScreenshotStore.markdown(url, fromNotes: true) == "![](../prints/\(url.lastPathComponent))")
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    #expect(attributes[.posixPermissions] as? Int == 0o600)
    #expect(throws: CocoaError.self) { try store.save(Data()) }
    #expect(budget.usage.used == before + png.count * 2)
    let tight = StorageBudget(folder: f.challenge.folder, limit: budget.usage.used + png.count)
    let limited = ScreenshotStore(folder: f.challenge.folder, budget: tight)
    #expect(throws: LogWriterError.self) { try limited.save(png) }
    #expect(!tight.usage.omitted)
    #expect(tight.usage.used == budget.usage.used)
    #expect(try store.files().count == 2)
}

@MainActor
@Test func galleryRejectsLinkedFoldersAndSkipsLinkedImages() throws {
    let fixture = try NotesFixture()
    defer { fixture.cleanUp() }
    let folder = fixture.challenge.folder
    let store = ScreenshotStore(folder: folder, budget: nil)
    let prints = folder.appending(path: "prints")
    let manager = FileManager.default
    _ = try store.files()
    let external = fixture.root.appending(path: "external.png")
    try Data().write(to: external)
    try manager.createSymbolicLink(
        at: prints.appending(path: "linked.png"), withDestinationURL: external)
    #expect(try store.files().isEmpty)
    try manager.moveItem(at: prints, to: folder.appending(path: "original"))
    try manager.createSymbolicLink(at: prints, withDestinationURL: fixture.root)
    #expect(throws: CocoaError.self) { try store.files() }
}

private func samplePNG() throws -> Data {
    try #require(
        Data(
            base64Encoded:
                "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ))
}

@MainActor
@Test func galleryReceivesImageAndFileProviders() async throws {
    let fixture = try NotesFixture()
    defer { fixture.cleanUp() }
    let store = fixture.makeNotes().screenshots
    let png = try samplePNG()
    let file = fixture.root.appending(path: "Screen Shot.png")
    try png.write(to: file)
    let image = NSItemProvider()
    image.registerDataRepresentation(forTypeIdentifier: "public.png", visibility: .all) {
        complete in
        complete(png, nil)
        return nil
    }
    let providers = [
        image,
        NSItemProvider(object: file as NSURL),
    ]
    for provider in providers {
        let saved: URL = try await withCheckedThrowingContinuation { continuation in
            store.receive(provider) { continuation.resume(with: $0) }
        }
        #expect(try Data(contentsOf: saved) == png)
    }
    #expect(try store.files().count == 2)
}

@MainActor
@Test func movingNoteTabsPreservesDraftAndClosedTabs() throws {
    let f = try NotesFixture()
    defer { f.cleanUp() }
    let notes = f.makeNotes()
    notes.closeTab("findings")
    notes.text = "unsaved"
    notes.reorderTabs(reorderedTabs(notes.openTabs, moving: ["context"], before: nil))
    #expect(notes.openTabs == ["prints", "context"])
    #expect(notes.selectedTab == "context" && notes.hasUnsavedChanges)
    #expect(notes.text == "unsaved")
    notes.select("findings")
    #expect(notes.openTabs == ["prints", "findings", "context"])
    #expect(try f.fileText("context") == "unsaved")
}

@Test func markdownImagesKeepTextFormattingAndIgnoreCode() throws {
    let path = try #require(URL(string: "prints/frame.png"))
    let parts = MarkdownInline.parse(
        "**Before**\n![](prints/frame.png)\n![Frame](prints/frame.png) after")
    #expect(parts.count == 4)
    #expect(parts.contains(.image(path, alt: "")))
    #expect(parts.contains(.image(path, alt: "Frame")))
    #expect(MarkdownInline.parse("![](prints/frame.png)![](prints/frame.png)").count == 2)
    let code = MarkdownInline.parse("« \u{60}![](prints/frame.png)\u{60} »")
    #expect(!code.contains(.image(path, alt: "")))
}

@MainActor
@Test func markdownResolvesOnlyLocalChallengeScreenshots() throws {
    let f = try NotesFixture()
    defer { f.cleanUp() }
    let store = f.makeNotes().screenshots
    let original = try store.save(samplePNG())
    let url = original.deletingLastPathComponent().appending(component: "Tela (1) #2.png")
    try FileManager.default.moveItem(at: original, to: url)
    for relative in [true, false] {
        let link = ScreenshotStore.markdown(url, fromNotes: relative)
        guard case .image(let path, _) = MarkdownInline.parse(link).first else {
            Issue.record("The gallery link did not parse as an image")
            return
        }
        #expect(store.previewURL(for: path)?.path == url.path)
    }
    let linked = url.deletingLastPathComponent().appending(component: "linked.png")
    try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: url)
    for path in [
        "prints/linked.png", "prints/missing.png", "prints/..%2Flinked.png",
        "https://example.org/prints/linked.png", url.absoluteString,
    ] {
        #expect(store.previewURL(for: try #require(URL(string: path))) == nil)
    }
}

@MainActor
@Test func droppingImagesInMarkdownSavesFilesAndInsertsAtTheDropPoint() async throws {
    let f = try NotesFixture()
    defer { f.cleanUp() }
    let notes = f.makeNotes()
    let before = "🔍 Evidência\n"
    notes.text = before + "\nFim"
    let target = NoteDropTarget(tab: "context", text: notes.text, index: before.utf16.count)
    let file = f.root.appending(component: "My Screenshot.png")
    let png = try samplePNG()
    try png.write(to: file)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.writeObjects([file as NSURL])
    #expect(DroppedImage.accepts(board))
    let files = DroppedImage.read(board)
    board.clearContents()
    board.setData(png, forType: .png)
    #expect(DroppedImage.accepts(board))
    let images = DroppedImage.read(board)
    await target.insert(files + images, into: notes, editor: nil)
    let saved = try notes.screenshots.files()
    #expect(saved.count == 2)
    #expect(notes.text.hasPrefix(before + "![](../prints/"))
    #expect(notes.text.hasSuffix(")\nFim"))
    for url in saved {
        #expect(notes.text.contains(ScreenshotStore.markdown(url, fromNotes: true)))
        #expect(try Data(contentsOf: url) == png)
    }
    #expect(try f.fileText("context") == notes.text)
    board.clearContents()
    board.setString("plain text", forType: .string)
    #expect(!DroppedImage.accepts(board))
}

@MainActor
@Test func pendingDropStaysInOriginalNote() async throws {
    let f = try NotesFixture()
    defer { f.cleanUp() }
    let notes = f.makeNotes()
    notes.text = "A B"
    let target = NoteDropTarget(tab: "context", text: notes.text, index: 2)
    notes.text = "Revised A B"
    notes.select("findings")
    notes.text = "Keep this draft"
    await target.insert([.bytes(try samplePNG())], into: notes, editor: nil)
    #expect(notes.text == "Keep this draft")
    #expect(try f.fileText("context").hasPrefix("Revised A ![](../prints/"))
    #expect(try f.fileText("context").hasSuffix(")B"))
}

@MainActor
@Test func failedDropDoesNotLeaveBrokenLinks() async throws {
    let f = try NotesFixture()
    defer { f.cleanUp() }
    let folder = f.challenge.folder
    let notes = NotesModel(
        challengeFolder: folder, library: f.library,
        budget: StorageBudget(folder: folder, limit: 10))
    notes.text = "draft"
    let target = NoteDropTarget(tab: "context", text: notes.text, index: 0)
    await target.insert([.bytes(try samplePNG())], into: notes, editor: nil)
    #expect(notes.failureMessage != nil)
    #expect(notes.text == "draft")
    #expect(try notes.screenshots.files().isEmpty)
}

@MainActor
@Test func liveMarkdownPreservesSourceAndRevealsTheLineBeingEdited() throws {
    let fixture = try NotesFixture()
    defer { fixture.cleanUp() }
    let notes = fixture.makeNotes()
    let markdown =
        "# Findings\n🔎 **Result** and *notes*\n\u{60}\u{60}\u{60}\n**literal**\n\u{60}\u{60}\u{60}"
    let text = markdown as NSString
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 460, height: 280), styleMask: [.borderless],
        backing: .buffered, defer: false)
    let view = MarkdownTextView.scrollableTextView()
    let editor = try #require(view.documentView as? MarkdownTextView)
    editor.notes = notes
    editor.isRichText = false
    editor.string = markdown
    window.contentView = view
    window.makeFirstResponder(editor)
    editor.setSelectedRange(NSRange(location: 2, length: 0))
    let storage = try #require(editor.textStorage)
    func color(_ index: Int) -> NSColor? {
        storage.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor
    }
    editor.live.render(editor)
    let stars = text.range(of: "**Result").location
    #expect(color(0) != .clear)
    #expect(color(stars) == .clear)
    #expect(color(text.range(of: "**literal").location) != .clear)
    let bold = try #require(storage.attribute(.font, at: stars + 2, effectiveRange: nil) as? NSFont)
    #expect(NSFontManager.shared.traits(of: bold).contains(.boldFontMask))
    editor.setSelectedRange(NSRange(location: stars + 3, length: 0))
    editor.live.render(editor)
    #expect(color(stars) != .clear)
    #expect(color(0) == .clear)
    #expect(editor.selectedRange().location == stars + 3)
    #expect(editor.string == markdown)
    notes.text = editor.string
    notes.saveNow()
    #expect(try fixture.fileText("context") == markdown)
}
