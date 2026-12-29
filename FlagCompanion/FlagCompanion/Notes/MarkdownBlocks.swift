import Foundation

/// One block of a note for the preview: a heading, a fenced code block or a
/// paragraph. SwiftUI's `Text` renders inline Markdown but drops headings and
/// code fences, so the preview splits the note into blocks first.
nonisolated enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case code(String)
    case paragraph(String)
}

nonisolated enum MarkdownBlocks {
    static func parse(_ markdown: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var code: [String]?
        var fenceWidth = 3

        func flushParagraph() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }

        for line in markdown.components(separatedBy: "\n") {
            let width = line.prefix { $0 == "`" }.count
            if width >= fenceWidth {
                if let open = code {
                    blocks.append(.code(open.joined(separator: "\n")))
                    code = nil
                    fenceWidth = 3
                } else {
                    flushParagraph()
                    fenceWidth = width
                    code = []
                }
            } else if code != nil {
                code?.append(line)
            } else if let heading = heading(in: line) {
                flushParagraph()
                blocks.append(heading)
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                flushParagraph()
            } else {
                paragraph.append(line)
            }
        }
        // An unclosed fence still shows its code, as most Markdown editors do.
        if let open = code { blocks.append(.code(open.joined(separator: "\n"))) }
        flushParagraph()
        return blocks
    }

    private static func heading(in line: String) -> MarkdownBlock? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        let text = line.dropFirst(hashes + 1).trimmingCharacters(in: .whitespaces)
        return .heading(level: hashes, text: text)
    }
}

/// Foundation distinguishes image destinations from links, escapes and inline code.
nonisolated enum MarkdownInline: Equatable {
    case text(AttributedString)
    case image(URL, alt: String)

    static func parse(_ source: String) -> [Self] {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let parsed = try? AttributedString(markdown: source, options: options) else {
            return [.text(AttributedString(source))]
        }
        var parts: [Self] = []
        for (url, range) in parsed.runs[\.imageURL] {
            let fragment = parsed[range]
            if let url {
                let alt = String(fragment.characters)
                // Adjacent images with the same URL can share an attribute run.
                if alt.allSatisfy({ $0 == "\u{FFFC}" }) {
                    parts.append(contentsOf: repeatElement(.image(url, alt: ""), count: alt.count))
                } else {
                    parts.append(.image(url, alt: alt))
                }
            } else {
                let trimmed = fragment.characters.drop(while: { $0.isWhitespace })
                if let last = trimmed.lastIndex(where: { !$0.isWhitespace }) {
                    parts.append(.text(AttributedString(fragment[trimmed.startIndex...last])))
                }
            }
        }
        return parts
    }
}
