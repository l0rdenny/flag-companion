import Foundation
import LogStore
import SessionKit
import TerminalKit

/// State for one ordered PTY feed. Private bytes go through the shell parser
/// for synchronization, but never through the output cleaner or log writer.
nonisolated struct RecordingStream {
    private var translator = SessionLogTranslator()
    private var parser = SessionParser(streaming: true)
    private var paused = false
    private var resuming = false
    private var privateCommand = false
    private var deferredEnd: [TimedLogEvent] = []
    private(set) var screenChange: Bool?

    init(recordOutput: Bool = true) {
        translator.recordOutput = recordOutput
    }

    mutating func receive(_ input: TerminalOutput.Input) -> [TimedLogEvent] {
        screenChange = nil
        switch input {
        case .bytes(let bytes, let time): return feed(bytes, at: time)
        case .tick(let time): return translator.flushIfQuiet(at: time)
        case .action(.pause(let requested), let time): return pause(requested, at: time)
        case .action(let action, let time):
            guard !paused, let event = action.event else { return [] }
            return translator.flush() + [TimedLogEvent(event: event, time: time)]
        }
    }

    private mutating func feed(_ bytes: [UInt8], at time: Date) -> [TimedLogEvent] {
        guard resuming else { return consume(parser.feed(bytes), at: time) }
        paused = true
        var remaining = bytes[...]
        while parser.hasPendingEscape, let byte = remaining.popFirst() {
            _ = consume(parser.feed([byte]), at: time)
        }
        paused = false
        guard !parser.hasPendingEscape else { return [] }
        resuming = false
        parser.resumeRecording()
        let pending = drainDeferred(at: time)
        return pending + consume(parser.feed(Array(remaining)), at: time)
    }

    private mutating func pause(_ requested: Bool, at time: Date) -> [TimedLogEvent] {
        if requested {
            resuming = false
            guard !paused else { return [] }
            paused = true
            translator.markPause()
            return translator.flush() + [TimedLogEvent(event: .recordingPaused, time: time)]
        }
        guard paused else { return [] }
        resuming = parser.hasPendingEscape
        parser.resumeRecording()
        paused = false
        return [TimedLogEvent(event: .recordingResumed, time: time)] + drainDeferred(at: time)
    }

    private mutating func drainDeferred(at time: Date) -> [TimedLogEvent] {
        defer { deferredEnd = [] }
        return deferredEnd.map { TimedLogEvent(event: $0.event, time: time) }
    }

    private mutating func consume(_ events: [SessionEvent], at time: Date) -> [TimedLogEvent] {
        var result: [TimedLogEvent] = []
        for event in events {
            if case .alternateScreen(let active) = event { screenChange = active }
            if case .commandStart = event { privateCommand = paused }
            if privateCommand {
                if case .commandEnd = event { privateCommand = false }
            } else if paused {
                if case .commandEnd(let id, _, let output) = event {
                    let end = SessionEvent.commandEnd(id: id, exitCode: nil, output: output)
                    deferredEnd = translator.logEvents(for: StampedEvent(event: end, time: time))
                }
            } else {
                result += translator.logEvents(for: StampedEvent(event: event, time: time))
            }
        }
        return result
    }

    mutating func finish(interrupted: Bool) -> [TimedLogEvent] {
        translator.interrupted = interrupted
        let last = consume(parser.finish(), at: .now)
        return last + translator.flush() + deferredEnd
    }
}

private extension TerminalOutput.Action {
    nonisolated var event: LogEvent? {
        switch self {
        case .pause: return nil
        case .mark(let id, let input, let enabled):
            let part: HighlightPart = input ? .input : .output
            return enabled ? .highlight(target: id, part: part) : .unhighlight(target: id, part: part)
        case .evidence(let text): return .evidence(text: text)
        case .sentToNotes(let id): return .sentToNotes(target: id, file: "findings.md")
        }
    }
}
