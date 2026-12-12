import Foundation
import Testing

@testable import LogStore

private func folder(with names: [String]) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "LogFilesTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for name in names {
        try Data().write(to: folder.appending(path: name))
    }
    return folder
}

@Test func nextNumberIsOnePastTheHighest() throws {
    let logs = try folder(with: ["t1-terminal-1.jsonl", "t4-ssh.jsonl", "t2-terminal-2.jsonl"])
    #expect(LogFiles.nextTerminalNumber(in: logs) == 5)
}

@Test func anEmptyOrMissingFolderStartsAtOne() throws {
    #expect(LogFiles.nextTerminalNumber(in: try folder(with: [])) == 1)
    #expect(LogFiles.nextTerminalNumber(in: URL(filePath: "/nonexistent/logs")) == 1)
}

@Test func onlyLogNamesCount() throws {
    let logs = try folder(with: ["t9.jsonl", "t7-notes.md", "x3-a.jsonl", "tx-a.jsonl", "t2-a.jsonl"])
    #expect(LogFiles.nextTerminalNumber(in: logs) == 3)
}

@Test(arguments: [
    ("t1-local.jsonl", 1),
    ("t12-terminal-12.jsonl", 12),
])
func numberIsReadFromTheName(name: String, number: Int) {
    #expect(LogFiles.terminalNumber(inFileNamed: name) == number)
}

@Test(arguments: ["t-local.jsonl", "t1local.jsonl", "t1-local.json", "local.jsonl", "t١-local.jsonl"])
func otherNamesHaveNoNumber(name: String) {
    #expect(LogFiles.terminalNumber(inFileNamed: name) == nil)
}
