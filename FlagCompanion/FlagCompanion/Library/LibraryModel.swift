import AppKit
import ChallengeLibrary
import Observation
import os

enum LibraryCreation: Hashable {
    case ctf
    case challenge(URL)
}

struct FlagSheet: Identifiable {
    let id: URL
}

/// A CTF or a challenge waiting for the user to confirm moving it to the Trash.
enum LibraryTrashItem: Equatable {
    case ctf(LibraryCTF)
    case challenge(LibraryChallenge)

    var name: String {
        switch self {
        case .ctf(let ctf): ctf.metadata.name
        case .challenge(let challenge): challenge.metadata.name
        }
    }

    var explanation: String {
        switch self {
        case .ctf:
            "Every challenge in this CTF goes to the Trash with it, including notes, "
                + "screenshots and files. This also removes their terminal logs."
        case .challenge:
            "Its notes, screenshots and files go to the Trash with it. "
                + "This also removes its terminal logs."
        }
    }
}

/// The state of the library screen: the last scan of the root folder and the
/// actions that change the folders on disk. Views read it and call its methods.
@Observable
final class LibraryModel {
    private(set) var needsSetup: Bool
    private(set) var rootFolder: URL
    private(set) var scan = LibraryScan()
    var failureMessage: String?
    var flagSheet: FlagSheet?
    var creation: LibraryCreation? {
        didSet {
            guard creation != oldValue else { return }
            if creation == nil || creation == .ctf || oldValue == .ctf {
                draft = ChallengeDraft(category: "Forensics")
            }
            if case .challenge(let folder) = creation { draft.ctfFolder = folder }
        }
    }
    var draft = ChallengeDraft(category: "Forensics")
    // Selection is independent of the screen being displayed.
    var selectedChallengeFolder: URL?
    private(set) var activeChallengeFolder: URL?
    var searchText = ""
    var collapsedFolders: Set<URL> = []
    @ObservationIgnored var scrollOffset: CGFloat = 0

    func openChallenge(_ item: LibraryChallenge) {
        guard activeChallengeFolder == nil, let challenge = challenge(at: item.folder) else {
            return
        }
        markStarted(challenge)
        selectedChallengeFolder = challenge.folder
        activeChallengeFolder = challenge.folder
    }

    func returnToLibrary() {
        activeChallengeFolder = nil
    }

    var itemToTrash: LibraryTrashItem?

    var createdCTF: URL?
    private var openedAt: [String: Date]
    private static let datesKey = "library.lastOpened"
    private var recentPaths: [String]
    private let preferences: UserDefaults
    private static let recentsKey = "library.recentChallenges"

    private let logger = Logger(subsystem: "FlagCompanion", category: "Library")

    init(rootFolder: URL? = nil, preferences: UserDefaults = .standard) {
        needsSetup = RootFolderPreference.needsSetup(in: preferences)
        self.preferences = preferences
        openedAt = preferences.dictionary(forKey: Self.datesKey) as? [String: Date] ?? [:]
        recentPaths = preferences.stringArray(forKey: Self.recentsKey) ?? []
        self.rootFolder = rootFolder ?? RootFolderPreference.load(from: preferences)
    }

    var recentChallenges: [LibraryChallenge] {
        let challenges = scan.ctfs.flatMap(\.challenges)
        return Array(
            recentPaths.lazy.compactMap { path in
                challenges.first { $0.folder.path == path }
            }.prefix(3))
    }

