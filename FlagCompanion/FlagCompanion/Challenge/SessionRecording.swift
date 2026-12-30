import Foundation
import LogStore
import SessionKit
import TerminalKit
import os

/// Reads one terminal's output through `SessionParser` and writes its session
/// log: `session_start` first, then each command's start and end and the
/// output printed outside commands, and session_end last. Only failures
/// go to the system log. Command text belongs in the local session log.
nonisolated enum SessionRecording {
    private static let logger = Logger(subsystem: "FlagCompanion", category: "Session")

    /// The returned task ends by itself when the shell exits and `output`
    /// finishes. Parsing happens off the main thread, in `SessionParser`;
    /// the recording task also cleans and batches output off the UI thread.
    /// `endReason` is asked once, after the last event.
    static func start(
        tabNumber: Int, output: TerminalOutput, logFile: URL, sessionStart: SessionStart,
        budget: StorageBudget, policy: RecordingPreferences = RecordingPreferences(),
        onFailure: @escaping @MainActor @Sendable () -> Void,
        onOverflow: @escaping @MainActor @Sendable () -> Void,
        onScreenChange: @escaping @MainActor @Sendable (Bool) -> Void,
        onCompleted: @escaping @MainActor @Sendable (RecordedCommand) -> Void = { _ in },
        onEvidence: @escaping @MainActor @Sendable (Bool) -> Void = { _ in },
        endReason: @escaping @MainActor @Sendable () -> SessionEndReason
    ) -> Task<Void, Never> {
        return Task.detached {
            let writer = openLog(at: logFile, tab: tabNumber, budget: budget)
            if writer == nil { await onFailure() }
            var current: RecordedCommand?
            func append(_ event: LogEvent, at time: Date? = nil) async {
                guard let writer else { return }
                do {
                    guard let saved = try await writer.record(event, at: time) else { return }
                    switch saved {
                    case .commandStart(let id, let cmd, _):
                        current = RecordedCommand(id: id, command: cmd)
                    case .rawChunk(let id?, let text) where id == current?.id:
                        current?.append(text)
                    case .untracked:
                        current?.append("", incomplete: true)
                    case .commandEnd(let id, _, let text, let truncated, _, _) where id == current?.id:
                        current?.append(text, incomplete: truncated)
                        if let current { await onCompleted(current) }
                        current = nil
                    case .evidence: await onEvidence(true)
                    default: break
                    }
                } catch LogWriterError.budgetExceeded where event.type == "evidence" {
                    await onEvidence(false)
                } catch {
                    logger.error("t\(tabNumber) could not write \(event.type): \(error, privacy: .private)")
                    await onFailure()
                }
            }
            await append(.sessionStart(sessionStart))
            var stream = RecordingStream(recordOutput: policy.recordOutput)
            func write(_ items: [TimedLogEvent]) async {
                for item in items { await append(item.event, at: item.time) }
            }
            if policy.startPaused { await write(stream.receive(.action(.pause(true), .now))) }
            await output.consume { input in
                await write(stream.receive(input))
                if let active = stream.screenChange { await onScreenChange(active) }
            }
            if output.overflowed { await onOverflow() }
            await write(stream.finish(interrupted: output.overflowed))
            let reason = output.overflowed ? .recordingOverflow : await endReason()
            await append(.sessionEnd(reason: reason))
            await writer?.close()
        }
    }

    /// The terminal keeps working when its log cannot be opened, for example
    /// when `logs/` was deleted; the error goes to the system log.
    private static func openLog(at url: URL, tab: Int, budget: StorageBudget) -> LogWriter? {
        do {
            return try LogWriter(url: url, budget: budget)
        } catch {
            logger.error("t\(tab) cannot open its log at \(url.path, privacy: .private): \(error)")
            return nil
        }
    }

}
