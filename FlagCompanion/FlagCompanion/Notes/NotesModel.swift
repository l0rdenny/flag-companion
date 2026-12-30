import ChallengeLibrary
import Foundation
import LogStore
import Observation
import os

/// The notes column of a challenge window: which note tab is open, its text,
/// and saving it to `notes/<tab>.md` one second after the user stops typing.
///
/// ```swift
/// let notes = NotesModel(challengeFolder: folder, library: library)
/// notes.load()
/// notes.text += "\n- key is 0x42"
/// ```
@Observable
final class NotesModel {
    let challengeFolder: URL
    private(set) var selectedTab = ChallengeNotes.fixedNoteTabs[0]
    var isPreviewing = false
    var failureMessage: String?

    var text = "" {
        didSet { scheduleSave() }
    }

    @ObservationIgnored private let budget: StorageBudget?
    @ObservationIgnored private let library: LibraryModel
    @ObservationIgnored private let saveDelay: Duration
    @ObservationIgnored private var savedText = ""
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    private let logger = Logger(subsystem: "FlagCompanion", category: "Notes")

    init(
        challengeFolder: URL, library: LibraryModel, budget: StorageBudget? = nil,
        saveDelay: Duration = .seconds(1)
    ) {
        self.challengeFolder = challengeFolder
        self.library = library
        self.budget = budget
        self.saveDelay = saveDelay
    }

    var screenshots: ScreenshotStore { ScreenshotStore(folder: challengeFolder, budget: budget) }
    var showingScreenshots: Bool { selectedTab == ChallengeNotes.screenshotsTab }

    private var tabOrder: [String] = []

    func reorderTabs(_ visible: [String]) {
        guard visible.count == openTabs.count, Set(visible) == Set(openTabs) else { return }
        var order = visible.makeIterator()
        tabOrder = tabs.map { closedTabs.contains($0) ? $0 : order.next() ?? $0 }
    }

    var tabs: [String] {
        let custom = challenge.map { ChallengeNotes.customTabs(of: $0.metadata) } ?? []
        let available = ChallengeNotes.fixedNoteTabs + [ChallengeNotes.screenshotsTab] + custom
        return tabOrder.filter(available.contains) + available.filter { !tabOrder.contains($0) }
    }

    // Closing a tab only hides it for this workspace. Trashing is a separate action.
    private var closedTabs: Set<String> = []
    var openTabs: [String] { tabs.filter { !closedTabs.contains($0) } }
    var reopenableTabs: [String] { tabs.filter { closedTabs.contains($0) } }

    func closeTab(_ tab: String) {
        let visible = openTabs
        guard let index = visible.firstIndex(of: tab) else { return }
        if tab == selectedTab {
            if visible.count > 1 {
                select(visible[index + 1 < visible.count ? index + 1 : index - 1])
            } else {
                saveNow()
            }
            guard !hasUnsavedChanges else { return }
        }
        closedTabs.insert(tab)
    }

    var hasUnsavedChanges: Bool { !showingScreenshots && text != savedText }

    func isCustomTab(_ tab: String) -> Bool {
        tab != ChallengeNotes.screenshotsTab && !ChallengeNotes.fixedNoteTabs.contains(tab)
    }

    func select(_ tab: String) {
        guard tabs.contains(tab), tab != selectedTab || closedTabs.contains(tab) else { return }
        saveNow()
        guard !hasUnsavedChanges else { return }
        closedTabs.remove(tab)
        selectedTab = tab
        load()
    }

    /// Reads the open tab's file, replacing the text in the editor.
    func load() {
        if showingScreenshots {
            savedText = ""
            text = ""
            return
        }
        guard let challenge else { return }
        do {
            let fileText = try ChallengeNotes.read(tab: selectedTab, of: challenge)
            savedText = fileText
            text = fileText
        } catch {
            report(error)
        }
    }

