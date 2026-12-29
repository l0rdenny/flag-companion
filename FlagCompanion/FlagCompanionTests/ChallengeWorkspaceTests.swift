import AppKit
import Foundation
import LogStore
import TerminalKit
import Testing

@testable import FlagCompanion

/// Records what the workspace asks of a terminal, without starting a shell.
@MainActor
private final class FakeTerminal: TerminalEmulating, TerminalHistoryDisplaying {
    var reportedDirectory: URL?
    var history = ""
    func displayHistory(_ text: String) { history = text }
    let view = NSView()
    var hasRunningCommand = false
    var onExit: (() -> Void)?
    let output = TerminalOutput()
    private(set) var startedLaunch: ShellLaunch?
    private(set) var wasTerminated = false

    func start(_ launch: ShellLaunch) { startedLaunch = launch }
    /// Like the real terminal, ending the shell finishes its output.
    func terminate() {
        wasTerminated = true
        output.finish()
    }

    /// The shell prints `text`, markers included.
    func prints(_ text: String) {
        output.send(Array(text.utf8))
    }

    /// The shell exits on its own, as after `exit`.
    func shellExits() {
        output.finish()
        onExit?()
    }
    var selection: String?
    func locateCommand(id: String, text: String) {}
    func markCommand(id: String, input: Bool, enabled: Bool) {}
    func focus() {}
}

private let challengeFolder = URL(filePath: "/tmp/CTFs/pico/enc", directoryHint: .isDirectory)

// Never the real folder in Application Support: tests must not write outside their own files.
private let shellIntegration = URL(filePath: "/tmp/FlagCompanion/zsh", directoryHint: .isDirectory)

@MainActor
private final class WorkspaceFixture {
    private(set) var terminals: [FakeTerminal] = []
    private(set) var confirmations = 0
    var userConfirmsClose = false
    let folder: URL

    init(challengeFolder folder: URL = challengeFolder) {
        self.folder = folder
    }

    private(set) lazy var workspace = ChallengeWorkspace(
        challengeFolder: folder,
        shell: "/bin/zsh",
        shellIntegration: shellIntegration,
        makeTerminal: { [unowned self] in
            let terminal = FakeTerminal()
            terminals.append(terminal)
            return terminal
        },
        confirmClosingRunningTab: { [unowned self] _ in
            confirmations += 1
            return userConfirmsClose
        }
    )

    func openTabs(_ count: Int) {
        for _ in 0..<count { workspace.openTab() }
    }
}

@MainActor
@Test func newTabStartsLoginShellInFilesFolderAndIsSelected() throws {
    let fixture = WorkspaceFixture()
    fixture.openTabs(2)
    let launch = try #require(fixture.terminals[1].startedLaunch)
    #expect(launch.currentDirectory == "/tmp/CTFs/pico/enc/files")
    #expect(launch.processName == "-zsh")
    #expect(fixture.workspace.selectedTab?.name == "Terminal 2")
}

@MainActor
@Test func newTabStartsZshFromTheIntegrationFolder() throws {
    let fixture = WorkspaceFixture()
    fixture.openTabs(1)
    let launch = try #require(fixture.terminals[0].startedLaunch)
    #expect(launch.environment.contains("ZDOTDIR=/tmp/FlagCompanion/zsh"))
}

@MainActor
@Test func closingSelectedTabSelectsItsNeighbour() {
    let fixture = WorkspaceFixture()
    fixture.openTabs(3)
    fixture.workspace.selectTab(atPosition: 1)
    fixture.workspace.requestCloseSelectedTab()
    #expect(fixture.terminals[1].wasTerminated)
    #expect(fixture.workspace.tabs.map(\.number) == [1, 3])
    #expect(fixture.workspace.selectedTab?.number == 3)
}

@MainActor
@Test func runningTabAsksBeforeClosingAndStaysWhenCancelled() {
    let fixture = WorkspaceFixture()
    fixture.openTabs(1)
    fixture.terminals[0].hasRunningCommand = true
    fixture.workspace.requestCloseSelectedTab()
    #expect(fixture.confirmations == 1)
    #expect(fixture.workspace.tabs.count == 1)
    #expect(!fixture.terminals[0].wasTerminated)
}

