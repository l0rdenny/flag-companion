import Darwin
import Dispatch
import Foundation

/// Appends events to one terminal's session log, one JSONL line at a time.
///
/// Each line goes to the kernel in a single `write` the moment it is
/// appended, with no buffer inside the app, so a crash or a `kill -9` loses
/// nothing that `append` already returned from: the kernel keeps the bytes
/// and writes them to disk on its own.
///
/// Those bytes still sit in the kernel's memory for a while, so a power
/// loss could take them. `fsync` makes the kernel write them to the disk
/// now, but it is slow, so the writer calls it at most once per second for
/// all the lines appended in that second, and once more when it closes.
///
/// The actor runs on its own serial queue instead of Swift's shared thread
/// pool, because writing to disk blocks the thread it runs on.
///
/// ```swift
/// let writer = try LogWriter(url: logs.appending(path: "t1-local.jsonl"))
/// try await writer.append(.commandStart(id: "c1", cmd: "ls", cwd: "/tmp"))
/// await writer.close()
/// ```
public actor LogWriter {
    private let queue = DispatchSerialQueue(label: "LogStore.LogWriter")
    private var descriptor: Int32
    private var gapOpen = false
    private var lostOutput = false
    private var lastSeq = 0
    private let budget: StorageBudget?
    /// Lines were written since the last `fsync`, and one is scheduled.
    private var syncPending = false
    private let now: @Sendable () -> Date
    private let timeZone: TimeZone
    private let syncInterval: Duration
    private let sync: @Sendable (Int32) -> Int32

    public nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    /// Creates the file at `url` with mode `0600` (only the user can read
    /// it) and opens it for appending. It throws `.open(errno: EEXIST)` when
    /// the file exists: a session never writes into an older one's file,
    /// which may end in a line a crash cut short (see `LogFiles`). `now` and
    /// `timeZone` give the time written in `ts`; tests replace them.
    public init(
        url: URL, budget: StorageBudget? = nil, now: @escaping @Sendable () -> Date = { Date() }, timeZone: TimeZone = .current
    ) throws(LogWriterError) {
        try self.init(url: url, budget: budget, now: now, timeZone: timeZone, syncInterval: .seconds(1), sync: Darwin.fsync)
    }

    /// Tests shorten `syncInterval` and count the calls to `sync`.
    init(
        url: URL, budget: StorageBudget? = nil, now: @escaping @Sendable () -> Date, timeZone: TimeZone, syncInterval: Duration,
        sync: @escaping @Sendable (Int32) -> Int32
    ) throws(LogWriterError) {
        let descriptor = open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw .open(errno: errno) }
        self.budget = budget
        self.descriptor = descriptor
        self.now = now
        self.timeZone = timeZone
        self.syncInterval = syncInterval
        self.sync = sync
    }

    /// Writes `event` as the next line, numbered one past the last, and
    /// returns that line. `time` is when the event happened, when the caller
    /// knows it better than the clock does now.
    @discardableResult
    public func append(_ event: LogEvent, at time: Date? = nil) throws(LogWriterError) -> LogLine {
        guard descriptor >= 0 else { throw .closed }
        let line = LogLine(seq: lastSeq + 1, time: time ?? now(), event: event)
        let bytes = Array((line.encoded(in: timeZone) + "\n").utf8)
        if let budget {
            try budget.write(bytes.count, output: event.containsOutput) { () throws(LogWriterError) in
                try writeAll(bytes)
            }
        } else {
            try writeAll(bytes)
        }
        lastSeq = line.seq
        scheduleSync()
        return line
    }

    /// Keep a visible gap in the log when a block would consume reserved space.
    /// A later expansion can resume the same command, but cannot undo the gap.
    /// Returns what made it to disk, or nil for a coalesced omission.
    @discardableResult
    public func record(_ event: LogEvent, at time: Date? = nil) throws(LogWriterError) -> LogEvent? {
        if case .commandStart = event { lostOutput = false }
        if case .commandEnd(let id, let code, let text, let truncated, let count, let ms) = event {
            let end = LogEvent.commandEnd(id: id, exit: code, output: text,
                truncated: truncated || lostOutput, bytes: count, durationMs: ms)
            let written: LogLine
            do {
                written = try append(end, at: time)
            } catch LogWriterError.budgetExceeded where !text.isEmpty {
                written = try append(.commandEnd(id: id, exit: code, output: "", truncated: true,
                    bytes: count, durationMs: ms), at: time)
            }
            gapOpen = false
            return written.event
        }
        return try recordBlock(event, at: time)
    }

    private func recordBlock(_ event: LogEvent, at time: Date?) throws(LogWriterError) -> LogEvent? {
        do {
            try append(event, at: time)
            gapOpen = false
            return event
        } catch LogWriterError.budgetExceeded {
            guard case .rawChunk(let id, _) = event else { throw .budgetExceeded }
            if id != nil { lostOutput = true }
            guard !gapOpen else { return nil }
            let gap = try append(.outputOmitted(id: id), at: time)
            gapOpen = true
            return gap.event
        }
    }

    /// Writes to disk what is still pending, then closes the file. Later
    /// calls to `append` throw `.closed`.
    public func close() {
        guard descriptor >= 0 else { return }
        syncNow()
        Darwin.close(descriptor)
        descriptor = -1
    }

    /// Schedules one `fsync` for `syncInterval` from now, unless one is
    /// already scheduled: that one will cover this line too.
    private func scheduleSync() {
        guard !syncPending else { return }
        syncPending = true
        // A Task made inside the actor runs on the actor too, so it calls
        // syncNow() directly, without hopping back with `await`.
        Task { [syncInterval] in
            try? await Task.sleep(for: syncInterval)
            self.syncNow()
        }
    }

    /// The scheduled `fsync`, which does nothing when `close` already ran it.
    /// A failed `fsync` is not retried: the lines are still in the file, and
    /// the next one tries again.
    private func syncNow() {
        guard syncPending, descriptor >= 0 else { return }
        syncPending = false
        while sync(descriptor) < 0, errno == EINTR {}
    }

    /// `write` may take fewer bytes than asked, or be interrupted by a signal
    /// (`EINTR`) before taking any, so it is called until every byte is in.
    private func writeAll(_ bytes: [UInt8]) throws(LogWriterError) {
        var offset = 0
        while offset < bytes.count {
            let written = bytes[offset...].withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
            if written < 0 {
                if errno == EINTR { continue }
                throw .write(errno: errno)
            }
            offset += written
        }
    }

    isolated deinit {
        close()
    }
}

public enum LogWriterError: Error, Equatable {
    case open(errno: Int32)
    case write(errno: Int32)
    case budgetExceeded
    case closed
}