    /// Picks up edits made in another app, such as Obsidian. Text typed here and
    /// not saved yet wins, so returning to the app never discards typing.
    func reloadFromDisk() {
        guard !hasUnsavedChanges else { return }
        closedTabs.formIntersection(tabs)
        guard !openTabs.isEmpty else { return }
        if !openTabs.contains(selectedTab), let first = openTabs.first { selectedTab = first }
        load()
    }

    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        guard hasUnsavedChanges, let challenge else { return }
        do {
            try writeNote(text, tab: selectedTab, challenge: challenge)
            savedText = text
        } catch {
            report(error)
        }
    }

    /// A file promise can finish after the user has switched to another tab.
    func insertScreenshotLinks(_ links: String, at target: NoteDropTarget) {
        guard let challenge, tabs.contains(target.tab), target.tab != ChallengeNotes.screenshotsTab
        else { return }
        do {
            let current =
                selectedTab == target.tab
                ? text : try ChallengeNotes.read(tab: target.tab, of: challenge)
            let updated = (current as NSString).replacingCharacters(
                in: NSRange(location: target.insertionIndex(in: current), length: 0), with: links)
            if selectedTab == target.tab {
                text = updated
                saveNow()
            } else {
                try writeNote(updated, tab: target.tab, challenge: challenge)
            }
        } catch {
            report(error)
        }
    }

    private func writeNote(_ updated: String, tab: String, challenge: LibraryChallenge) throws {
        let save = { try ChallengeNotes.write(updated, tab: tab, of: challenge) }
        if let budget {
            try budget.replaceNote(
                at: ChallengeNotes.noteFile(tab: tab, of: challenge),
                bytes: updated.utf8.count, save: save)
        } else {
            try save()
        }
    }

    private(set) var findingsFlash = false
    @ObservationIgnored private var flashTask: Task<Void, Never>?

    func appendFinding(_ command: RecordedCommand) -> Bool {
        guard let challenge else { return false }
        do {
            let tab = "findings"
            let before =
                selectedTab == tab && hasUnsavedChanges
                ? text : try ChallengeNotes.read(tab: tab, of: challenge)
            let updated = before + (before.isEmpty ? "" : "\n\n") + command.markdown
            try writeNote(updated, tab: tab, challenge: challenge)
            if selectedTab == tab {
                pendingSave?.cancel()
                savedText = updated
                text = updated
            }
            flashTask?.cancel()
            findingsFlash = true
            flashTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(650))
                if !Task.isCancelled { self?.findingsFlash = false }
            }
            return true
        } catch LogWriterError.budgetExceeded {
            failureMessage = "Expand storage to send this command to Findings."
        } catch {
            report(error)
        }
        return false
    }

    private func scheduleSave() {
        guard hasUnsavedChanges else { return }
        pendingSave?.cancel()
        pendingSave = Task { [weak self, saveDelay] in
            try? await Task.sleep(for: saveDelay)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    private var challenge: LibraryChallenge? { library.challenge(at: challengeFolder) }

    fileprivate func report(_ error: Error) {
        logger.error("Notes action failed: \(error, privacy: .private)")
        failureMessage = notesFailureMessage(for: error)
    }
}

// MARK: - Custom tabs

extension NotesModel {
    func addTab(named name: String) {
        changeTabs { challenge in
            let tab = try ChallengeNotes.addCustomTab(named: name, to: &challenge)
            return tab
        }
    }

    func renameTab(_ tab: String, to name: String) {
        changeTabs { challenge in
            let renamed = try ChallengeNotes.renameCustomTab(tab, to: name, in: &challenge)
            tabOrder = tabOrder.map { $0 == tab ? renamed : $0 }
            return renamed
        }
    }

    func removeTab(_ tab: String) {
        changeTabs { challenge in
            try ChallengeNotes.removeCustomTab(tab, from: &challenge)
            tabOrder.removeAll { $0 == tab }
            return ChallengeNotes.fixedNoteTabs[0]
        }
    }

    /// Saves pending text, applies the change, rereads the library so `tabs`
    /// updates, and opens the tab the change returns.
    private func changeTabs(_ change: (inout LibraryChallenge) throws -> String) {
        saveNow()
        guard !hasUnsavedChanges, var changed = challenge else { return }
        do {
            let tabToOpen = try change(&changed)
            library.reload()
            budget?.refresh()
            closedTabs.formIntersection(tabs)
            closedTabs.remove(tabToOpen)
            selectedTab = tabToOpen
            load()
        } catch {
            report(error)
        }
    }
}

/// Turns an error from a notes action into a sentence for an alert.
nonisolated func notesFailureMessage(for error: Error) -> String {
    switch error {
    case LogWriterError.budgetExceeded:
        return "Your changes are still in the editor. Expand storage before closing this window."
    case NotesError.tabAlreadyExists(let tab, _):
        return "A tab named “\(tab)” already exists."
    case NotesError.notACustomTab:
        return "Context and Findings cannot be renamed or removed."
    default:
        return libraryFailureMessage(for: error)
    }
}
