import Foundation
import LogStore
import Synchronization
import Testing

/// The `LogCrashWriter` executable, built next to this test bundle. The
/// bundle is found through the file this code was loaded from, since the
/// test runner does not list it in `Bundle.allBundles`.
private func crashWriterURL() throws -> URL {
    var info = Dl_info()
    try #require(dladdr(#dsohandle, &info) != 0, "the file this test was loaded from")
    // .../Debug/LogStoreTests.xctest/Contents/MacOS/LogStoreTests
    var folder = URL(filePath: String(cString: info.dli_fname))
    while !folder.lastPathComponent.hasSuffix(".xctest") {
        try #require(folder.pathComponents.count > 1, "a .xctest bundle around the tests")
        folder.deleteLastPathComponent()
    }
    let url = folder.deletingLastPathComponent().appending(path: "LogCrashWriter")
    try #require(FileManager.default.isExecutableFile(atPath: url.path(percentEncoded: false)))
    return url
}

/// The highest seq the writer reported, from what it printed so far.
private final class Reports: Sendable {
    private let text = Mutex("")

    func add(_ data: Data) {
        text.withLock { $0 += String(decoding: data, as: UTF8.self) }
    }

    /// Only whole lines count: the last one may still be arriving.
    var highestSeq: Int {
        text.withLock { text in
            text.split(separator: "\n").dropLast(text.hasSuffix("\n") ? 0 : 1).compactMap { Int($0) }.max() ?? 0
        }
    }
}

/// Starts the writer, lets it append until it reported `lines` lines, then
/// kills it with SIGKILL, which it cannot catch or clean up after. Returns
/// the highest seq it reported before dying.
private func killWriterMidWrite(logFile: URL, after lines: Int) async throws -> Int {
    let process = Process()
    process.executableURL = try crashWriterURL()
    process.arguments = [logFile.path(percentEncoded: false)]
    let pipe = Pipe()
    process.standardOutput = pipe
    let reports = Reports()
    pipe.fileHandleForReading.readabilityHandler = { reports.add($0.availableData) }
    try process.run()

    let deadline = ContinuousClock.now + .seconds(10)
    while reports.highestSeq < lines {
        try #require(ContinuousClock.now < deadline, "the writer stopped reporting")
        try #require(process.isRunning, "the writer exited on its own")
        try await Task.sleep(for: .milliseconds(5))
    }
    kill(process.processIdentifier, SIGKILL)
    process.waitUntilExit()

    // Reports printed before the kill are still in the pipe.
    pipe.fileHandleForReading.readabilityHandler = nil
    reports.add(pipe.fileHandleForReading.readDataToEndOfFile())
    #expect(process.terminationReason == .uncaughtSignal)
    #expect(process.terminationStatus == SIGKILL)
    return reports.highestSeq
}

/// The spec's "Done when" for E6: a `kill -9` mid-write leaves a file the
/// reader rebuilds without errors. Run several times, so the kill lands at
/// different points of a write.
@Test(arguments: 1...5)
func aKilledWriterLeavesAReadableLogWithEveryConfirmedLine(run: Int) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "LogCrashTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let logFile = folder.appending(path: "t1-crash.jsonl")

    let confirmed = try await killWriterMidWrite(logFile: logFile, after: 10 * run)
    let log = try LogReader.read(contentsOf: logFile)

    // Readable, in order, with no gap.
    #expect(log.lines.map(\.seq) == Array(1...log.lines.count))
    guard case .sessionStart = log.lines.first?.event else {
        Issue.record("the first line is not session_start")
        return
    }
    // Every line whose append returned survived, with no fsync: the kernel,
    // not the dead process, held the bytes.
    #expect(log.lines.count >= confirmed)
    // A crash leaves no session_end.
    #expect(log.lines.last?.event.type == "command_end")
}
