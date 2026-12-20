/// One event in a terminal's session log, the `type` of a JSONL line, with
/// the fields the spec gives it ("Log format").
///
/// ```swift
/// let event = LogEvent.commandStart(id: "c1", cmd: "xxd enc", cwd: "~/CTFs/pico/enc/files")
/// ```
public enum LogEvent: Equatable, Sendable {
    case sessionStart(SessionStart)
    /// `cwd` is `nil` when the shell has not reported a directory yet.
    case commandStart(id: String, cmd: String, cwd: String?)
    /// `exit` is `nil` when the shell never reported one (`exit`, a lost marker).
    case commandEnd(id: String, exit: Int?, output: String, truncated: Bool, bytes: Int, durationMs: Int)
    /// Output with no command around it; `id` names the command when this is
    /// a partial block of a long one.
    case rawChunk(id: String?, output: String)
    case untracked(id: String, cmd: String, reason: UntrackedReason)
    case evidence(text: String)
    case highlight(target: String, part: HighlightPart)
    case unhighlight(target: String, part: HighlightPart)
    case sentToNotes(target: String, file: String)
    case outputOmitted(id: String?)
    case recordingPaused
    case recordingResumed
    case sessionEnd(reason: SessionEndReason)

    /// The `type` field, as written in the file.
    public var type: String {
        switch self {
        case .sessionStart: "session_start"
        case .commandStart: "command_start"
        case .commandEnd: "command_end"
        case .rawChunk: "raw_chunk"
        case .untracked: "untracked"
        case .evidence: "evidence"
        case .highlight: "highlight"
        case .unhighlight: "unhighlight"
        case .sentToNotes: "sent_to_notes"
        case .outputOmitted: "output_omitted"
        case .recordingPaused: "recording_paused"
        case .recordingResumed: "recording_resumed"
        case .sessionEnd: "session_end"
        }
    }
}

/// The fields of `session_start`, grouped because there are seven of them.
public struct SessionStart: Equatable, Sendable {
    /// The terminal's fixed id, such as `t1`.
    public var term: String
    public var tabName: String
    public var shell: String
    public var cwd: String
    public var host: String
    public var appVersion: String
    /// Whether the shell integration is active, so commands are recorded one
    /// by one; `false` means the log holds only raw output.
    public var integration: Bool

    public init(
        term: String, tabName: String, shell: String, cwd: String, host: String, appVersion: String,
        integration: Bool
    ) {
        self.term = term
        self.tabName = tabName
        self.shell = shell
        self.cwd = cwd
        self.host = host
        self.appVersion = appVersion
        self.integration = integration
    }
}

public enum HighlightPart: String, Sendable, Codable {
    case input, output
}

public enum UntrackedReason: String, Sendable, Codable {
    case alternateScreen = "alternate_screen"
}

public enum SessionEndReason: String, Sendable, Codable {
    case closed
    case recordingOverflow = "recording_overflow"
    case shellExited = "shell_exited"
}

extension LogEvent {
    var containsOutput: Bool {
        switch self {
        case .rawChunk, .evidence: true
        case .commandEnd(_, _, let text, _, _, _): !text.isEmpty
        default: false
        }
    }
}
