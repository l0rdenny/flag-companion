import ChallengeLibrary
import Foundation
import LogStore
import Observation
import TerminalKit

/// One terminal tab in a challenge workspace. The name is editable; the number
/// stays fixed, because the spec names log files `t<N>-<name>.jsonl`, and it
/// is never reused within the challenge, so every session has its own file.
@Observable
final class TerminalTab: Identifiable {
    let id = UUID()
    let number: Int
    @ObservationIgnored var sessionLogs: [String] = []
    var isUntracked = false
    var recordingOverflow = false
    var writeFailed = false
    var isPaused = false
    var lastCommand: RecordedCommand?
    var marks: Set<String> = []
    var notice: String?
    @ObservationIgnored var noticeTask: Task<Void, Never>?
    @ObservationIgnored weak var undoManager: UndoManager?
    var name: String
    let terminal: any TerminalEmulating
    /// Parses the terminal's output into commands; ends when the shell exits.
    @ObservationIgnored var recording: Task<Void, Never>?
    /// Set before the app ends the shell (the tab's close button, the window
    /// closing), so the log says `closed` instead of `shell_exited`. It must
    /// be set before `terminate()`, which lets `recording` reach its end.
    @ObservationIgnored var closedByApp = false

    init(number: Int, terminal: any TerminalEmulating) {
        self.number = number
        self.name = "Terminal \(number)"
        self.terminal = terminal
    }
}

/// The terminals of one open challenge. Every tab runs a login shell in the
/// challenge's `files/` folder and keeps running while other tabs are shown.
///
/// ```swift
/// let workspace = ChallengeWorkspace(challengeFolder: folder)
/// workspace.openTab()
/// ```
@Observable
final class ChallengeWorkspace {
    let challengeFolder: URL
    let budget: StorageBudget
    let notes: NotesModel?
    var recordingFailed = false
    var storageError: String?

    func expandStorage(using library: LibraryModel) {
        guard var challenge = library.challenge(at: challengeFolder) else { return }
        let usage = budget.usage
        let base = usage.limit
        guard base <= Int.max - StorageBudget.defaultLimit else { return }
        let expanded = base + StorageBudget.defaultLimit
        challenge.metadata.storageLimitBytes = expanded
        do {
            try LibraryFolders.save(challenge)
            budget.expand(to: expanded)
            library.reload()
        } catch {
            storageError = libraryFailureMessage(for: error)
        }
    }

    @ObservationIgnored private let preferences: UserDefaults
    private(set) var tabs: [TerminalTab] = []
    var searchRequest: UUID?
    var selectedTabID: TerminalTab.ID? {
        didSet {
            if selectedTabID != oldValue { searchRequest = nil }
        }
    }

    var selectedScreen: (any TerminalScreen)? { selectedTab?.terminal as? any TerminalScreen }
    /// Set when the user goes back to the library; the window then closes itself.
    private(set) var isLeaving = false

    /// Starts past the challenge's existing logs, so a reopened challenge
    /// never writes into yesterday's files.
    @ObservationIgnored private var nextTabNumber: Int
    @ObservationIgnored private let shell: String
    @ObservationIgnored private let shellIntegration: URL?
    @ObservationIgnored private let makeTerminal: @MainActor () -> any TerminalEmulating
    @ObservationIgnored private let confirmClosingRunningTab: @MainActor (TerminalTab) -> Bool

    init(
        challengeFolder: URL,
        budget: StorageBudget? = nil,
        notes: NotesModel? = nil,
        preferences: UserDefaults = .standard,
        shell: String = UserShell.path(),
        shellIntegration: URL? = InstalledShellIntegration.folder,
        makeTerminal: @escaping @MainActor () -> any TerminalEmulating = { SwiftTermTerminal() },
        confirmClosingRunningTab: @escaping @MainActor (TerminalTab) -> Bool = TabCloseConfirmation
            .ask
    ) {
        self.challengeFolder = challengeFolder
        self.notes = notes
        self.budget = budget ?? StorageBudget(folder: challengeFolder)
        self.nextTabNumber = LogFiles.nextTerminalNumber(
            in: challengeFolder.appending(
                path: ChallengeSubfolder.logs.rawValue, directoryHint: .isDirectory))
        self.preferences = preferences
        self.shell = shell
        self.shellIntegration = shellIntegration
        self.makeTerminal = makeTerminal
        self.confirmClosingRunningTab = confirmClosingRunningTab
    }

