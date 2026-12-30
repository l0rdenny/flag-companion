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

@MainActor
@Test func clearPreservesInputAndDoesNotAlterAlternateScreen() throws {
    let host = HeadlessTerminal { _ in }
    let terminal = try #require(host.terminal)
    terminal.feed(text: "old output\r\n$ pending")
    SwiftTermTerminal.movePromptToTop(terminal)
    terminal.clearScrollback()
    #expect(terminal.getLine(row: 0)?.translateToString(trimRight: true) == "$ pending")
    #expect(terminal.buffer.y == 0)
    #expect(terminal.buffer.x == 9)
    terminal.feed(text: "\u{1B}[?1049h\u{1B}[3;1Heditor")
    #expect(terminal.isCurrentBufferAlternate)
    SwiftTermTerminal.movePromptToTop(terminal)
    #expect(terminal.buffer.y == 2)
    #expect(terminal.getLine(row: 2)?.translateToString(trimRight: true) == "editor")
}

@MainActor
@Test func restoredTextCannotSendTerminalControlSequences() {
    let text = SwiftTermTerminal.historyText("one\r\n\u{1B}]52;bad\u{7}\u{9B}2J")
    #expect(text.hasPrefix("one\r\n]52;bad2J"))
    #expect(!text.contains("\u{1B}"))
}

@MainActor
@Test func restoredHistoryIsSearchableBeforeStartingShell() {
    let terminal = SwiftTermTerminal()
    terminal.displayHistory("$ ls\nprevious-result")
    #expect(terminal.find("previous-result", backwards: true))
    terminal.endSearch()
}
