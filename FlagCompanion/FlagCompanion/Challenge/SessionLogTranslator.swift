import Foundation
import LogStore
import SessionKit

/// A log event and the time it happened.
nonisolated struct TimedLogEvent: Equatable, Sendable {
    let event: LogEvent
    let time: Date
}

/// Turns the parser's events into the session log's: cleans each command's
/// output and measures how long it ran, from the times the parser read its
/// `C` and `D` markers.
///
/// A running command owns every raw block between its markers. Its last
/// partial block goes in command_end. Previously emitted bytes count toward
/// the total but never appear twice. Idle output has no command ID.
/// ```swift
/// var translator = SessionLogTranslator()
/// for timed in translator.logEvents(for: stamped) {
///     try await writer.append(timed.event, at: timed.time)
/// }
/// ```
nonisolated struct SessionLogTranslator {
    var interrupted = false
    private var pausedDuringCommand = false

    mutating func markPause() {
        pausedDuringCommand = current != nil
    }
    var quietPeriod: TimeInterval = 1
    var maxPendingBytes = 16 * 1024

    /// When each running command started; a command leaves it when it ends.
    private var current: (id: String, command: String, start: Date)?
    private var commandBytes = 0
    private var pendingRaw: [UInt8] = []
    /// When the first pending piece arrived: the `raw_chunk`'s time.
    private var pendingSince: Date?
    /// When the last pending piece arrived, to tell when output went quiet.
    private var lastRawTime: Date?
    var recordOutput = true

    /// The log events for `stamped`, in order: pending output first, when
    /// it has to be written now, then the event itself.
    mutating func logEvents(for stamped: StampedEvent) -> [TimedLogEvent] {
        switch stamped.event {
        case .commandStart(let id, let command, let directory):
            let previous = flush()
            pausedDuringCommand = false
            current = (id, command, stamped.time)
            commandBytes = 0
            let event = LogEvent.commandStart(id: id, cmd: command, cwd: directory.map(Self.abbreviatingHome))
            return previous + [TimedLogEvent(event: event, time: stamped.time)]

        case .commandEnd(let id, let exitCode, let output):
            let start = current?.start ?? stamped.time
            let text = recordOutput ? (commandBytes > 0 ? OutputCleaner.clean(pendingRaw) : OutputCleaner.clean(output)) : ""
            let durationMs = max(0, Int((stamped.time.timeIntervalSince(start) * 1000).rounded()))
            let event = LogEvent.commandEnd(
                id: id, exit: exitCode, output: text, truncated: interrupted || pausedDuringCommand || output.isTruncated,
                bytes: commandBytes + output.totalBytes, durationMs: durationMs)
            current = nil
            resetPending()
            return [TimedLogEvent(event: event, time: stamped.time)]

        case .alternateScreen(let active):
            guard active, let current else { return flush() }
            let gap = LogEvent.untracked(id: current.id, cmd: current.command, reason: .alternateScreen)
            return flush() + [TimedLogEvent(event: gap, time: stamped.time)]

        case .rawChunk(let bytes):
            guard recordOutput else { return [] }
            return accumulate(bytes, at: stamped.time)
        }
    }

    private mutating func accumulate(_ bytes: [UInt8], at time: Date) -> [TimedLogEvent] {
        if current != nil { commandBytes += bytes.count }
        if pendingSince == nil { pendingSince = time }
        lastRawTime = time
        pendingRaw += bytes
        var events: [TimedLogEvent] = []
        while pendingRaw.count >= maxPendingBytes {
            let cut = OutputCleaner.prefixLength(pendingRaw, limit: maxPendingBytes)
            guard cut > 0 else { break }
            events += drain(cut)
        }
        return events
    }

    mutating func flushIfQuiet(at now: Date) -> [TimedLogEvent] {
        guard let pendingSince, let lastRawTime else { return [] }
        let due = current == nil
            ? now.timeIntervalSince(lastRawTime) >= quietPeriod
            : now.timeIntervalSince(pendingSince) >= 30
        guard due else { return [] }
        let cut = OutputCleaner.prefixLength(pendingRaw, limit: pendingRaw.count)
        let events = drain(cut)
        if !pendingRaw.isEmpty { self.pendingSince = now }
        return events
    }

    mutating func flush() -> [TimedLogEvent] { drain(pendingRaw.count, final: true) }

    private mutating func resetPending() {
        pendingRaw = []
        pendingSince = nil
        lastRawTime = nil
    }

    private mutating func drain(_ count: Int, final: Bool = false) -> [TimedLogEvent] {
        guard count > 0, let time = pendingSince else { return [] }
        let text = OutputCleaner.clean(Array(pendingRaw.prefix(count)), trimEnd: final || current == nil)
        pendingRaw.removeFirst(count)
        pendingSince = pendingRaw.isEmpty ? nil : lastRawTime
        guard !text.isEmpty else { return [] }
        if current == nil && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
        return [TimedLogEvent(event: .rawChunk(id: current?.id, output: text), time: time)]
    }

    /// `/Users/me/CTFs/x` becomes `~/CTFs/x`, as in `session_start`.
    private static func abbreviatingHome(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}
