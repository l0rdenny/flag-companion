import AppKit
import SwiftTerm

/// A click-through margin. Bind to the actual buffer line, never a screen
/// coordinate. Discard anchors when scrolling or reflow replaces the line.
final class TerminalGutter: NSView {
    private struct Anchor {
        weak var line: BufferLine?
        let row: Int
        var input = false
        var output = false
    }

    private var anchors: [String: Anchor] = [:]
    private var latest: String?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func locate(id: String, text: String) {
        guard let terminal = (superview as? TerminalView)?.getTerminal(), !text.isEmpty else { return }
        if let latest, let old = anchors[latest], !old.input && !old.output {
            anchors[latest] = nil
        }
        latest = id
        if let row = Self.commandRow(for: text, in: terminal) {
            anchors[id] = Anchor(line: terminal.getScrollInvariantLine(row: row), row: row)
        }
    }

    static func commandRow(for text: String, in terminal: Terminal) -> Int? {
        let top = terminal.buffer.totalLinesTrimmed + terminal.getTopVisibleRow()
        let bottom = top + terminal.rows - 1
        guard !terminal.isCurrentBufferAlternate else { return nil }
        for row in stride(from: bottom, through: max(bottom - 512, terminal.buffer.totalLinesTrimmed), by: -1) {
            guard let line = terminal.getScrollInvariantLine(row: row),
                line.translateToString(trimRight: true).hasSuffix(text) else { continue }
            let absolute = row - terminal.buffer.totalLinesTrimmed
            guard !terminal.semanticPromptMarks(at: absolute).isEmpty ||
                terminal.semanticRowKind(at: absolute) != nil else { continue }
            return row
        }
        return nil
    }

    func mark(id: String, input: Bool, enabled: Bool) {
        if input { anchors[id]?.input = enabled } else { anchors[id]?.output = enabled }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let view = superview as? TerminalView else { return }
        let terminal = view.getTerminal()
        guard !terminal.isCurrentBufferAlternate else { return }
        let top = terminal.buffer.totalLinesTrimmed + terminal.getTopVisibleRow()
        let height = view.getOptimalFrameSize().height / CGFloat(max(1, terminal.rows))
        for (id, anchor) in anchors {
            guard let line = anchor.line, anchor.row >= terminal.buffer.totalLinesTrimmed else {
                anchors[id] = nil
                continue
            }
            guard terminal.getScrollInvariantLine(row: anchor.row) === line else { continue }
            for offset in 0...1 where offset == 0 ? anchor.input : anchor.output {
                let row = anchor.row - top + offset
                guard (0..<terminal.rows).contains(row) else { continue }
                (offset == 0 ? NSColor.systemOrange : NSColor.systemBlue).setFill()
                NSRect(x: 0, y: bounds.height - CGFloat(row + 1) * height, width: 3, height: height).fill()
            }
        }
    }
}
