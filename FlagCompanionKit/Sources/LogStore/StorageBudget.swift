import Foundation
import Synchronization

/// Shared by the log writers of one challenge. Charge encoded bytes, including
/// JSON escaping, sequence numbers and line endings, across all tabs.
///
///     let budget = StorageBudget(folder: challengeFolder)
///     let writer = try LogWriter(url: logFile, budget: budget)
public final class StorageBudget: Sendable {
    public static let defaultLimit = 250 * 1024 * 1024

    public struct Usage: Sendable, Equatable {
        public fileprivate(set) var used = 0
        public fileprivate(set) var limit: Int
        public fileprivate(set) var incomplete = false
        public fileprivate(set) var omitted = false
        public var outputLimit: Int { limit - limit / 20 }
    }

    private let folder: URL
    private let state: Mutex<Usage>

    public init(folder: URL, limit: Int = StorageBudget.defaultLimit) {
        self.folder = folder
        state = Mutex(Usage(limit: max(0, limit), incomplete: true))
        refresh()
    }

    public var usage: Usage { state.withLock { $0 } }

    public func expand(to limit: Int) {
        state.withLock { $0.limit = max($0.limit, limit) }
    }

    /// Serialize reconciliation with appends so a scan cannot double-count
    /// writes in progress or overwrite a newer total. Run off the UI thread.
    public func refresh() {
        state.withLock { usage in
            do {
                usage.used = try measuredBytes()
                usage.incomplete = false
            } catch {
                usage.incomplete = true
            }
        }
    }

    /// Reserve the last 5% for notes and session metadata. A rejected import
    /// doesn't mean that any terminal output was omitted.
    public func storeScreenshot(bytes: Int, save: () throws -> Void) throws {
        try state.withLock { usage in
            guard bytes >= 0, !usage.incomplete, bytes <= usage.outputLimit - usage.used else {
                throw LogWriterError.budgetExceeded
            }
            try save()
            usage.used += bytes
        }
    }

    /// Account for an atomic note replacement by its net size change.
    public func replaceNote(at url: URL, bytes: Int, save: () throws -> Void) throws {
        try state.withLock { usage in
            let previous = try FileManager.default.fileExists(atPath: url.path)
                ? url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 : 0
            let delta = bytes - previous
            guard delta <= 0 || (!usage.incomplete && delta <= usage.limit - usage.used) else {
                throw LogWriterError.budgetExceeded
            }
            try save()
            usage.used = max(0, usage.used + delta)
        }
    }

    func write(_ bytes: Int, output: Bool, perform: () throws(LogWriterError) -> Void) throws(LogWriterError) {
        try state.withLock { usage throws(LogWriterError) in
            let ceiling = output ? usage.outputLimit : usage.limit
            guard !usage.incomplete, bytes <= ceiling - usage.used else {
                usage.omitted = true
                throw .budgetExceeded
            }
            try perform()
            usage.used += bytes
        }
    }

    private func measuredBytes() throws -> Int {
        let manager = FileManager.default
        var total = 0
        for name in ["logs", "notes", "prints", "history"] {
            let root = folder.appending(path: name, directoryHint: .isDirectory)
            guard manager.fileExists(atPath: root.path) else { continue }
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]
            guard try root.resourceValues(forKeys: keys).isSymbolicLink != true else {
                throw CocoaError(.fileReadUnknown)
            }
            total += try directoryBytes(root, keys: keys)
        }
        return total
    }

    private func directoryBytes(_ root: URL, keys: Set<URLResourceKey>) throws -> Int {
        var failed = false
        let entries = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: Array(keys),
            errorHandler: { _, _ in failed = true; return false })
        guard let entries else { throw CocoaError(.fileReadUnknown) }
        var total = 0
        for case let file as URL in entries {
            let values = try file.resourceValues(forKeys: keys)
            if values.isRegularFile == true && values.isSymbolicLink != true {
                total += values.fileSize ?? 0
            }
        }
        if failed { throw CocoaError(.fileReadUnknown) }
        return total
    }
}
