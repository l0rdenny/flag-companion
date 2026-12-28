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
    try await Task.sleep(for: .milliseconds(300))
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
    #expect(notes.tabs == ["context", "findings", "tools"])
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
    #expect(notes.tabs == ["context", "findings"])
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
    #expect(notes.selectedTab == "findings")
    #expect(try fixture.fileText("tools") == "my commands")
    notes.closeTab("findings")
    #expect(notes.openTabs.isEmpty)
    #expect(notes.reopenableTabs == ["context", "findings", "tools"])
    notes.select("tools")
    #expect(notes.openTabs == ["tools"])
    #expect(notes.text == "my commands")
    notes.select("context")
    #expect(notes.selectedTab == "context")
    #expect(notes.reopenableTabs == ["findings"])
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
    #expect(notes.openTabs == ["context", "findings"])
    #expect(notes.hasUnsavedChanges)
}
