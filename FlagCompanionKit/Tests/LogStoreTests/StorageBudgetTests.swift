import Foundation
import LogStore
import Testing

private func workspace() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    for name in ["files", "logs", "prints", "notes", "history/objects"] {
        try FileManager.default.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true)
    }
    return folder
}

@Test func countsManagedDirectoriesAndReconcilesExternalEdits() throws {
    let folder = try workspace()
    defer { try? FileManager.default.removeItem(at: folder) }
    let budget = StorageBudget(folder: folder)
    for name in ["logs/session", "prints/p.png", "notes/n.md", "history/objects/a", "files/ignored"] {
        try Data(repeating: 0, count: 100).write(to: folder.appending(path: name))
    }
    try FileManager.default.createSymbolicLink(
        at: folder.appending(path: "notes/link"), withDestinationURL: folder.appending(path: "files/ignored"))
    budget.refresh()
    #expect(budget.usage.used == 400)
    #expect(!budget.usage.incomplete)
}

@Test func concurrentWritersCannotSpendTheSameAllowance() async throws {
    let folder = try workspace()
    defer { try? FileManager.default.removeItem(at: folder) }
    let budget = StorageBudget(folder: folder, limit: 10_000)
    let urls = ["logs/a", "logs/b"].map { folder.appending(path: $0) }
    let writers = try urls.map { try LogWriter(url: $0, budget: budget) }
    try await withThrowingTaskGroup(of: Void.self) { group in
        for writer in writers {
            group.addTask {
                try await writer.record(.rawChunk(id: "c1", output: String(repeating: "\"", count: 3000)))
                try await writer.record(.commandEnd(id: "c1", exit: 0, output: "",
                    truncated: false, bytes: 3000, durationMs: 3))
                await writer.close()
            }
        }
        try await group.waitForAll()
    }
    let logs = try urls.map { try LogReader.read(contentsOf: $0).lines }
    let types = logs.map { $0[0].event.type }.sorted()
    #expect(types == ["output_omitted", "raw_chunk"])
    #expect(logs.allSatisfy { $0.map(\.seq) == [1, 2] })
    let total = try urls.reduce(0) { try $0 + Data(contentsOf: $1).count }
    #expect(total == budget.usage.used && total <= budget.usage.limit)
    let omitted = try #require(logs.first { $0.first?.event == .outputOmitted(id: "c1") })
    #expect(omitted.last?.event == .commandEnd(
        id: "c1", exit: 0, output: "", truncated: true, bytes: 3000, durationMs: 3))
}

@Test func expansionDuringCommandPreservesTheGapAndResumesOutput() async throws {
    let folder = try workspace()
    defer { try? FileManager.default.removeItem(at: folder) }
    let budget = StorageBudget(folder: folder, limit: 1000)
    let url = folder.appending(path: "logs/a")
    let writer = try LogWriter(url: url, budget: budget)
    for _ in 0..<3 {
        try await writer.record(.rawChunk(id: "c2", output: String(repeating: "x", count: 1000)))
    }
    budget.expand(to: 5000)
    try await writer.record(.rawChunk(id: "c2", output: "back"))
    try await writer.record(.commandEnd(id: "c2", exit: 0, output: "", truncated: false, bytes: 3004, durationMs: 2))
    await writer.close()
    let events = try LogReader.read(contentsOf: url).lines.map(\.event)
    #expect(events == [.outputOmitted(id: "c2"), .rawChunk(id: "c2", output: "back"),
        .commandEnd(id: "c2", exit: 0, output: "", truncated: true, bytes: 3004, durationMs: 2)])
}
