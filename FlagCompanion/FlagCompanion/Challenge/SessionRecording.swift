import Foundation
import LogStore
import SessionKit
import os

/// Reads one terminal's output through `SessionParser` and writes its session
/// log: `session_start` first, then each command's start and end and the
/// output printed outside commands, and `session_end` last. The commands also go to the system log, where Xcode's
/// console and Console.app show them:
///
/// ```
/// t1 c1 started: ls in /Users/me/CTFs/pico/enc/files
/// t1 c1 ended: exit 0, 134 bytes
/// ```
enum SessionRecording {
    private static let logger = Logger(subsystem: "FlagCompanion", category: "Session")

    /// The returned task ends by itself when the shell exits and `output`
    /// finishes. Parsing happens off the main thread, in `SessionParser`;
    /// this task only receives the events, which are few and small.
    /// `endReason` is asked once, after the last event.
    static func start(
        tabNumber: Int, output: AsyncStream<[UInt8]>, logFile: URL, sessionStart: SessionStart,
        endReason: @escaping () -> SessionEndReason
    ) -> Task<Void, Never> {
        let inputs = merged(SessionParser.events(from: output), tickingEvery: .milliseconds(250))
        return Task {
            let writer = openLog(at: logFile, tab: tabNumber)
            await append(.sessionStart(sessionStart), to: writer, tab: tabNumber)
            var translator = SessionLogTranslator()
            for await input in inputs {
                let timed: [TimedLogEvent]
                switch input {
                case .event(let stamped):
                    log(stamped.event, tab: tabNumber)
                    timed = translator.logEvents(for: stamped)
                case .tick:
                    timed = translator.flushIfQuiet(at: Date())
                }
                for item in timed { await append(item.event, at: item.time, to: writer, tab: tabNumber) }
            }
            // The loop ends only after the parser's last event, so nothing the
            // shell printed can land after session_end.
            for item in translator.flush() { await append(item.event, at: item.time, to: writer, tab: tabNumber) }
            await append(.sessionEnd(reason: endReason()), to: writer, tab: tabNumber)
            await writer?.close()
        }
    }

    private enum Input {
        case event(StampedEvent)
        /// Time passed, so pending output may have gone quiet.
        case tick
    }

    /// The parser's events and a regular tick, in one stream, so a single
    /// loop handles both and writes in one order. A separate task flushing
    /// on a timer would race the loop for the writer.
    private static func merged(
        _ events: AsyncStream<StampedEvent>, tickingEvery interval: Duration
    ) -> AsyncStream<Input> {
        let (inputs, continuation) = AsyncStream.makeStream(of: Input.self)
        let forwarding = Task {
            for await event in events { continuation.yield(.event(event)) }
            continuation.finish()
        }
        let ticking = Task {
            while (try? await Task.sleep(for: interval)) != nil { continuation.yield(.tick) }
        }
        continuation.onTermination = { _ in
            forwarding.cancel()
            ticking.cancel()
        }
        return inputs
    }

    /// The terminal keeps working when its log cannot be opened, for example
    /// when `logs/` was deleted; the error goes to the system log.
    private static func openLog(at url: URL, tab: Int) -> LogWriter? {
        do {
            return try LogWriter(url: url)
        } catch {
            logger.error("t\(tab) cannot open its log at \(url.path, privacy: .private): \(error)")
            return nil
        }
    }

    private static func append(_ event: LogEvent, at time: Date? = nil, to writer: LogWriter?, tab: Int) async {
        guard let writer else { return }
        do {
            try await writer.append(event, at: time)
        } catch {
            logger.error("t\(tab) cannot write \(event.type) to its log: \(error)")
        }
    }

    private static func log(_ event: SessionEvent, tab: Int) {
        switch event {
        case .commandStart(let id, let command, let directory):
            // Commands and output can hold secrets: `.private` hides them in
            // the system log unless a debugger is attached.
            logger.info(
                "t\(tab) \(id) started: \(command, privacy: .private) in \(directory ?? "?", privacy: .private)")
        case .commandEnd(let id, let exitCode, let output):
            let code = exitCode.map(String.init) ?? "unknown"
            let truncated = output.isTruncated ? ", truncated" : ""
            logger.info("t\(tab) \(id) ended: exit \(code), \(output.totalBytes) bytes\(truncated)")
            logger.debug("t\(tab) \(id) output: \(OutputCleaner.clean(output), privacy: .private)")
        case .rawChunk(let output):
            logger.debug("t\(tab) raw chunk: \(output.count) bytes")
        }
    }
}
