import AppKit
import ChallengeLibrary
import Foundation
import Testing

@testable import FlagCompanion

@MainActor
@Test func bundledPalettesHaveFullANSITables() {
    #expect(AppTheme.allCases.count == 12)
    for theme in AppTheme.allCases {
        #expect(theme.palette.ansi.count == 16)
        #expect(theme.palette.ansi.allSatisfy { $0 <= 0xFFFFFF })
        #expect(theme.palette.text != theme.palette.terminal)
    }
    #expect(AppTheme.companion.palette.terminal == 0x0F130F)
    #expect(AppTheme.companion.palette.cursor == 0x98D78D)
    #expect(AppTheme.unix.palette.terminal == 0x000000)
    #expect(AppTheme.oficina.palette.accent == 0xFFBF00)
}

@MainActor
@Test func librarySearchAndRecentChallenges() throws {
    let name = UUID().uuidString
    let root = FileManager.default.temporaryDirectory.appending(
        path: name, directoryHint: .isDirectory)
    let defaults = try #require(UserDefaults(suiteName: name))
    defer {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: root)
    }
    let model = LibraryModel(rootFolder: root, preferences: defaults)
    model.reload()
    #expect(model.createCTF(named: "Orbit") == nil)
    let ctf = try #require(model.createdCTF)
    for title in ["One", "Two", "Three", "Four"] {
        let draft = ChallengeDraft(
            name: title, category: title == "One" ? "Web" : "Misc", ctfFolder: ctf)
        #expect(model.createChallenge(from: draft) == nil)
        let item = try #require(model.selectedChallenge)
        model.markStarted(item)
    }
    #expect(model.filteredCTFs(" ORBIT ").first?.challenges.count == 4)
    #expect(model.filteredCTFs("WeB").first?.challenges.first?.metadata.name == "One")
    #expect(model.filteredCTFs("absent").isEmpty)
    let two = try #require(model.filteredCTFs("two").first?.challenges.first)
    model.markStarted(two)
    let reopened = LibraryModel(rootFolder: root, preferences: defaults)
    reopened.reload()
    #expect(reopened.recentChallenges.map(\.metadata.name) == ["Two", "Four", "Three"])
    try FileManager.default.removeItem(at: two.folder)
    reopened.reload()
    #expect(reopened.recentChallenges.map(\.metadata.name) == ["Four", "Three", "One"])
}

