import Foundation
import SessionKit
import Synchronization
import Testing

private func bytes(_ text: String) -> [UInt8] { Array(text.utf8) }

@Test func parserJoinsScannerAndStateMachine() {
    var parser = SessionParser()
    var events = parser.feed(bytes("\u{1B}]133;A\u{07}% \u{1B}]133;C;cmdline_url=ls\u{07}a.txt\r\n\u{1B}]133;D;0\u{07}"))
    events += parser.finish()
    #expect(
        events == [
            .commandStart(id: "c1", command: "ls", directory: nil),
            .commandEnd(id: "c1", exitCode: 0, output: CommandOutput(bytes("a.txt\r\n"))),
        ])
}

@Test func finishClosesTheOpenCommand() {
    var parser = SessionParser()
    _ = parser.feed(bytes("\u{1B}]133;A\u{07}\u{1B}]133;C;cmdline_url=exit\u{07}"))
    #expect(parser.finish() == [.commandEnd(id: "c1", exitCode: nil, output: CommandOutput([]))])
}

@Test func streamGivesTheSameEventsAsFeedingByHand() async throws {
    let url = try #require(Bundle.module.url(forResource: "basic", withExtension: "raw", subdirectory: "Fixtures"))
    let recording = Array(try Data(contentsOf: url))

    var parser = SessionParser()
    let expected = parser.feed(recording) + parser.finish()

    // Small chunks, so a marker is split across many of them: if the stream
    // ever handled two chunks out of order, the markers would break.
    let (chunks, input) = AsyncStream.makeStream(of: [UInt8].self)
    for start in stride(from: 0, to: recording.count, by: 3) {
        input.yield(Array(recording[start..<min(start + 3, recording.count)]))
    }
    input.finish()  // the shell exited

    var received: [SessionEvent] = []
    for await stamped in SessionParser.events(from: chunks) { received.append(stamped.event) }

    // Output outside a command comes out as it arrives, so its chunks follow
    // the input's: compare the commands, and the raw bytes joined.
    #expect(received.filter(\.isCommand) == expected.filter(\.isCommand))
    #expect(received.filter(\.isCommand).count == 8)  // four commands, a start and an end each
    #expect(received.flatMap(\.rawBytes) == expected.flatMap(\.rawBytes))
}

@Test func streamStampsEachEventWithTheTimeItsChunkArrived() async {
    // One time per chunk, and one more when the shell exits.
    let times = Mutex([100, 102, 105].map { Date(timeIntervalSince1970: $0) })
    let (chunks, input) = AsyncStream.makeStream(of: [UInt8].self)
    input.yield(bytes("\u{1B}]133;A\u{07}\u{1B}]133;C;cmdline_url=sleep%202\u{07}"))
    input.yield(bytes("\u{1B}]133;D;0\u{07}"))
    input.finish()

    var received: [StampedEvent] = []
    let events = SessionParser.events(from: chunks, now: { times.withLock { $0.removeFirst() } })
    for await stamped in events { received.append(stamped) }

    #expect(received.map(\.time) == [Date(timeIntervalSince1970: 100), Date(timeIntervalSince1970: 102)])
    #expect(received.first?.event == .commandStart(id: "c1", command: "sleep 2", directory: nil))
}

@Test(arguments: ["47", "1047", "1049"])
func alternateScreenIgnoresEmbeddedMarkersAndRepeatedSwitches(mode: String) {
    let enter = "\u{1B}[?\(mode)h"
    let leave = "\u{1B}[?\(mode)l"
    let start = "\u{1B}]133;C;cmdline_url=vim\u{07}"
    let end = "\u{1B}]133;D;1\u{07}"
    var parser = SessionParser(outputLimit: 2)
    let stream = start + "a" + enter + enter + "hidden" + end + leave + leave + "b" + end
    let events = bytes(stream).flatMap { parser.feed([$0]) }
    #expect(events == [
        .commandStart(id: "c1", command: "vim", directory: nil),
        .alternateScreen(true), .alternateScreen(false),
        .commandEnd(id: "c1", exitCode: 1, output: CommandOutput(bytes("ab"))),
    ])
}

@Test func shellExitInsideAlternateScreenClosesCommandOnce() {
    var parser = SessionParser()
    _ = parser.feed(bytes("\u{1B}]133;C\u{07}ok\u{1B}[?1049hhidden"))
    #expect(parser.finish() == [
        .alternateScreen(false),
        .commandEnd(id: "c1", exitCode: nil, output: CommandOutput(bytes("ok"))),
    ])
    #expect(parser.finish().isEmpty)
}

@Test func rawScreenDoesNotLeakOutputOrInventCommands() {
    var parser = SessionParser()
    let events = parser.feed(bytes("a\u{1B}[?47hsecret\u{1B}[?47lb"))
    #expect(events == [
        .rawChunk(output: bytes("a")), .alternateScreen(true),
        .alternateScreen(false), .rawChunk(output: bytes("b")),
    ])
}

extension SessionEvent {
    fileprivate var isCommand: Bool { !isRawChunk }
    fileprivate var isRawChunk: Bool {
        if case .rawChunk = self { true } else { false }
    }
    fileprivate var rawBytes: [UInt8] {
        if case .rawChunk(let output) = self { output } else { [] }
    }
}
