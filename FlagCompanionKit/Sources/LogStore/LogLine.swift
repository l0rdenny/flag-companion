import Foundation

/// One line of a session log: the common fields (`v`, `seq`, `ts`, `type`)
/// and the event's own.
///
/// The line is built by hand, field by field, so the fields keep the spec's
/// order and a person reading the file with `cat` sees `v`, `seq`, `ts` and
/// `type` first. `JSONEncoder` alone would order them differently on every
/// run. Every value still goes through `JSONEncoder`, so quotes, newlines and
/// control bytes are always escaped.
///
/// ```swift
/// let line = LogLine(seq: 2, time: .now, event: .commandStart(id: "c1", cmd: "ls", cwd: "/tmp"))
/// line.encoded()
/// // {"v":1,"seq":2,"ts":"2026-10-16T10:35:02.441-04:00","type":"command_start","id":"c1",...}
/// ```
public struct LogLine: Equatable, Sendable {
    public var seq: Int
    public var time: Date
    public var event: LogEvent

    public init(seq: Int, time: Date, event: LogEvent) {
        self.seq = seq
        self.time = time
        self.event = event
    }

    // MARK: - Writing

    /// The JSON object for this line, without the final newline. `timeZone`
    /// sets the offset written in `ts`; it is the Mac's own outside tests.
    public func encoded(in timeZone: TimeZone = .current) -> String {
        var object = OrderedJSONObject()
        object.add("v", LogFormat.currentVersion)
        object.add("seq", seq)
        object.add("ts", Timestamp.string(from: time, in: timeZone))
        object.add("type", event.type)

        switch event {
        case .sessionStart(let start):
            object.add("term", start.term)
            object.add("tab_name", start.tabName)
            object.add("shell", start.shell)
            object.add("cwd", start.cwd)
            object.add("host", start.host)
            object.add("app_version", start.appVersion)
            object.add("integration", start.integration)
        case .commandStart(let id, let cmd, let cwd):
            object.add("id", id)
            object.add("cmd", cmd)
            object.add("cwd", cwd)
        case .commandEnd(let id, let exit, let output, let truncated, let bytes, let durationMs):
            object.add("id", id)
            object.add("exit", exit)
            object.add("output", output)
            object.add("truncated", truncated)
            object.add("bytes", bytes)
            object.add("duration_ms", durationMs)
        case .outputOmitted(let id):
            if let id { object.add("id", id) }
            object.add("reason", "storage_limit")
        case .rawChunk(let id, let output):
            if let id { object.add("id", id) }
            object.add("output", output)
        case .untracked(let id, let cmd, let reason):
            object.add("id", id)
            object.add("cmd", cmd)
            object.add("reason", reason)
        case .evidence(let text):
            object.add("text", text)
        case .highlight(let target, let part), .unhighlight(let target, let part):
            object.add("target", target)
            object.add("part", part)
        case .sentToNotes(let target, let file):
            object.add("target", target)
            object.add("file", file)
        case .recordingPaused, .recordingResumed:
            break
        case .sessionEnd(let reason):
            object.add("reason", reason)
        }
        return object.text
    }

    // MARK: - Reading

    /// Reads one line. Returns `nil` for a `type` this version does not know,
    /// so files from a newer app still open, and throws when the line is not
    /// valid JSON or misses a field its type needs (a line cut by a crash).
    public static func decode(_ text: String) throws -> LogLine? {
        let fields = try JSONDecoder().decode(Fields.self, from: Data(text.utf8))
        guard let event = try fields.event() else { return nil }
        guard let time = Timestamp.date(from: try fields.require(\.ts, "ts")) else {
            throw LogLineError.invalidTimestamp
        }
        return LogLine(seq: try fields.require(\.seq, "seq"), time: time, event: event)
    }
}

public enum LogLineError: Error, Equatable {
    case missingField(String)
    case invalidTimestamp
}