@MainActor
@Test func idleTabClosesWithoutAsking() {
    let fixture = WorkspaceFixture()
    fixture.openTabs(1)
    fixture.workspace.requestCloseSelectedTab()
    #expect(fixture.confirmations == 0)
    #expect(fixture.workspace.tabs.isEmpty)
    #expect(fixture.workspace.selectedTabID == nil)
}

@MainActor
@Test func shellExitRemovesItsTab() {
    let fixture = WorkspaceFixture()
    fixture.openTabs(2)
    fixture.terminals[0].onExit?()
    #expect(fixture.workspace.tabs.map(\.number) == [2])
}

@MainActor
@Test func commandNineSelectsLastTab() {
    let fixture = WorkspaceFixture()
    fixture.openTabs(3)
    fixture.workspace.selectTab(atPosition: 0)
    fixture.workspace.selectTab(atPosition: 8)
    #expect(fixture.workspace.selectedTab?.number == 3)
    fixture.workspace.selectTab(atPosition: 5)
    #expect(fixture.workspace.selectedTab?.number == 3)
}

@MainActor
@Test func closingWindowEndsEveryShell() {
    let fixture = WorkspaceFixture()
    fixture.openTabs(2)
    fixture.workspace.closeAllTabs()
    #expect(fixture.terminals.allSatisfy { $0.wasTerminated })
    #expect(fixture.workspace.tabs.isEmpty)
}

@MainActor
@Test func leavingWithIdleTabsDoesNotAsk() {
    let fixture = WorkspaceFixture()
    fixture.openTabs(2)
    fixture.workspace.requestLeave()
    #expect(fixture.confirmations == 0)
    #expect(fixture.workspace.isLeaving)
}

@MainActor
@Test func leavingIsCancelledWhenARunningTabIsKept() {
    let fixture = WorkspaceFixture()
    fixture.openTabs(2)
    fixture.terminals[1].hasRunningCommand = true
    fixture.workspace.requestLeave()
    #expect(fixture.confirmations == 1)
    #expect(!fixture.workspace.isLeaving)
    #expect(fixture.workspace.tabs.count == 2)
}

// MARK: - Session log

/// A challenge folder with an empty `logs/`, in the test's own temporary folder.
private func temporaryChallengeFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory
        .appending(
            path: "ChallengeWorkspaceTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
        at: folder.appending(path: "logs"), withIntermediateDirectories: true)
    return folder
}

/// Waits for the tab's recording to write its last line, then reads the log.
@MainActor
private func logLines(of tab: TerminalTab, in folder: URL) async throws -> [LogLine] {
    await tab.recording?.value
    let text = try String(
        contentsOf: folder.appending(path: "logs/t\(tab.number)-terminal-\(tab.number).jsonl"),
        encoding: .utf8)
    return try text.split(separator: "\n").compactMap { try LogLine.decode(String($0)) }
}

@MainActor
@Test func closingATabLogsSessionStartThenSessionEndClosed() async throws {
    let folder = try temporaryChallengeFolder()
    let fixture = WorkspaceFixture(challengeFolder: folder)
    fixture.openTabs(1)
    let tab = try #require(fixture.workspace.selectedTab)
    fixture.workspace.requestClose(tab)

    let lines = try await logLines(of: tab, in: folder)
    #expect(lines.map(\.seq) == [1, 2])
    guard case .sessionStart(let start) = lines.first?.event else {
        Issue.record("the first line is not session_start")
        return
    }
    #expect(start.term == "t1")
    #expect(start.tabName == "Terminal 1")
    #expect(start.shell == "/bin/zsh")
    #expect(start.integration)
    #expect(lines.last?.event == .sessionEnd(reason: .closed))
}

@MainActor
@Test func commandsAreLoggedBetweenSessionStartAndSessionEnd() async throws {
    let folder = try temporaryChallengeFolder()
    let fixture = WorkspaceFixture(challengeFolder: folder)
    fixture.openTabs(1)
    let tab = try #require(fixture.workspace.selectedTab)
    fixture.terminals[0].prints(
        "\u{1B}]133;A\u{07}% \u{1B}]133;C;cmdline_url=ls\u{07}a.txt\r\n\u{1B}]133;D;0\u{07}")
    fixture.workspace.requestClose(tab)

    let types = try await logLines(of: tab, in: folder).map(\.event.type)
    #expect(types == ["session_start", "command_start", "command_end", "session_end"])
}