    func filteredCTFs(_ query: String) -> [LibraryCTF] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return scan.ctfs }
        return scan.ctfs.compactMap { ctf in
            if ctf.metadata.name.localizedCaseInsensitiveContains(term) { return ctf }
            var filtered = ctf
            filtered.challenges = ctf.challenges.filter {
                $0.metadata.name.localizedCaseInsensitiveContains(term)
                    || $0.metadata.category.localizedCaseInsensitiveContains(term)
            }
            return filtered.challenges.isEmpty ? nil : filtered
        }
    }

    var canCreateChallenge: Bool { !scan.ctfs.isEmpty }

    var selectedChallenge: LibraryChallenge? { challenge(at: selectedChallengeFolder) }

    func challenge(at folder: URL?) -> LibraryChallenge? {
        scan.ctfs.lazy.flatMap(\.challenges).first { $0.folder == folder }
    }

    /// Opens the flag sheet for the selected challenge (⇧⌘F).
    func beginRecordingFlag() {
        guard let folder = selectedChallenge?.folder else { return }
        flagSheet = FlagSheet(id: folder)
    }

    var isShowingFailure: Bool {
        get { failureMessage != nil }
        set { if !newValue { failureMessage = nil } }
    }

    /// Rereads the root folder, creating it first when it does not exist.
    func reload() {
        do {
            try LibraryFolders.prepareRoot(rootFolder)
            scan = try LibraryScanner.scan(root: rootFolder)
            if case .challenge(let folder) = creation,
                !scan.ctfs.contains(where: { $0.folder == folder })
            {
                creation = nil
            }
        } catch {
            report(error)
        }
    }

    /// Returns a message for the inline form when the CTF could not be created.
    func createCTF(named name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return attempt {
            createdCTF = try LibraryFolders.createCTF(named: trimmed, in: rootFolder).folder
        }
    }

    /// Returns a message for the inline form when the challenge could not be created.
    func createChallenge(from draft: ChallengeDraft) -> String? {
        guard let challenge = draft.challenge(createdAt: .now),
            let ctf = scan.ctfs.first(where: { $0.folder == draft.ctfFolder })
        else { return "Fill in the name, the category and the CTF." }
        return attempt {
            selectedChallengeFolder = try LibraryFolders.createChallenge(challenge, in: ctf).folder
        }
    }

    func setStatus(_ status: ChallengeStatus, of challenge: LibraryChallenge) {
        var changed = challenge
        changed.metadata = challenge.metadata.withStatus(status, at: .now)
        if let message = attempt({ try LibraryFolders.save(changed) }) {
            failureMessage = message
        }
    }

    func lastOpened(_ item: LibraryChallenge) -> Date? {
        guard let date = openedAt[item.folder.path], date >= item.metadata.createdAt else {
            return nil
        }
        return date
    }

    /// Moves a challenge from To Do to In Progress when it is opened; other statuses stay.
    func markStarted(_ challenge: LibraryChallenge, at date: Date = .now) {
        let path = challenge.folder.path
        openedAt[path] = date
        preferences.set(openedAt, forKey: Self.datesKey)
        recentPaths = [path] + recentPaths.filter { $0 != path }.prefix(29)
        preferences.set(recentPaths, forKey: Self.recentsKey)
        guard challenge.metadata.status == .todo else { return }
        setStatus(.inProgress, of: challenge)
    }

    /// Marks the challenge as solved with `flag`, returning a message for the sheet on failure.
    func recordFlag(_ flag: String, forChallengeAt folder: URL) -> String? {
        let trimmed = flag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var changed = challenge(at: folder) else {
            return "Type the flag before saving."
        }
        changed.metadata = changed.metadata.solved(withFlag: trimmed, at: .now)
        return attempt { try LibraryFolders.save(changed) }
    }

    /// Asks to move the selected challenge to the Trash (⌘⌫).
    func beginTrashingSelectedChallenge() {
        guard let challenge = selectedChallenge else { return }
        itemToTrash = .challenge(challenge)
    }

    /// Moves the CTF or challenge to the Trash. Windows of challenges that are
    /// gone close themselves after the rescan.
    func moveToTrash(_ item: LibraryTrashItem) {
        let message = attempt {
            switch item {
            case .ctf(let ctf): try LibraryFolders.moveToTrash(ctf)
            case .challenge(let challenge): try LibraryFolders.moveToTrash(challenge)
            }
        }
        if let message {
            failureMessage = message
        } else {
            let paths: Set<String>
            switch item {
            case .challenge(let challenge): paths = [challenge.folder.path]
            case .ctf(let ctf):
                paths = Set(ctf.challenges.map { $0.folder.path })
                if creation == .challenge(ctf.folder) { creation = nil }
            }
            recentPaths.removeAll { paths.contains($0) }
            for path in paths { openedAt.removeValue(forKey: path) }
            preferences.set(openedAt, forKey: Self.datesKey)
            preferences.set(recentPaths, forKey: Self.recentsKey)
        }
        if challenge(at: selectedChallengeFolder) == nil { selectedChallengeFolder = nil }
    }

    private func attempt(_ action: () throws -> Void) -> String? {
        defer { reload() }
        do {
            try action()
            return nil
        } catch {
            logger.error("Library action failed: \(error, privacy: .private)")
            return libraryFailureMessage(for: error)
        }
    }

    private func report(_ error: Error) {
        logger.error("Library reload failed: \(error, privacy: .private)")
        failureMessage = libraryFailureMessage(for: error)
    }
}

// MARK: - Finder and Terminal

extension LibraryModel {
    func showInFinder(_ item: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([item])
    }

    func openRootFolderInFinder() {
        NSWorkspace.shared.open(rootFolder)
    }

    /// Opens Terminal in the challenge's `files/` folder, where the spec says a new
    /// terminal starts. A stand-in until the embedded terminal (E4) exists.
    func openTerminal(for challenge: LibraryChallenge) {
        let files = challenge.folder.appending(path: ChallengeSubfolder.files.rawValue)
        guard
            let terminal = NSWorkspace.shared.urlForApplication(
                withBundleIdentifier: "com.apple.Terminal")
        else { return showInFinder(files) }
        NSWorkspace.shared.open(
            [files], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }

    func finishSetup(at folder: URL, recording: RecordingPreferences, themes: ThemeSelection) throws {
        try LibraryFolders.prepareRoot(folder)
        scan = try LibraryScanner.scan(root: folder)
        recording.save(to: preferences)
        themes.save(to: preferences)
        RootFolderPreference.completeSetup(folder, in: preferences)
        rootFolder = folder
        needsSetup = false
    }

    func chooseRootFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = rootFolder
        panel.prompt = "Use as Root Folder"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        RootFolderPreference.save(folder, to: preferences)
        selectedChallengeFolder = nil
        creation = nil
        rootFolder = folder
        reload()
    }
}
