import Foundation

/// The whole parser for one terminal: `OSCScanner` finds the markers, and
/// `SessionStateMachine` turns them into commands.
///
/// ```swift
/// var parser = SessionParser()
/// for chunk in chunks { events += parser.feed(chunk) }
/// events += parser.finish()  // the shell exited
/// ```
public struct SessionParser: Sendable {
    private var scanner = OSCScanner()
    private var machine: SessionStateMachine

    public init(outputLimit: Int = CommandOutputLimit.maxBytesPerCommand, streaming: Bool = false) {
        machine = SessionStateMachine(outputLimit: outputLimit, streaming: streaming)
    }

    public mutating func feed(_ chunk: [UInt8]) -> [SessionEvent] {
        scanner.feed(chunk).flatMap { machine.handle($0) }
    }

    /// A marker split across resume must finish on the private side.
    public var hasPendingEscape: Bool { scanner.hasPendingEscape }

    /// Drop the last private path but keep the prompt, screen and command identity.
    public mutating func resumeRecording() {
        machine.forgetDirectory()
    }

    /// Ends the session, closing a command the shell never ended.
    public mutating func finish() -> [SessionEvent] {
        machine.shellExited()
    }

    /// Parses a terminal's output as it arrives, off the main thread, so a
    /// command printing megabytes never makes the window stutter.
    ///
    /// `chunks` is read by a single task, one chunk at a time, so they are
    /// parsed in the order they were printed even when a marker is split
    /// between two of them. One `Task` per chunk would give no such order.
    /// When `chunks` finishes (the shell exited), the open command is closed
    /// and the returned stream finishes too.
    ///
    /// Each event carries the time its chunk arrived, read here and not where
    /// the event is received: the main thread may be busy drawing when a
    /// marker arrives, and a late time would shorten or stretch the command.
    ///
    /// ```swift
    /// for await stamped in SessionParser.events(from: chunks) {
    ///     log.write(stamped.event, at: stamped.time)
    /// }
    /// ```
    public static func events(
        from chunks: AsyncStream<[UInt8]>,
        outputLimit: Int = CommandOutputLimit.maxBytesPerCommand,
        streaming: Bool = false,
        now: @escaping @Sendable () -> Date = { Date() }
    ) -> AsyncStream<StampedEvent> {
        let (events, output) = AsyncStream.makeStream(of: StampedEvent.self)
        // Detached: it must not inherit the caller's actor, which in the app
        // is the main actor.
        let task = Task.detached {
            var parser = SessionParser(outputLimit: outputLimit, streaming: streaming)
            for await chunk in chunks {
                let time = now()
                for event in parser.feed(chunk) { output.yield(StampedEvent(event: event, time: time)) }
            }
            let time = now()
            for event in parser.finish() { output.yield(StampedEvent(event: event, time: time)) }
            output.finish()
        }
        output.onTermination = { _ in task.cancel() }
        return events
    }
}

/// An event and the time the output holding it arrived.
public struct StampedEvent: Equatable, Sendable {
    public let event: SessionEvent
    public let time: Date

    public init(event: SessionEvent, time: Date) {
        self.event = event
        self.time = time
    }
}