@MainActor
@Test func aReopenedChallengeNumbersTabsPastItsExistingLogs() async throws {
    let folder = try temporaryChallengeFolder()
    let yesterday = folder.appending(path: "logs/t2-terminal-2.jsonl")
    try Data("{\"v\":1,\"seq\":57,\"ts\":\"2026-12-11T1".utf8).write(to: yesterday)
    let fixture = WorkspaceFixture(challengeFolder: folder)
    fixture.openTabs(1)
    let tab = try #require(fixture.workspace.selectedTab)
    #expect(tab.number == 3)
    #expect(tab.name == "Terminal 3")

    fixture.workspace.requestClose(tab)
    #expect(try await logLines(of: tab, in: folder).first?.seq == 1)
    #expect(try String(contentsOf: yesterday, encoding: .utf8).hasSuffix("2026-12-11T1"))  // untouched
}

@MainActor
@Test func exitInTheShellLogsSessionEndShellExited() async throws {
    let folder = try temporaryChallengeFolder()
    let fixture = WorkspaceFixture(challengeFolder: folder)
    fixture.openTabs(1)
    let tab = try #require(fixture.workspace.selectedTab)
    fixture.terminals[0].shellExits()

    let lines = try await logLines(of: tab, in: folder)
    #expect(lines.last?.event == .sessionEnd(reason: .shellExited))
}

@MainActor
@Test func closingTheWindowLogsSessionEndClosedForEveryTab() async throws {
    let folder = try temporaryChallengeFolder()
    let fixture = WorkspaceFixture(challengeFolder: folder)
    fixture.openTabs(2)
    let tabs = fixture.workspace.tabs
    fixture.workspace.closeAllTabs()

    for tab in tabs {
        #expect(try await logLines(of: tab, in: folder).last?.event == .sessionEnd(reason: .closed))
    }
}

@MainActor
@Test func recordedGapSeparatesCommandBoundariesAndExcludesScreenText() async throws {
    let folder = try temporaryChallengeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let fixture = WorkspaceFixture(challengeFolder: folder)
    fixture.openTabs(1)
    let tab = try #require(fixture.workspace.selectedTab)
    fixture.terminals[0].prints("\u{1B}]133;C;cmdline_url=vim\u{07}before\n\u{1B}[?104")
    fixture.terminals[0].prints("9hhidden\u{1B}[?1049lafter\n\u{1B}]133;D;0\u{07}")
    fixture.workspace.requestClose(tab)

    let events = try await logLines(of: tab, in: folder).map(\.event)
    try #require(
        events.map(\.type) == [
            "session_start", "command_start", "raw_chunk", "untracked", "command_end",
            "session_end",
        ])
    #expect(events[2] == .rawChunk(id: "c1", output: "before\n"))
    #expect(events[3] == .untracked(id: "c1", cmd: "vim", reason: .alternateScreen))
    guard case .commandEnd("c1", 0, let output, _, _, _) = events[4] else {
        Issue.record("Expected the original command to finish normally")
        return
    }
    #expect(output == "after\n")
    #expect(!tab.isUntracked)
}

@MainActor
@Test func longCommandKeepsItsMiddleAndCountsEachByteOnce() async throws {
    let folder = try temporaryChallengeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let fixture = WorkspaceFixture(challengeFolder: folder)
    fixture.openTabs(1)
    let tab = try #require(fixture.workspace.selectedTab)
    let body =
        String(repeating: "a", count: 16_383) + "á" + String(repeating: "line\n", count: 20_000)
    fixture.terminals[0].prints(
        "\u{1B}]133;C;cmdline_url=ssh%20box\u{07}" + body + "\u{1B}]133;D;0\u{07}")
    fixture.workspace.requestClose(tab)
    let events = try await logLines(of: tab, in: folder).map(\.event)
    let chunks = events.compactMap { event -> String? in
        guard case .rawChunk("c1", let text) = event else { return nil }
        return text
    }
    #expect(chunks.count > 4)
    guard case .commandEnd("c1", 0, let tail, false, let bytes, _) = events.dropLast().last else {
        Issue.record("Missing command end")
        return
    }
    #expect(bytes == body.utf8.count)
    #expect(chunks.joined() + tail == body)
}

