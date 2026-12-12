import AppKit
import Foundation
import LogStore
import TerminalKit
import Testing

@testable import FlagCompanion

/// Records what the workspace asks of a terminal, without starting a shell.
@MainActor
private final class FakeTerminal: TerminalEmulating {
    let view = NSView()
    var hasRunningCommand = false
    var onExit: (() -> Void)?
    let (output, outputInput) = AsyncStream.makeStream(of: [UInt8].self)
    private(set) var startedLaunch: ShellLaunch?
    private(set) var wasTerminated = false

    func start(_ launch: ShellLaunch) { startedLaunch = launch }
    /// Like the real terminal, ending the shell finishes its output.
    func terminate() {
        wasTerminated = true
        outputInput.finish()
    }

    /// The shell prints `text`, markers included.
    func prints(_ text: String) {
        outputInput.yield(Array(text.utf8))
    }

    /// The shell exits on its own, as after `exit`.
    func shellExits() {
        outputInput.finish()
        onExit?()
    }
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
        .appending(path: "ChallengeWorkspaceTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
        at: folder.appending(path: "logs"), withIntermediateDirectories: true)
    return folder
}

/// Waits for the tab's recording to write its last line, then reads the log.
@MainActor
private func logLines(of tab: TerminalTab, in folder: URL) async throws -> [LogLine] {
    await tab.recording?.value
    let text = try String(contentsOf: folder.appending(path: "logs/t\(tab.number)-terminal-\(tab.number).jsonl"), encoding: .utf8)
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
    fixture.terminals[0].prints("\u{1B}]133;A\u{07}% \u{1B}]133;C;cmdline_url=ls\u{07}a.txt\r\n\u{1B}]133;D;0\u{07}")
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
