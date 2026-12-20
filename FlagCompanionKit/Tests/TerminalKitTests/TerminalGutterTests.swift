import SwiftTerm
import Testing
@testable import TerminalKit

@MainActor
@Test func gutterLocatesPromptInsteadOfIdenticalOutputAndTracksScrolling() throws {
    let host = HeadlessTerminal { _ in }
    let terminal = try #require(host.terminal)
    terminal.feed(text: "\u{1B}]133;A\u{07}$ \u{1B}]133;B\u{07}xxd enc\r\n")
    terminal.feed(text: "\u{1B}]133;C;cmdline_url=xxd%20enc\u{07}xxd enc\r\n\u{1B}]133;D;0\u{07}")
    #expect(TerminalGutter.commandRow(for: "xxd enc", in: terminal) == 0)
    terminal.feed(text: String(repeating: "line\r\n", count: 40))
    #expect(TerminalGutter.commandRow(for: "xxd enc", in: terminal) == 0)
    #expect(TerminalGutter.commandRow(for: "missing", in: terminal) == nil)
}