@MainActor
@Test func shellWithoutHooksRecordsRawOutputAndReportsNoIntegration() async throws {
    let folder = try temporaryChallengeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let terminal = FakeTerminal()
    let workspace = ChallengeWorkspace(
        challengeFolder: folder, shell: "/bin/bash",
        shellIntegration: shellIntegration, makeTerminal: { terminal })
    workspace.openTab()
    let tab = try #require(workspace.selectedTab)
    terminal.prints("remote text\n")
    workspace.requestClose(tab)
    let lines = try await logLines(of: tab, in: folder)
    guard case .sessionStart(let start) = lines.first?.event else {
        Issue.record("Missing session metadata")
        return
    }
    #expect(!start.integration)
    #expect(lines.contains { $0.event == .rawChunk(id: nil, output: "remote text\n") })
}

@MainActor
@Test func overflowStopsOnlyRecordingAndLeavesAReadablePrefix() async throws {
    let folder = try temporaryChallengeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let fixture = WorkspaceFixture(challengeFolder: folder)
    fixture.openTabs(2)
    let first = fixture.workspace.tabs[0]
    let second = fixture.workspace.tabs[1]
    fixture.terminals[0].prints("\u{1B}]133;C;cmdline_url=long\u{07}accepted")
    fixture.terminals[0].output.send([UInt8](repeating: 65, count: 4 * 1024 * 1024 + 1))
    fixture.terminals[0].prints("ignored\u{1B}]133;D;0\u{07}")
    fixture.terminals[1].prints("\u{1B}]133;C;cmdline_url=ok\u{07}other\u{1B}]133;D;0\u{07}")
    fixture.workspace.requestClose(second)

    let events = try await logLines(of: first, in: folder).map(\.event)
    #expect(first.recordingOverflow)
    #expect(!fixture.terminals[0].wasTerminated)
    #expect(events.last == .sessionEnd(reason: .recordingOverflow))
    guard case .commandEnd("c1", nil, "accepted", true, 8, _) = events.dropLast().last else {
        Issue.record("Expected an interrupted command with only its accepted output")
        return
    }
    let other = try await logLines(of: second, in: folder).map(\.event)
    #expect(other.last == .sessionEnd(reason: .closed))
    #expect(!second.recordingOverflow)
    fixture.workspace.requestClose(first)
}

@MainActor
@Test func pausedSSHResumesWithAGapAndSelectionIsIndependent() async throws {
    let folder = try temporaryChallengeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let fixture = WorkspaceFixture(challengeFolder: folder)
    fixture.openTabs(2)
    let tab = fixture.workspace.tabs[0]
    let terminal = fixture.terminals[0]
    terminal.prints("\u{1B}]133;C;cmdline_url=ssh%20box\u{07}before\n")
    terminal.selection = "selected\n🔑"
    tab.saveSelection()
    tab.togglePause()
    #expect(fixture.workspace.tabs[1].canRecord)
    terminal.selection = "secret"
    tab.saveSelection()
    terminal.prints("secret\n")
    tab.togglePause()
    terminal.prints("after\n\u{1B}]133;D;0\u{07}")
    fixture.workspace.closeAllTabs()
    let events = try await logLines(of: tab, in: folder).map(\.event)
    #expect(
        events.map(\.type) == [
            "session_start", "command_start", "raw_chunk", "evidence",
            "recording_paused", "recording_resumed", "command_end", "session_end",
        ])
    #expect(events.contains(.evidence(text: "selected\n🔑")))
    #expect(!String(describing: events).contains("secret"))
    #expect(tab.lastCommand?.incomplete == true)
    #expect(tab.lastCommand?.markdown.contains("before\nafter\n") == true)
}

