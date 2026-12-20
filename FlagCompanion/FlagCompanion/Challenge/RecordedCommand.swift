import SessionKit

/// Only the last completed command and the in-flight preview live in memory.
/// JSONL remains the source of the full output.
nonisolated struct RecordedCommand: Sendable {
    let id: String
    let command: String
    private var buffer = HeadTailBuffer()
    private(set) var incomplete = false

    init(id: String, command: String) {
        self.id = id
        self.command = command
    }

    mutating func append(_ text: String, incomplete: Bool = false) {
        buffer.append(Array(text.utf8))
        self.incomplete = self.incomplete || incomplete
    }

    var markdown: String {
        let output = buffer.contents
        var body = "$ " + command + "\n" + String(decoding: output.head, as: UTF8.self)
        if buffer.omittedBytes > 0 {
            body += "\n[… \(buffer.omittedBytes) bytes omitted from this note …]\n"
        }
        body += String(decoding: output.tail, as: UTF8.self)
        if incomplete { body += "\n[Recording incomplete]\n" }
        if !body.hasSuffix("\n") { body += "\n" }
        var longest = 0
        var run = 0
        for byte in body.utf8 {
            run = byte == 96 ? run + 1 : 0
            longest = max(longest, run)
        }
        let fence = String(repeating: "`", count: max(3, longest + 1))
        return fence + "\n" + body + fence + "\n"
    }
}
