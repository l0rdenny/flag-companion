import Foundation
import LogStore
import TerminalKit
import Testing

@testable import FlagCompanion

@Test func resumeInsidePrivateMarkerDoesNotExposeItsSuffix() {
    var stream = RecordingStream()
    let packets: [TerminalOutput.Input] = [
        .action(.pause(true), .now),
        .bytes(Array("\u{1B}]133;C;cmdline_url=private".utf8), .now),
        .action(.pause(false), .now),
        .bytes(Array("suffix\u{07}hidden\u{1B}]133;D;0\u{07}visible".utf8), .now)
    ]
    let events = (packets.flatMap { stream.receive($0) } + stream.finish(interrupted: false)).map(\.event)
    #expect(events == [.recordingPaused, .recordingResumed, .rawChunk(id: nil, output: "visible")])
}

@Test func privateExitKeepsOnlyTheRecordedPrefix() {
    var stream = RecordingStream()
    let packets: [TerminalOutput.Input] = [
        .bytes(Array("\u{1B}]133;C;cmdline_url=run\u{07}ok".utf8), .now),
        .action(.pause(true), .now),
        .bytes(Array("hidden\u{1B}]133;D;8\u{07}".utf8), .now),
        .action(.evidence("hidden"), .now),
        .action(.pause(false), .now)
    ]
    let events = packets.flatMap { stream.receive($0) }.map(\.event)
    #expect(events.map(\.type) == ["command_start", "raw_chunk", "recording_paused", "recording_resumed", "command_end"])
    guard case .commandEnd("c1", nil, "", true, 2, _) = events.last else {
        Issue.record("Expected only the two recorded bytes")
        return
    }
}

@Test func noHooksStillRespectPauseAndResume() {
    var stream = RecordingStream()
    let packets: [TerminalOutput.Input] = [
        .bytes(Array("first".utf8), .now),
        .action(.pause(true), .now),
        .bytes(Array("private".utf8), .now),
        .action(.pause(false), .now),
        .bytes(Array("last".utf8), .now)
    ]
    let events = (packets.flatMap { stream.receive($0) } + stream.finish(interrupted: false)).map(\.event)
    #expect(events == [.rawChunk(id: nil, output: "first"), .recordingPaused, .recordingResumed,
        .rawChunk(id: nil, output: "last")])
}

@Test func commandsOnlyDiscardsIdleAndCommandOutput() {
    var stream = RecordingStream(recordOutput: false)
    let text = "idle\u{1B}]133;C;cmdline_url=run\u{07}secret\u{1B}]133;D;0\u{07}tail"
    let items = stream.receive(.bytes(Array(text.utf8), .now)) + stream.finish(interrupted: false)
    #expect(items.map(\.event.type) == ["command_start", "command_end"])
    guard case .commandEnd(_, 0, "", _, _, _) = items.last?.event else {
        Issue.record("Expected command status with no output")
        return
    }
}