@MainActor
@Test func privateCommandAndDirectoryStayPrivateAcrossResume() async throws {
    let folder = try temporaryChallengeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let fixture = WorkspaceFixture(challengeFolder: folder)
    fixture.openTabs(1)
    let tab = fixture.workspace.tabs[0]
    let terminal = fixture.terminals[0]
    tab.togglePause()
    terminal.prints("\u{1B}]7;file:///secret\u{07}\u{1B}]133;C;cmdline_url=secret\u{07}secret")
    tab.togglePause()
    terminal.prints(
        "secret\u{1B}]133;D;0\u{07}\u{1B}]133;C;cmdline_url=ok\u{07}visible\u{1B}]133;D;0\u{07}")
    fixture.workspace.requestClose(tab)
    let events = try await logLines(of: tab, in: folder).map(\.event)
    #expect(!String(describing: events).contains("secret"))
    #expect(events.contains(.commandStart(id: "c2", cmd: "ok", cwd: nil)))
    #expect(tab.lastCommand?.id == "c2")
}

@MainActor
@Test func undoTargetsTheHighlightedCommandAfterAnotherCommandCompletes() async throws {
    let folder = try temporaryChallengeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let fixture = WorkspaceFixture(challengeFolder: folder)
    fixture.openTabs(1)
    let tab = fixture.workspace.tabs[0]
    let undo = UndoManager()
    tab.undoManager = undo
    let terminal = fixture.terminals[0]
    tab.highlight(input: true)
    terminal.prints("\u{1B}]133;C;cmdline_url=first\u{07}a\u{1B}]133;D;0\u{07}")
    for _ in 0..<200 where tab.lastCommand == nil { try await Task.sleep(for: .milliseconds(5)) }
    undo.beginUndoGrouping()
    tab.highlight(input: false)
    undo.endUndoGrouping()
    terminal.prints("\u{1B}]133;C;cmdline_url=second\u{07}b\u{1B}]133;D;0\u{07}")
    for _ in 0..<200 where tab.lastCommand?.id != "c2" {
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(tab.lastCommand?.id == "c2")
    undo.undo()
    fixture.workspace.requestClose(tab)
    let events = try await logLines(of: tab, in: folder).map(\.event)
    #expect(events.contains(.highlight(target: "c1", part: .output)))
    #expect(events.contains(.unhighlight(target: "c1", part: .output)))
    #expect(tab.marks.isEmpty)
}

@MainActor
@Test func sendToFindingsLogsOnlySuccessfulWrites() async throws {
    let folder = try temporaryChallengeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let fixture = WorkspaceFixture(challengeFolder: folder)
    fixture.openTabs(1)
    let tab = fixture.workspace.tabs[0]
    fixture.terminals[0].prints("\u{1B}]133;C;cmdline_url=test\u{07}out\n\u{1B}]133;D;0\u{07}")
    for _ in 0..<200 where tab.lastCommand == nil { try await Task.sleep(for: .milliseconds(5)) }
    tab.sendToFindings(nil)
    let notesFixture = try NotesFixture()
    defer { notesFixture.cleanUp() }
    let notes = notesFixture.makeNotes()
    tab.sendToFindings(notes)
    fixture.workspace.requestClose(tab)
    let events = try await logLines(of: tab, in: folder).map(\.event)
    #expect(
        events.filter { $0.type == "sent_to_notes" } == [
            .sentToNotes(target: "c1", file: "findings.md")
        ])
    #expect(try notesFixture.fileText("findings").contains("$ test\nout\n"))
}

@MainActor
@Test func noticeDoesNotReplaceRecordingStatus() throws {
    let fixture = WorkspaceFixture()
    fixture.workspace.openTab()
    defer { fixture.workspace.closeAllTabs() }
    let tab = try #require(fixture.workspace.selectedTab)
    tab.show("Sent to Findings")
    #expect(tab.notice == "Sent to Findings")
    #expect(tab.status == "Recording")
    tab.togglePause()
    tab.show("Test notice")
    #expect(tab.status == "Recording paused")
}

