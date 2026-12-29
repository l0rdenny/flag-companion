import AppKit
import Observation
import SwiftTerm

/// `TerminalEmulating` backed by SwiftTerm's `LocalProcessTerminalView`, which
/// creates the pseudo-terminal, runs the shell and draws its output.
///
/// ```swift
/// let terminal = SwiftTermTerminal()
/// terminal.start(ShellLaunch.login(shell: UserShell.path(), in: filesFolder))
/// ```
@MainActor
public final class SwiftTermTerminal: TerminalEmulating {
    private let terminalView = OutputTappingTerminalView(frame: .zero)
    private let processEvents = ProcessEvents()

    public var onExit: (() -> Void)?
    public var view: NSView { terminalView }
    public let output = TerminalOutput()

    @Observable @MainActor public final class ScrollState {
        public fileprivate(set) var fraction: CGFloat = 1
        public fileprivate(set) var progress: CGFloat = 0
    }

    public var scrollState: ScrollState { terminalView.scrollState }

    public func scroll(to progress: CGFloat) {
        terminalView.scroll(toPosition: Double(progress))
    }

    public init(fontSize: CGFloat = 13) {
        // SwiftTerm reserves columns for its native scroller unless it is
        // hidden. Hide it before the first PTY sizing and leave it hidden.
        terminalView.subviews.compactMap { $0 as? NSScroller }.first?.isHidden = true
        terminalView.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        // Text colors follow the system appearance, so the terminal matches light and dark mode.
        terminalView.nativeBackgroundColor = .textBackgroundColor
        terminalView.nativeForegroundColor = .textColor
        terminalView.processDelegate = processEvents
        // Only a copy is made here, on the main thread; parsing happens
        // wherever `output` is read.
        terminalView.onOutput = { [output] bytes in
            if !output.overflowed { output.send(Array(bytes)) }
        }
        processEvents.onTerminated = { [weak self, output] in
            output.finish()
            self?.onExit?()
        }
    }

    public func applyFont(_ font: NSFont) {
        guard terminalView.font != font else { return }
        terminalView.font = font
    }

    /// Repaint the existing terminal without touching its PTY or scrollback.
    public func applyColors(
        background: NSColor, foreground: NSColor, cursor: NSColor,
        selection: NSColor, ansi: [UInt32]
    ) {
        terminalView.nativeBackgroundColor = background
        terminalView.nativeForegroundColor = foreground
        terminalView.caretColor = cursor
        terminalView.selectedTextBackgroundColor = selection
        terminalView.installColors(
            ansi.map { rgb in
                SwiftTerm.Color(
                    red8: UInt16(rgb >> 16 & 255), green8: UInt16(rgb >> 8 & 255),
                    blue8: UInt16(rgb & 255))
            })
        terminalView.needsDisplay = true
    }

    public var hasRunningCommand: Bool {
        guard let process = terminalView.process, process.running, process.childfd >= 0 else {
            return false
        }
        // The terminal's foreground process group is the shell itself while it waits at
        // the prompt, and the running program's group while a command runs.
        let foregroundGroup = tcgetpgrp(process.childfd)
        return foregroundGroup > 0 && foregroundGroup != process.shellPid
    }

    public var selection: String? { terminalView.getSelection() }

    public func locateCommand(id: String, text: String) {
        terminalView.gutter.locate(id: id, text: text)
    }

    public func markCommand(id: String, input: Bool, enabled: Bool) {
        terminalView.gutter.mark(id: id, input: input, enabled: enabled)
    }

    public func start(_ launch: ShellLaunch) {
        terminalView.startProcess(
            executable: launch.executable,
            args: [],
            environment: launch.environment,
            execName: launch.processName,
            currentDirectory: launch.currentDirectory
        )
    }

    public func terminate() {
        processEvents.onTerminated = nil
        output.finish()
        terminalView.process?.terminate()
    }

    public func focus() {
        terminalView.window?.makeFirstResponder(terminalView)
    }
}

/// A `LocalProcessTerminalView` that also hands every chunk the shell prints
/// to `onOutput`, right after drawing it. SwiftTerm calls `dataReceived` on
/// the main thread, so `onOutput` must stay quick.
private final class OutputTappingTerminalView: LocalProcessTerminalView {
    let scrollState = SwiftTermTerminal.ScrollState()

    override func viewWillDraw() {
        super.viewWillDraw()
        let fraction = canScroll ? scrollThumbsize : 1
        let progress = CGFloat(scrollPosition)
        if scrollState.fraction != fraction { scrollState.fraction = fraction }
        if scrollState.progress != progress { scrollState.progress = progress }
    }

    lazy var gutter: TerminalGutter = {
        let overlay = TerminalGutter(frame: bounds)
        overlay.autoresizingMask = [.width, .height]
        addSubview(overlay)
        return overlay
    }()

    override func scrolled(source: TerminalView, position: Double) {
        super.scrolled(source: source, position: position)
        gutter.needsDisplay = true
    }

    override func scrolled(source terminal: Terminal, yDisp: Int) {
        super.scrolled(source: terminal, yDisp: yDisp)
        gutter.needsDisplay = true
    }

    var onOutput: ((ArraySlice<UInt8>) -> Void)?

    override func dataReceived(slice: ArraySlice<UInt8>) {
        super.dataReceived(slice: slice)
        onOutput?(slice)
        gutter.needsDisplay = true
    }
}

/// Receives SwiftTerm's process callbacks, which arrive on the main queue.
@MainActor
private final class ProcessEvents: @preconcurrency LocalProcessTerminalViewDelegate {
    var onTerminated: (() -> Void)?

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        onTerminated?()
        onTerminated = nil
    }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
}

extension SwiftTermTerminal: TerminalScreen {
    public func find(_ text: String, backwards: Bool) -> Bool {
        guard !text.isEmpty else { return false }
        return backwards ? terminalView.findPrevious(text) : terminalView.findNext(text)
    }

    public func endSearch() {
        terminalView.clearSearch()
    }

    public func clearScreen() {
        let terminal = terminalView.getTerminal()
        guard !terminal.isCurrentBufferAlternate else { return }
        endSearch()
        Self.movePromptToTop(terminal)
        terminalView.clearScrollback()
        terminalView.gutter.needsDisplay = true
    }

    // Leave the current input line intact, without injecting escapes into the PTY stream.
    static func movePromptToTop(_ terminal: Terminal) {
        guard !terminal.isCurrentBufferAlternate else { return }
        for _ in 0..<terminal.buffer.y { terminal.scroll() }
        terminal.buffer.y = 0
    }
}

extension SwiftTermTerminal: TerminalHistoryDisplaying {
    public var reportedDirectory: URL? {
        guard let value = terminalView.getTerminal().hostCurrentDirectory,
              let url = URL(string: value), url.isFileURL else { return nil }
        return URL(filePath: url.path, directoryHint: .isDirectory)
    }

    public func displayHistory(_ text: String) {
        // No send(), process input or dataReceived: history belongs only to the display.
        terminalView.feed(text: Self.historyText(text))
    }

    static func historyText(_ text: String) -> String {
        // Logs can be edited outside the app. Never interpret embedded terminal controls.
        let safe = text.unicodeScalars.filter {
            $0 == "\n" || $0 == "\t" || !CharacterSet.controlCharacters.contains($0)
        }
        let body = String(safe).replacingOccurrences(of: "\n", with: "\r\n")
        return body + (body.hasSuffix("\n") ? "" : "\r\n") + "── Restored history · New shell ──\r\n"
    }
}