    var filesFolder: URL {
        challengeFolder.appending(
            path: ChallengeSubfolder.files.rawValue, directoryHint: .isDirectory)
    }

    func reorderTabs(_ ids: [TerminalTab.ID]) {
        let existing = Dictionary(uniqueKeysWithValues: tabs.map { ($0.id, $0) })
        guard ids.count == tabs.count, Set(ids) == Set(existing.keys) else { return }
        tabs = ids.compactMap { existing[$0] }
    }

    var selectedTab: TerminalTab? { tabs.first { $0.id == selectedTabID } }

    private static var pendingWrites: [URL: Task<Void, Never>] = [:]

    static func restoration(for folder: URL, preferences: UserDefaults = .standard) async -> RestoredTerminals? {
        await pendingWrites[folder]?.value
        guard let layout = TerminalLayout.load(folder, from: preferences) else { return nil }
        return await Task.detached { RestoredTerminals(layout: layout, folder: folder) }.value
    }

    func openInitialTabs(_ restored: RestoredTerminals?) {
        guard tabs.isEmpty else { return }
        guard let restored, !restored.layout.tabs.isEmpty else { openTab(); return }
        nextTabNumber = max(nextTabNumber, LogFiles.nextTerminalNumber(in: challengeFolder.appending(path: "logs")))
        for (saved, history) in zip(restored.layout.tabs, restored.history) {
            openTab(saved: saved, history: history)
        }
        if tabs.indices.contains(restored.layout.selected) {
            selectedTabID = tabs[restored.layout.selected].id
        }
    }

    func openTab() { openTab(saved: nil, history: "") }

    private func openTab(saved: TerminalLayout.Tab?, history: String) {
        let tab = TerminalTab(number: nextTabNumber, terminal: makeTerminal())
        if let saved { tab.name = saved.name }
        let file = logFile(for: tab)
        tab.sessionLogs = Array(((saved?.logs ?? []) + [file.lastPathComponent]).suffix(32))
        let directory = TerminalLayout.localDirectory(saved?.directory, under: filesFolder) ?? filesFolder
        var policy = RecordingPreferences(preferences)
        if let saved { policy.startPaused = saved.paused || policy.startPaused }
        if !history.isEmpty {
            (tab.terminal as? any TerminalHistoryDisplaying)?.displayHistory(history)
        }
        tab.isPaused = policy.startPaused
        nextTabNumber += 1
        // `exit` in the shell closes its tab, like macOS Terminal.
        tab.terminal.onExit = { [weak self, weak tab] in
            if let tab { self?.remove(tab) }
        }
        tab.recording = SessionRecording.start(
            tabNumber: tab.number, output: tab.terminal.output, logFile: file,
            sessionStart: sessionStart(for: tab, directory: directory),
            budget: budget, policy: policy,
            onFailure: { [weak self] in
                tab.writeFailed = true
                tab.show("Log write failed")
                self?.recordingFailed = true
            },
            onOverflow: { tab.recordingOverflow = true },
            onScreenChange: { tab.isUntracked = $0 },
            onCompleted: { command in
                tab.lastCommand = command
                tab.terminal.locateCommand(id: command.id, text: command.command)
            },
            onEvidence: { saved in
                tab.show(saved ? "Selection saved" : "Selection not saved. Expand storage.")
            },
            endReason: { tab.closedByApp ? .closed : .shellExited })
        tab.terminal.start(
            ShellLaunch.login(shell: shell, in: directory, integration: shellIntegration))
        tabs.append(tab)
        selectedTabID = tab.id
    }

