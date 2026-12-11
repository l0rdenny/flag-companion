import Foundation
import LogStore
import Testing

/// The spec's example was written at UTC-4.
private let specTimeZone = TimeZone(secondsFromGMT: -4 * 3600)!

/// 2026-10-16T10:34:38.120-04:00, the first line of the spec's example.
private let specTime = Date(timeIntervalSince1970: 1_792_161_278.120)

private func line(_ seq: Int, _ event: LogEvent, at time: Date = specTime) -> LogLine {
    LogLine(seq: seq, time: time, event: event)
}

// MARK: - The spec's example, byte for byte

@Test func sessionStartMatchesTheSpec() {
    let start = SessionStart(
        term: "t1", tabName: "local", shell: "/bin/zsh", cwd: "~/CTFs/picoCTF-2026/enc/files",
        host: "MacBook-Pro-67", appVersion: "0.1.0", integration: true)
    #expect(
        line(1, .sessionStart(start)).encoded(in: specTimeZone)
            == #"{"v":1,"seq":1,"ts":"2026-10-16T10:34:38.120-04:00","type":"session_start","term":"t1","tab_name":"local","shell":"/bin/zsh","cwd":"~/CTFs/picoCTF-2026/enc/files","host":"MacBook-Pro-67","app_version":"0.1.0","integration":true}"#
    )
}

@Test func commandStartMatchesTheSpec() {
    let event = LogEvent.commandStart(id: "c1", cmd: "xxd enc", cwd: "~/CTFs/picoCTF-2026/enc/files")
    #expect(
        line(2, event, at: specTime + 24.321).encoded(in: specTimeZone)
            == #"{"v":1,"seq":2,"ts":"2026-10-16T10:35:02.441-04:00","type":"command_start","id":"c1","cmd":"xxd enc","cwd":"~/CTFs/picoCTF-2026/enc/files"}"#
    )
}

@Test func commandEndMatchesTheSpec() {
    let event = LogEvent.commandEnd(
        id: "c1", exit: 0, output: "00000000: e685 a3e6 85a4 e695 ...", truncated: false, bytes: 251,
        durationMs: 27)
    #expect(
        line(3, event, at: specTime + 24.348).encoded(in: specTimeZone)
            == #"{"v":1,"seq":3,"ts":"2026-10-16T10:35:02.468-04:00","type":"command_end","id":"c1","exit":0,"output":"00000000: e685 a3e6 85a4 e695 ...","truncated":false,"bytes":251,"duration_ms":27}"#
    )
}

// MARK: - Values that could break a hand-built line

@Test func unknownExitCodeIsNull() {
    let event = LogEvent.commandEnd(id: "c4", exit: nil, output: "", truncated: false, bytes: 0, durationMs: 5)
    #expect(line(1, event).encoded(in: specTimeZone).contains(#""exit":null,"#))
}

@Test func quotesNewlinesAndEscapesStayInsideTheString() throws {
    let cmd = "echo \"a\\b\"\nprintf '\u{1B}[31m%s' ç"
    let encoded = line(1, .commandStart(id: "c1", cmd: cmd, cwd: "/tmp")).encoded()
    #expect(!encoded.contains("\n"))  // one event, one line
    #expect(!encoded.contains("\u{1B}"))  // no raw control bytes in the file
    #expect(try LogLine.decode(encoded)?.event == .commandStart(id: "c1", cmd: cmd, cwd: "/tmp"))
}

// MARK: - Round trip

private let everyEvent: [LogEvent] = [
    .sessionStart(
        SessionStart(
            term: "t2", tabName: "ssh box", shell: "/bin/zsh", cwd: "/tmp", host: "ctf-box",
            appVersion: "0.1.0", integration: false)),
    .commandStart(id: "c1", cmd: "ls", cwd: nil),
    .commandEnd(id: "c1", exit: 130, output: "^C\n", truncated: true, bytes: 70_000, durationMs: 1200),
    .rawChunk(id: nil, output: "[1]  + done  sleep 10\n"),
    .rawChunk(id: "c2", output: "partial"),
    .untracked(id: "c3", cmd: "vim notes.md", reason: .alternateScreen),
    .highlight(target: "c1", part: .output),
    .unhighlight(target: "c1", part: .input),
    .sentToNotes(target: "c1", file: "notes/findings.md"),
    .recordingPaused,
    .recordingResumed,
    .sessionEnd(reason: .shellExited),
    .sessionEnd(reason: .closed),
]

@Test(arguments: everyEvent)
func everyEventSurvivesARoundTrip(event: LogEvent) throws {
    let original = line(7, event)
    #expect(try LogLine.decode(original.encoded()) == original)
}

// MARK: - Reading

@Test func unknownTypeIsSkipped() throws {
    // A newer app version may add types; an older reader must not fail on them.
    #expect(try LogLine.decode(#"{"v":1,"seq":9,"ts":"2026-10-16T10:34:38.120-04:00","type":"bookmark","at":3}"#) == nil)
}

@Test func malformedLineThrows() {
    // A line cut in half by a power loss.
    #expect(throws: (any Error).self) {
        try LogLine.decode(#"{"v":1,"seq":9,"ts":"2026-10-16T10:3"#)
    }
}

@Test func knownTypeWithAMissingFieldThrows() {
    #expect(throws: (any Error).self) {
        try LogLine.decode(#"{"v":1,"seq":9,"ts":"2026-10-16T10:34:38.120-04:00","type":"command_start","id":"c1"}"#)
    }
}
