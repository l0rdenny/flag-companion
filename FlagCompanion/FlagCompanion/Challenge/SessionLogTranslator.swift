import Foundation
import LogStore
import SessionKit

/// A log event and the time it happened.
struct TimedLogEvent: Equatable {
    let event: LogEvent
    let time: Date
}

/// Turns the parser's events into the session log's: cleans each command's
/// output and measures how long it ran, from the times the parser read its
/// `C` and `D` markers.
///
/// Output with no command around it arrives in pieces as small as one
/// keystroke's echo, and a color sequence can be split between two of them.
/// So it is gathered and cleaned as one `raw_chunk`, written when:
///
/// - another event arrives, so the log keeps the order things happened in;
/// - no new output arrived for `quietPeriod` (see `flushIfQuiet(at:)`), so
///   output does not wait in memory while the user reads it;
/// - it passes `maxPendingBytes`, so output that never stops (`yes` without
///   the shell integration) cannot grow without limit.
///
/// ```swift
/// var translator = SessionLogTranslator()
/// for timed in translator.logEvents(for: stamped) {
///     try await writer.append(timed.event, at: timed.time)
/// }
/// ```
struct SessionLogTranslator {
    var quietPeriod: TimeInterval = 1
    var maxPendingBytes = 16 * 1024

    /// When each running command started; a command leaves it when it ends.
    private var startTimes: [String: Date] = [:]
    /// Output with no command around it, not yet written.
    private var pendingRaw: [UInt8] = []
    /// When the first pending piece arrived: the `raw_chunk`'s time.
    private var pendingSince: Date?
    /// When the last pending piece arrived, to tell when output went quiet.
    private var lastRawTime: Date?

    /// The log events for `stamped`, in order: pending output first, when
    /// it has to be written now, then the event itself.
    mutating func logEvents(for stamped: StampedEvent) -> [TimedLogEvent] {
        switch stamped.event {
        case .commandStart(let id, let command, let directory):
            startTimes[id] = stamped.time
            let event = LogEvent.commandStart(id: id, cmd: command, cwd: directory.map(Self.abbreviatingHome))
            return flush() + [TimedLogEvent(event: event, time: stamped.time)]

        case .commandEnd(let id, let exitCode, let output):
            let start = startTimes.removeValue(forKey: id) ?? stamped.time
            // Never negative, even if the Mac's clock was set back mid-command.
            let durationMs = max(0, Int((stamped.time.timeIntervalSince(start) * 1000).rounded()))
            let event = LogEvent.commandEnd(
                id: id, exit: exitCode, output: OutputCleaner.clean(output), truncated: output.isTruncated,
                bytes: output.totalBytes, durationMs: durationMs)
            return flush() + [TimedLogEvent(event: event, time: stamped.time)]

        case .rawChunk(let bytes):
            if pendingSince == nil { pendingSince = stamped.time }
            lastRawTime = stamped.time
            pendingRaw += bytes
            return pendingRaw.count >= maxPendingBytes ? flushUpToLastLine() : []
        }
    }

    /// The pending output, when none arrived for `quietPeriod` before `now`.
    mutating func flushIfQuiet(at now: Date) -> [TimedLogEvent] {
        guard let lastRawTime, now.timeIntervalSince(lastRawTime) >= quietPeriod else { return [] }
        return flush()
    }

    /// All the pending output, as one cleaned `raw_chunk`, or nothing when
    /// cleaning leaves no text: every session starts with zsh's `PROMPT_SP`,
    /// which is only spaces and `\r` once its `%` is overwritten.
    mutating func flush() -> [TimedLogEvent] {
        defer {
            pendingRaw = []
            pendingSince = nil
            lastRawTime = nil
        }
        guard let pendingSince else { return [] }
        let text = OutputCleaner.clean(pendingRaw)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return [TimedLogEvent(event: .rawChunk(id: nil, output: text), time: pendingSince)]
    }

    /// Writes the pending output up to its last newline and keeps the rest,
    /// so a color sequence at the cut is cleaned whole with what follows.
    /// With no newline at all, everything is written.
    private mutating func flushUpToLastLine() -> [TimedLogEvent] {
        guard let newline = pendingRaw.lastIndex(of: UInt8(ascii: "\n")), newline < pendingRaw.count - 1 else {
            return flush()
        }
        let rest = Array(pendingRaw[(newline + 1)...])
        let last = lastRawTime
        pendingRaw.removeSubrange((newline + 1)...)
        let written = flush()
        pendingRaw = rest
        pendingSince = last
        lastRawTime = last
        return written
    }

    /// `/Users/me/CTFs/x` becomes `~/CTFs/x`, as in `session_start`.
    private static func abbreviatingHome(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}