@MainActor
@Test func lastOpenedSurvivesRelaunchAndReopeningUpdatesTheDate() throws {
    let suite = UUID().uuidString
    let root = FileManager.default.temporaryDirectory.appending(
        path: suite, directoryHint: .isDirectory)
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let model = LibraryModel(rootFolder: root, preferences: defaults)
    model.reload()
    #expect(model.createCTF(named: "Orbit") == nil)
    let draft = ChallengeDraft(
        name: "Lost Frames", category: "Forensics", ctfFolder: model.createdCTF)
    #expect(model.createChallenge(from: draft) == nil)
    let item = try #require(model.selectedChallenge)
    defaults.set([item.folder.path], forKey: "library.recentChallenges")
    let migrated = LibraryModel(rootFolder: root, preferences: defaults)
    migrated.reload()
    #expect(migrated.recentChallenges.first?.folder == item.folder)
    #expect(migrated.lastOpened(item) == nil)
    let first = Date(timeIntervalSince1970: ceil(Date.now.timeIntervalSince1970))
    migrated.markStarted(item, at: first)
    #expect(migrated.lastOpened(item) == first)
    let later = first.addingTimeInterval(600)
    migrated.markStarted(try #require(migrated.challenge(at: item.folder)), at: later)
    let reopened = LibraryModel(rootFolder: root, preferences: defaults)
    reopened.reload()
    #expect(reopened.lastOpened(item) == later)
    #expect(reopened.recentChallenges.count == 1)
    #expect(reopened.scan.ctfs.first?.sections.first?.name == "forensics")
}

@MainActor
@Test func inlineCreationKeepsDraftWhenSwitchingCTFsAndResetsOnCancel() {
    let model = LibraryModel()
    let first = URL(filePath: "/tmp/first")
    let second = URL(filePath: "/tmp/second")
    model.creation = .ctf
    model.draft.name = "First CTF"
    model.creation = .challenge(first)
    #expect(model.draft.name.isEmpty)
    #expect(model.draft.ctfFolder == first)
    model.draft.name = "Lost Frames"
    model.draft.points = "25"
    model.creation = .challenge(second)
    #expect(model.draft.name == "Lost Frames")
    #expect(model.draft.points == "25")
    #expect(model.draft.ctfFolder == second)
    model.creation = nil
    #expect(model.draft.name.isEmpty)
    #expect(model.draft.ctfFolder == nil)
}

@MainActor
@Test func returningToLibraryRestoresBrowsingContext() throws {
    let fixture = try NotesFixture()
    defer { fixture.cleanUp() }
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let other = try LibraryFolders.createCTF(named: "other", in: fixture.root)
    let model = LibraryModel(rootFolder: fixture.root, preferences: defaults)
    model.reload()
    model.searchText = "crypto"
    model.collapsedFolders = [other.folder]
    model.scrollOffset = 120
    model.openChallenge(fixture.challenge)
    #expect(model.activeChallengeFolder == fixture.challenge.folder)
    #expect(model.selectedChallenge?.metadata.status == .inProgress)
    model.returnToLibrary()
    #expect(model.activeChallengeFolder == nil)
    #expect(model.searchText == "crypto")
    #expect(model.collapsedFolders == [other.folder])
    #expect(model.scrollOffset == 120)
    #expect(model.recentChallenges.first?.folder == fixture.challenge.folder)
}

@Test func firstRunPersistsOnlyAfterConfirmation() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    #expect(RootFolderPreference.needsSetup(in: defaults))
    let folder = RootFolderPreference.defaultFolder
    RootFolderPreference.completeSetup(folder, in: defaults)
    #expect(!RootFolderPreference.needsSetup(in: defaults))
    #expect(RootFolderPreference.load(from: defaults).path == folder.path)
    defaults.removePersistentDomain(forName: suite)
    RootFolderPreference.save(folder, to: defaults)
    #expect(!RootFolderPreference.needsSetup(in: defaults))
}

@MainActor
@Test func setupCommitsOnlyAfterPreparingFolder() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    let root = FileManager.default.temporaryDirectory.appending(path: suite)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    var policy = RecordingPreferences(defaults)
    #expect(policy.recordOutput)
    #expect(!policy.startPaused)
    policy.recordOutput = false
    policy.startPaused = true
    let model = LibraryModel(preferences: defaults)
    #expect(model.needsSetup)
    try Data().write(to: root)
    var themes = ThemeSelection(defaults)
    themes.app = .nord
    themes.sync = false
    themes.terminal = .mocha
    let invalid = root.appending(path: "folder")
    #expect(throws: (any Error).self) { try model.finishSetup(at: invalid, recording: policy, themes: themes) }
    #expect(LibraryModel(preferences: defaults).needsSetup)
    #expect(RecordingPreferences(defaults).recordOutput)
    #expect(ThemeSelection(defaults).app == .companion)
    try FileManager.default.removeItem(at: root)
    try model.finishSetup(at: root, recording: policy, themes: themes)
    let reopened = LibraryModel(preferences: defaults)
    #expect(!reopened.needsSetup)
    let saved = ThemeSelection(defaults)
    #expect(saved.app == .nord)
    #expect(!saved.sync)
    #expect(saved.terminal == .mocha)
    #expect(reopened.rootFolder.path == root.path)
    #expect(!RecordingPreferences(defaults).recordOutput)
    #expect(RecordingPreferences(defaults).startPaused)
}

@MainActor
@Test func terminalFontUsesInstalledFixedPitchFamiliesAndSafeFallback() {
    let fallback = TerminalFont(family: "Missing-\(UUID())", size: 17).resolved
    #expect(fallback == NSFont.monospacedSystemFont(ofSize: 17, weight: .regular))
    #expect(TerminalFont(family: "", size: -1).resolved.pointSize == 9)
    #expect(TerminalFont(family: "", size: 100).resolved.pointSize == 32)
    #expect(!TerminalFont.families.isEmpty)
    for family in TerminalFont.families {
        let font = TerminalFont(family: family, size: 15).resolved
        #expect(font.isFixedPitch)
        #expect(font.pointSize == 15)
    }
}
