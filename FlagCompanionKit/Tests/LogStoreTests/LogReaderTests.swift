import Foundation
import LogStore
import Testing

private let start = #"{"v":1,"seq":1,"ts":"2026-10-16T10:34:38.120-04:00","type":"session_start","term":"t1","tab_name":"local","shell":"/bin/zsh","cwd":"~/CTFs/pico/enc/files","host":"mac","app_version":"0.1.0","integration":true}"#
private let paused = #"{"v":1,"seq":2,"ts":"2026-10-16T10:35:00.000-04:00","type":"recording_paused"}"#
private let end = #"{"v":1,"seq":3,"ts":"2026-10-16T10:36:00.000-04:00","type":"session_end","reason":"closed"}"#

private func read(_ text: String) throws -> LogFile {
    try LogReader.read(Data(text.utf8))
}

/// Sanitized interactive SSH recording. Only the numbered test lines retain
/// their original block boundaries. Login, prompts and identifiers are excluded.
@Test func sshReplayPreservesEveryRowAcrossChunksAndFinalRemainder() throws {
    let url = try #require(Bundle.module.url(forResource: "ssh", withExtension: "jsonl", subdirectory: "Fixtures"))
    let log = try LogReader.read(contentsOf: url)
    #expect(!log.discardedLastLine)
    #expect(log.lines.map(\.seq) == Array(1...10))
    var text = ""
    var chunks = 0
    for line in log.lines {
        switch line.event {
        case .sessionStart, .commandStart("c1", "ssh fixture", _), .sessionEnd(.closed): break
        case .rawChunk("c1", let part):
            chunks += 1
            text += part
        case .commandEnd("c1", 0, let remainder, false, let bytes, _):
            text += remainder
            #expect(text.utf8.count == bytes)
        default: Issue.record("Unexpected event at sequence \(line.seq)")
        }
    }
    #expect(chunks == 6)
    let expected = (30000...38000).map { "FC-E7-\($0)\n" }.joined()
    #expect(text == expected)
}

@Test func aCompleteFileIsReadWhole() throws {
    let log = try read([start, paused, end].joined(separator: "\n") + "\n")
    #expect(log.lines.map(\.seq) == [1, 2, 3])
    #expect(log.lines.last?.event == .sessionEnd(reason: .closed))
    #expect(!log.discardedLastLine)
}

@Test func anEmptyFileHasNoLines() throws {
    #expect(try read("") == LogFile(lines: [], discardedLastLine: false))
}

@Test func aLastLineCutByACrashIsDiscarded() throws {
    let log = try read(start + "\n" + paused + "\n" + #"{"v":1,"seq":3,"ts":"2026-10-16T1"#)
    #expect(log.lines.map(\.seq) == [1, 2])
    #expect(log.discardedLastLine)
}

@Test func aLastLineCutInsideALetterIsDiscarded() throws {
    var data = Data((start + "\n" + #"{"v":1,"seq":2,"ts":"2026-10-16T10:35:00.000-04:00","type":"raw_chunk","output":"caf"#).utf8)
    data.append(contentsOf: Array("é".utf8).prefix(1))  // half of the two bytes of é
    let log = try LogReader.read(data)
    #expect(log.lines.map(\.seq) == [1])
    #expect(log.discardedLastLine)
}

@Test func aCompleteLastLineWithoutItsNewlineIsKept() throws {
    // The write was cut right before its "\n": the JSON itself is whole.
    let log = try read(start + "\n" + paused)
    #expect(log.lines.map(\.seq) == [1, 2])
    #expect(!log.discardedLastLine)
}

@Test func aMalformedLineInTheMiddleThrows() {
    let text = [start, #"{"v":1,"seq":2,"ts":"2026-10-16T1"#, end].joined(separator: "\n") + "\n"
    #expect(throws: LogReaderError.self) { try read(text) }
    do {
        _ = try read(text)
    } catch let LogReaderError.malformedLine(number, _) {
        #expect(number == 2)
    } catch {
        Issue.record("unexpected error \(error)")
    }
}

@Test func anEmptyLineInTheMiddleThrows() {
    #expect(throws: LogReaderError.self) { try read(start + "\n\n" + end + "\n") }
}

@Test func unknownTypesAreSkippedAnywhere() throws {
    let future = #"{"v":2,"seq":2,"ts":"2026-10-16T10:35:00.000-04:00","type":"voice_note","file":"a.m4a"}"#
    let log = try read([start, future, end].joined(separator: "\n") + "\n")
    #expect(log.lines.map(\.seq) == [1, 3])
    #expect(!log.discardedLastLine)
}

@Test func whatTheWriterWritesTheReaderReadsBack() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "LogReaderTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appending(path: "t1-local.jsonl")

    let writer = try LogWriter(url: url)
    let events: [LogEvent] = [
        .commandStart(id: "c1", cmd: "echo \"oi\"\nls", cwd: "~/x"),
        .commandEnd(id: "c1", exit: 0, output: "oi\n\u{1B}ok", truncated: false, bytes: 6, durationMs: 3),
        .sessionEnd(reason: .shellExited),
    ]
    for event in events { try await writer.append(event) }
    await writer.close()

    let log = try LogReader.read(contentsOf: url)
    #expect(log.lines.map(\.event) == events)
    #expect(log.lines.map(\.seq) == [1, 2, 3])
}
