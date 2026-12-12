// Appends to a session log as fast as it can until it is killed, for the
// crash test in LogStoreTests. After each append returns, it prints the
// line's seq, so the test knows which lines must survive a kill -9.
//
//     LogCrashWriter /tmp/x/t1-local.jsonl
import Foundation
import LogStore

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: LogCrashWriter <log file>\n".utf8))
    exit(2)
}
let writer = try LogWriter(url: URL(filePath: CommandLine.arguments[1]))
// Large lines, so the kill is likely to land while one is being written.
let output = String(repeating: "A", count: 256 * 1024)

try await writer.append(
    .sessionStart(
        SessionStart(
            term: "t1", tabName: "crash", shell: "/bin/zsh", cwd: "~", host: "test", appVersion: "0",
            integration: true)))
var number = 0
while true {
    number += 1
    let line = try await writer.append(
        .commandEnd(
            id: "c\(number)", exit: 0, output: output, truncated: false, bytes: output.utf8.count, durationMs: 1))
    // FileHandle writes straight to the pipe, with no buffer that the kill
    // could take along.
    FileHandle.standardOutput.write(Data("\(line.seq)\n".utf8))
}