/// Every field any event can have, all optional: which ones must be present
/// depends on `type`, checked in `event()`.
private struct Fields: Decodable {
    var seq: Int?
    var ts: String?
    var type: String?
    var term: String?
    var tab_name: String?
    var shell: String?
    var cwd: String?
    var host: String?
    var app_version: String?
    var integration: Bool?
    var id: String?
    var cmd: String?
    var exit: Int?
    var text: String?
    var output: String?
    var truncated: Bool?
    var bytes: Int?
    var duration_ms: Int?
    var reason: String?
    var target: String?
    var part: HighlightPart?
    var file: String?

    func require<Value>(_ field: KeyPath<Fields, Value?>, _ name: String) throws -> Value {
        guard let value = self[keyPath: field] else { throw LogLineError.missingField(name) }
        return value
    }

    func reason<Reason: RawRepresentable<String>>(_: Reason.Type) throws -> Reason {
        guard let reason = Reason(rawValue: try require(\.reason, "reason")) else {
            throw LogLineError.missingField("reason")
        }
        return reason
    }

    /// `nil` for an unknown type.
    func event() throws -> LogEvent? {
        switch try require(\.type, "type") {
        case "session_start":
            .sessionStart(
                SessionStart(
                    term: try require(\.term, "term"), tabName: try require(\.tab_name, "tab_name"),
                    shell: try require(\.shell, "shell"), cwd: try require(\.cwd, "cwd"),
                    host: try require(\.host, "host"), appVersion: try require(\.app_version, "app_version"),
                    integration: try require(\.integration, "integration")))
        case "command_start":
            .commandStart(id: try require(\.id, "id"), cmd: try require(\.cmd, "cmd"), cwd: cwd)
        case "command_end":
            .commandEnd(
                id: try require(\.id, "id"), exit: exit, output: try require(\.output, "output"),
                truncated: try require(\.truncated, "truncated"), bytes: try require(\.bytes, "bytes"),
                durationMs: try require(\.duration_ms, "duration_ms"))
        case "output_omitted": .outputOmitted(id: id)
        case "raw_chunk":
            .rawChunk(id: id, output: try require(\.output, "output"))
        case "untracked":
            .untracked(
                id: try require(\.id, "id"), cmd: try require(\.cmd, "cmd"), reason: try reason(UntrackedReason.self))
        case "evidence": .evidence(text: try require(\.text, "text"))
        case "highlight":
            .highlight(target: try require(\.target, "target"), part: try require(\.part, "part"))
        case "unhighlight":
            .unhighlight(target: try require(\.target, "target"), part: try require(\.part, "part"))
        case "sent_to_notes":
            .sentToNotes(target: try require(\.target, "target"), file: try require(\.file, "file"))
        case "recording_paused":
            .recordingPaused
        case "recording_resumed":
            .recordingResumed
        case "session_end":
            .sessionEnd(reason: try reason(SessionEndReason.self))
        default:
            nil
        }
    }
}

/// A JSON object whose fields stay in the order they were added.
private struct OrderedJSONObject {
    private var fields: [String] = []

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes  // paths read as /tmp, not \/tmp
        return encoder
    }()

    /// `nil` is written as `null`.
    mutating func add(_ key: String, _ value: some Encodable) {
        // Encoding a String, number, Bool or nil cannot fail.
        let json = (try? Self.encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
        fields.append("\"\(key)\":\(json)")
    }

    var text: String { "{" + fields.joined(separator: ",") + "}" }
}

/// `ts`: ISO 8601 with milliseconds and the offset, as in
/// `2026-10-16T10:34:38.120-04:00`. `ISO8601DateFormatter` is used because
/// `Date.ISO8601FormatStyle` writes the offset as `-0400` and cuts the
/// milliseconds instead of rounding them.
private enum Timestamp {
    static func string(from date: Date, in timeZone: TimeZone) -> String {
        formatter(in: timeZone).string(from: date)
    }

    static func date(from string: String) -> Date? {
        formatter(in: .gmt).date(from: string)
    }

    private static func formatter(in timeZone: TimeZone) -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = timeZone
        return formatter
    }
}
