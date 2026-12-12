import Foundation

/// A session log read back: its lines in order, without the ones whose type
/// this version does not know.
public struct LogFile: Equatable, Sendable {
    public var lines: [LogLine]
    /// The last line was cut short, as when the app is killed mid-write, and
    /// was left out. The session then has no `session_end`.
    public var discardedLastLine: Bool

    public init(lines: [LogLine], discardedLastLine: Bool) {
        self.lines = lines
        self.discardedLastLine = discardedLastLine
    }
}

/// Reads a session log written by `LogWriter`.
///
/// The writer only appends whole lines, so a crash can only cut the file at
/// its end: a malformed last line is dropped. A malformed line anywhere else
/// cannot come from a crash; it means a bug, two writers or an edit by hand,
/// so it throws instead of being skipped, which would hide the cause.
///
/// ```swift
/// let log = try LogReader.read(contentsOf: logs.appending(path: "t1-local.jsonl"))
/// log.lines.first?.event        // .sessionStart(...)
/// log.discardedLastLine         // true after a kill -9
/// ```
public enum LogReader {
    public static func read(contentsOf url: URL) throws -> LogFile {
        try read(Data(contentsOf: url))
    }

    /// Bytes that are not valid UTF-8, such as a letter cut in half at the
    /// end, become U+FFFD instead of failing the whole file.
    public static func read(_ data: Data) throws(LogReaderError) -> LogFile {
        var pieces = String(decoding: data, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: false)
        // A file that ends in "\n", as every complete one does, leaves an
        // empty piece after it.
        if pieces.last?.isEmpty == true { pieces.removeLast() }

        var lines: [LogLine] = []
        for (index, piece) in pieces.enumerated() {
            let isLast = index == pieces.count - 1
            do {
                if let line = try LogLine.decode(String(piece)) { lines.append(line) }
            } catch {
                if isLast { return LogFile(lines: lines, discardedLastLine: true) }
                throw .malformedLine(number: index + 1, reason: String(describing: error))
            }
        }
        return LogFile(lines: lines, discardedLastLine: false)
    }
}

public enum LogReaderError: Error, Equatable {
    /// `number` counts from 1, as editors do.
    case malformedLine(number: Int, reason: String)
}
