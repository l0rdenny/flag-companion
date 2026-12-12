import Foundation
import LogStore
import SessionKit
import Testing

@testable import FlagCompanion

private let start = Date(timeIntervalSince1970: 1_792_161_302.441)

private func stamped(_ event: SessionEvent, at time: Date) -> StampedEvent {
    StampedEvent(event: event, time: time)
}

@MainActor
@Test func durationIsTheTimeBetweenTheParsersMarkers() {
    var translator = SessionLogTranslator()
    _ = translator.logEvents(for: stamped(.commandStart(id: "c1", command: "sleep 2", directory: nil), at: start))
    let end = translator.logEvents(
        for: stamped(.commandEnd(id: "c1", exitCode: 0, output: CommandOutput([])), at: start + 2.0004)).first?.event
    #expect(end == .commandEnd(id: "c1", exit: 0, output: "", truncated: false, bytes: 0, durationMs: 2000))
}

@MainActor
@Test func outputIsCleanedAndBytesCountTheRawOutput() {
    var translator = SessionLogTranslator()
    _ = translator.logEvents(for: stamped(.commandStart(id: "c1", command: "ls", directory: nil), at: start))
    let raw = Array("\u{1B}[34ma.txt\u{1B}[0m\r\n".utf8)
    let end = translator.logEvents(
        for: stamped(.commandEnd(id: "c1", exitCode: 0, output: CommandOutput(raw)), at: start + 0.027)).first?.event
    #expect(end == .commandEnd(id: "c1", exit: 0, output: "a.txt\n", truncated: false, bytes: raw.count, durationMs: 27))
}

@MainActor
@Test func truncatedOutputIsMarkedTruncated() {
    var translator = SessionLogTranslator()
    _ = translator.logEvents(for: stamped(.commandStart(id: "c1", command: "yes", directory: nil), at: start))
    let output = CommandOutput(head: Array("y\n".utf8), tail: Array("y\n".utf8), totalBytes: 1000)
    guard case .commandEnd(_, _, _, let truncated, let bytes, _)? = translator.logEvents(
        for: stamped(.commandEnd(id: "c1", exitCode: nil, output: output), at: start + 1)).first?.event
    else {
        Issue.record("not a command_end")
        return
    }
    #expect(truncated)
    #expect(bytes == 1000)
}

@MainActor
@Test func theDirectoryIsWrittenFromHome() {
    var translator = SessionLogTranslator()
    let home = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
    let directory = (home as NSString).appendingPathComponent("CTFs/pico/enc/files")
    let event = translator.logEvents(
        for: stamped(.commandStart(id: "c1", command: "xxd enc", directory: directory), at: start)).first?.event
    #expect(event == .commandStart(id: "c1", cmd: "xxd enc", cwd: "~/CTFs/pico/enc/files"))
}

// MARK: - Output outside commands

private func raw(_ text: String, at time: Date) -> StampedEvent {
    stamped(.rawChunk(output: Array(text.utf8)), at: time)
}

@MainActor
@Test func outputOutsideACommandWaitsUntilItGoesQuiet() {
    var translator = SessionLogTranslator()
    #expect(translator.logEvents(for: raw("done\n", at: start)).isEmpty)
    #expect(translator.flushIfQuiet(at: start + 0.5).isEmpty)
    #expect(
        translator.flushIfQuiet(at: start + 1)
            == [TimedLogEvent(event: .rawChunk(id: nil, output: "done\n"), time: start)])
    #expect(translator.flushIfQuiet(at: start + 5).isEmpty)  // written once
}

@MainActor
@Test func aColorSplitBetweenPiecesIsCleanedWhole() {
    var translator = SessionLogTranslator()
    _ = translator.logEvents(for: raw("\u{1B}[3", at: start))
    _ = translator.logEvents(for: raw("1mERRO\u{1B}[0m\n", at: start + 0.01))
    #expect(translator.flush().map(\.event) == [.rawChunk(id: nil, output: "ERRO\n")])
}

@MainActor
@Test func keystrokesCloseTogetherBecomeOneChunk() {
    var translator = SessionLogTranslator()
    for (offset, key) in ["l", "s", "\r\n"].enumerated() {
        _ = translator.logEvents(for: raw(key, at: start + Double(offset) * 0.2))
        #expect(translator.flushIfQuiet(at: start + Double(offset) * 0.2 + 0.1).isEmpty)
    }
    #expect(translator.flushIfQuiet(at: start + 2).map(\.event) == [.rawChunk(id: nil, output: "ls\n")])
}

@MainActor
@Test func zshsPromptSpAloneIsSkipped() {
    var translator = SessionLogTranslator()
    _ = translator.logEvents(for: raw("\u{1B}[1m\u{1B}[7m%\u{1B}[27m\u{1B}[1m\u{1B}[0m" + String(repeating: " ", count: 79) + "\r \r", at: start))
    #expect(translator.flush().isEmpty)
}

@MainActor
@Test func pendingOutputIsWrittenBeforeTheNextCommand() {
    var translator = SessionLogTranslator()
    _ = translator.logEvents(for: raw("[1] + done sleep 5\n", at: start))
    let events = translator.logEvents(
        for: stamped(.commandStart(id: "c1", command: "ls", directory: nil), at: start + 0.1)
    ).map(\.event.type)
    #expect(events == ["raw_chunk", "command_start"])
}

@MainActor
@Test func outputThatNeverStopsIsWrittenInBlocksCutAtALine() {
    var translator = SessionLogTranslator()
    translator.maxPendingBytes = 8
    #expect(translator.logEvents(for: raw("y\ny\n", at: start)).isEmpty)
    let written = translator.logEvents(for: raw("y\ny\ny", at: start + 0.01))
    #expect(written.map(\.event) == [.rawChunk(id: nil, output: "y\ny\ny\ny\n")])
    // The piece after the last newline waits for the next block.
    #expect(translator.flush().map(\.event) == [.rawChunk(id: nil, output: "y")])
}