@MainActor
@Test func movingTerminalTabsPreservesSessionsAndSelection() {
    let fixture = WorkspaceFixture()
    fixture.openTabs(3)
    let workspace = fixture.workspace
    defer { workspace.closeAllTabs() }
    let ids = workspace.tabs.map(\.id)
    workspace.reorderTabs(reorderedTabs(ids, moving: [ids[2]], before: ids[0]))
    #expect(workspace.tabs.map(\.id) == [ids[2], ids[0], ids[1]])
    #expect(workspace.selectedTabID == ids[2])
    #expect(fixture.terminals.count == 3)
    #expect(fixture.terminals.allSatisfy { !$0.wasTerminated })
    workspace.selectTab(atPosition: 1)
    #expect(workspace.selectedTabID == ids[0])
}

@MainActor
@Test func newTabStartsPausedBeforeFirstBytes() async throws {
    let folder = try temporaryChallengeFolder()
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }
    var policy = RecordingPreferences(defaults)
    policy.startPaused = true
    policy.save(to: defaults)
    let terminal = FakeTerminal()
    let workspace = ChallengeWorkspace(
        challengeFolder: folder, preferences: defaults, shellIntegration: nil,
        makeTerminal: { terminal })
    workspace.openTab()
    let tab = try #require(workspace.selectedTab)
    #expect(tab.isPaused)
    terminal.prints("private")
    tab.togglePause()
    terminal.prints("visible")
    workspace.requestClose(tab)
    let lines = try await logLines(of: tab, in: folder)
    #expect(lines.dropFirst().dropLast().map(\.event) == [
        .recordingPaused, .recordingResumed, .rawChunk(id: nil, output: "visible")
    ])
}

@MainActor
@Test func switchingTabsDismissesTerminalSearch() {
    let fixture = WorkspaceFixture()
    fixture.openTabs(2)
    fixture.workspace.searchRequest = UUID()
    fixture.workspace.selectTab(atPosition: 0)
    #expect(fixture.workspace.searchRequest == nil)
    fixture.workspace.closeAllTabs()
}

@MainActor
@Test func restoresRecordedTabsWithoutReplayingInputOrDuplicatingLogs() async throws {
    let folder = try temporaryChallengeFolder()
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }
    let subfolder = folder.appending(path: "files/work", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: true)
    func makeWorkspace() -> ChallengeWorkspace {
        ChallengeWorkspace(challengeFolder: folder, preferences: defaults,
                           shellIntegration: nil, makeTerminal: { FakeTerminal() })
    }
    let first = makeWorkspace()
    first.openInitialTabs(nil)
    first.openTab()
    first.openTab()
    let closed = first.tabs[1]
    first.requestClose(closed)
    await closed.recording?.value
    let left = first.tabs[0], right = first.tabs[1]
    left.name = "local"
    right.name = "notes"
    let a = try #require(left.terminal as? FakeTerminal)
    let b = try #require(right.terminal as? FakeTerminal)
    a.reportedDirectory = subfolder
    a.prints("\u{1B}]133;C;cmdline_url=ls\u{07}alpha\u{1B}]133;D;0\u{07}")
    b.prints("beta")
    right.togglePause()
    b.prints("private")
    first.reorderTabs([right.id, left.id])
    first.selectTab(atPosition: 0)
    first.saveAndCloseTabs()

    let second = makeWorkspace()
    second.openInitialTabs(await ChallengeWorkspace.restoration(for: folder, preferences: defaults))
    #expect(second.tabs.map(\.name) == ["notes", "local"])
    #expect(second.selectedTab?.name == "notes")
    let restored = try #require(second.tabs.first)
    #expect(restored.isPaused)
    #expect((restored.terminal as? FakeTerminal)?.history == "beta")
    let local = try #require(second.tabs.last?.terminal as? FakeTerminal)
    #expect(local.history == "$ ls\nalpha")
    #expect(local.startedLaunch?.currentDirectory == subfolder.resolvingSymlinksInPath().path)
    #expect(restored.number > right.number)
    let logs = second.tabs.map { $0.sessionLogs.last! }
    second.saveAndCloseTabs()
    let third = await ChallengeWorkspace.restoration(for: folder, preferences: defaults)
    #expect(third?.history == ["beta", "$ ls\nalpha"])
    for file in logs {
        let data = try String(contentsOf: folder.appending(path: "logs/" + file), encoding: .utf8)
        #expect(!data.contains("alpha") && !data.contains("beta"))
    }
}
