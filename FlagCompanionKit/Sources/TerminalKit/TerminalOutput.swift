import Foundation
import Synchronization

/// Single-reader mailbox between the terminal view and the recording task.
/// The producer cannot wait for disk on the main thread. On overflow, keep
/// the accepted prefix and stop. Splicing across a lost shell marker could
/// turn prompt echo into command output.
///
///     let output = TerminalOutput()
///     output.send(Array("ok".utf8))
///     output.finish()
public final class TerminalOutput: Sendable {
    /// Actions share the PTY queue so a slow disk cannot move pause boundaries.
    public enum Action: Sendable {
        case pause(Bool)
        case mark(id: String, input: Bool, enabled: Bool)
        case evidence(String)
        case sentToNotes(String)

        var size: Int {
            switch self {
            case .pause: 0
            case .mark(let id, _, _), .sentToNotes(let id): id.utf8.count
            case .evidence(let text): text.utf8.count
            }
        }
    }

    public enum Input: Sendable {
        case bytes([UInt8], Date)
        case tick(Date)
        case action(Action, Date)
    }

    private struct State {
        var bytes = 0
        var packets = 0
        var tickPending = false
        var finished = false
        var overflow = false
    }

    private let state = Mutex(State())
    private let limit: Int
    private let packetLimit: Int
    private let stream: AsyncStream<Input>
    private let sender: AsyncStream<Input>.Continuation

    public init(limit: Int = 4 * 1024 * 1024, packetLimit: Int = 4096) {
        precondition(limit > 0 && packetLimit > 0)
        self.limit = limit
        self.packetLimit = packetLimit
        // One extra slot for the coalesced timer. The counters also include
        // the packet currently being processed by the writer.
        (stream, sender) = AsyncStream.makeStream(bufferingPolicy: .bufferingOldest(packetLimit + 1))
    }

    public var overflowed: Bool { state.withLock { $0.overflow } }
    public var pendingBytes: Int { state.withLock { $0.bytes } }

    public func send(_ bytes: [UInt8], at time: Date = .now) {
        guard !bytes.isEmpty else { return }
        state.withLock { counters in
            guard !counters.finished else { return }
            guard bytes.count <= limit - counters.bytes, counters.packets < packetLimit else {
                counters.finished = true
                counters.overflow = true
                sender.finish()
                return
            }
            counters.bytes += bytes.count
            counters.packets += 1
            sender.yield(.bytes(bytes, time))
        }
    }

    /// A rejected action leaves the feed open and the UI unchanged.
    public func enqueue(_ action: Action, at time: Date = .now) -> Bool {
        state.withLock { counters in
            guard !counters.finished, counters.packets < packetLimit,
                action.size <= limit - counters.bytes else { return false }
            counters.bytes += action.size
            counters.packets += 1
            sender.yield(.action(action, time))
            return true
        }
    }

    public func finish() {
        state.withLock { counters in
            counters.finished = true
            sender.finish()
        }
    }

    func tick() {
        state.withLock { counters in
            guard !counters.finished, !counters.tickPending else { return }
            counters.tickPending = true
            sender.yield(.tick(.now))
        }
    }

    /// Await each write before reading more. A stalled writer gets at most
    /// one timer event, even if it is stalled for many timer periods.
    public func consume(_ receive: (Input) async -> Void) async {
        let timer = Task {
            while (try? await Task.sleep(for: .milliseconds(250))) != nil { tick() }
        }
        defer { timer.cancel() }
        for await input in stream {
            await receive(input)
            state.withLock { counters in
                switch input {
                case .bytes(let bytes, _):
                    counters.bytes -= bytes.count
                    counters.packets -= 1
                case .action(let action, _):
                    counters.bytes -= action.size
                    counters.packets -= 1
                case .tick:
                    counters.tickPending = false
                }
            }
        }
    }
}