    /// Closes the tab, asking first when a program is still running in it.
    func requestClose(_ tab: TerminalTab) {
        if tab.terminal.hasRunningCommand && !confirmClosingRunningTab(tab) { return }
        tab.closedByApp = true
        tab.terminal.terminate()
        remove(tab)
    }

    func requestCloseSelectedTab() {
        if let selectedTab { requestClose(selectedTab) }
    }

    /// Selects the tab at a zero-based position, as ⌘1 to ⌘9 do. ⌘9 always
    /// means the last tab, following macOS conventions.
    func selectTab(atPosition position: Int) {
        guard !tabs.isEmpty else { return }
        let index = position >= 8 ? tabs.count - 1 : position
        guard tabs.indices.contains(index) else { return }
        selectedTabID = tabs[index].id
    }

    /// Keep the challenge visible if a note cannot be saved or the user cancels.
    func requestLeave() {
        notes?.saveNow()
        guard notes?.hasUnsavedChanges != true else { return }
        for tab in tabs where tab.terminal.hasRunningCommand {
            guard confirmClosingRunningTab(tab) else { return }
        }
        isLeaving = true
    }

    func saveAndCloseTabs() {
        let saved = tabs.map { tab in
            let screen = tab.terminal as? any TerminalHistoryDisplaying
            let directory = tab.canRecord && !tab.writeFailed
                ? TerminalLayout.localDirectory(screen?.reportedDirectory, under: filesFolder) : nil
            return TerminalLayout.Tab(name: tab.name, paused: tab.isPaused,
                                      logs: tab.sessionLogs, directory: directory)
        }
        let selected = tabs.firstIndex { $0.id == selectedTabID } ?? 0
        TerminalLayout(tabs: saved, selected: selected).save(challengeFolder, to: preferences)
        let writers = tabs.compactMap { $0.recording }
        closeAllTabs()
        // An immediate reopen must see the final buffered output and new log numbers.
        Self.pendingWrites[challengeFolder] = Task { [challengeFolder] in
            for writer in writers { await writer.value }
            Self.pendingWrites[challengeFolder] = nil
        }
    }

    /// Ends every shell, for example when the window closes.
    func closeAllTabs() {
        for tab in tabs {
            tab.closedByApp = true
            tab.terminal.terminate()
        }
        for tab in tabs { tab.undoManager?.removeAllActions(withTarget: tab) }
        tabs.removeAll()
        selectedTabID = nil
    }

    /// `logs/t<N>-<tab name>.jsonl`, named once when the tab opens: renaming
    /// the tab later does not rename the file.
    private func logFile(for tab: TerminalTab) -> URL {
        let name = (try? Slug(tab.name).value) ?? "terminal"
        return challengeFolder.appending(
            path: ChallengeSubfolder.logs.rawValue, directoryHint: .isDirectory
        )
        .appending(path: "t\(tab.number)-\(name).jsonl")
    }

    private func sessionStart(for tab: TerminalTab, directory: URL) -> SessionStart {
        SessionStart(
            term: "t\(tab.number)", tabName: tab.name, shell: shell,
            cwd: (directory.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath,
            host: Self.hostName, appVersion: Self.appVersion,
            integration: shellIntegration != nil && URL(filePath: shell).lastPathComponent == "zsh")
    }

    /// The Mac's network name, such as `MacBook-Pro-67`, the same one zsh
    /// shows in `$HOST`, without the `.local` suffix.
    private static let hostName: String = {
        var buffer = [CChar](repeating: 0, count: Int(MAXHOSTNAMELEN))
        guard gethostname(&buffer, buffer.count) == 0 else { return "unknown" }
        let name = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self)
        return name.hasSuffix(".local") ? String(name.dropLast(".local".count)) : name
    }()

    private static let appVersion =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        ?? "unknown"

    private func remove(_ tab: TerminalTab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tab.undoManager?.removeAllActions(withTarget: tab)
        tabs.remove(at: index)
        guard selectedTabID == tab.id else { return }
        selectedTabID = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id
    }
}
