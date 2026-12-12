import Foundation

/// The session log files in a challenge's `logs/` folder, named
/// `t<N>-<tab name>.jsonl`, one per terminal session.
///
/// Every session gets a new number, so a file is never written again once
/// its session ends: a challenge reopened tomorrow starts past yesterday's
/// files instead of appending to them.
///
/// ```swift
/// // logs/ holds t1-terminal-1.jsonl and t2-ssh.jsonl
/// LogFiles.nextTerminalNumber(in: logs)  // 3
/// ```
public enum LogFiles {
    /// One past the highest `N` among the `t<N>-…jsonl` files in `folder`,
    /// or 1 when there are none or the folder does not exist. Only the names
    /// are read, never the files.
    public static func nextTerminalNumber(in folder: URL) -> Int {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        return (names.compactMap { terminalNumber(inFileNamed: $0) }.max() ?? 0) + 1
    }

    /// The `N` in `t<N>-<anything>.jsonl`, or `nil` for any other name.
    static func terminalNumber(inFileNamed name: String) -> Int? {
        guard name.hasPrefix("t"), name.hasSuffix(".jsonl") else { return nil }
        let digits = name.dropFirst().prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, name.dropFirst(1 + digits.count).hasPrefix("-") else { return nil }
        return Int(digits)
    }
}
