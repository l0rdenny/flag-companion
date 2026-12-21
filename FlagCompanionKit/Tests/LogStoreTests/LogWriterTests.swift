import Foundation
import Synchronization
import Testing

@testable import LogStore

/// A fresh, empty folder for one test's log file.
private func temporaryLogURL() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "LogWriterTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder.appending(path: "t1-local.jsonl")
}

private func lines(of url: URL) throws -> [String] {
    try String(contentsOf: url, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false)
        .map(String.init)
}

@Test func appendWritesOneLinePerEventEndingInANewline() async throws {
    let url = try temporaryLogURL()
    let writer = try LogWriter(url: url)
    try await writer.append(.recordingPaused)
    try await writer.append(.recordingResumed)

    let written = try lines(of: url)
    #expect(written.count == 3)  // two lines, then the empty piece after the last "\n"
    #expect(written.last == "")
    #expect(try LogLine.decode(written[0])?.event == .recordingPaused)
    #expect(try LogLine.decode(written[1])?.event == .recordingResumed)
}

@Test func seqCountsUpFromOne() async throws {
    let writer = try LogWriter(url: try temporaryLogURL())
    let first = try await writer.append(.recordingPaused)
    let second = try await writer.append(.recordingResumed)
    #expect(first.seq == 1)
    #expect(second.seq == 2)
}

@Test func linesAreReadableBeforeClose() async throws {
    // Nothing waits in the app: what `append` returned from is already in the file.
    let url = try temporaryLogURL()
    let writer = try LogWriter(url: url)
    try await writer.append(.recordingPaused)
    #expect(try lines(of: url).first.flatMap(LogLine.decode)?.seq == 1)
}

@Test func theFileIsOnlyReadableByTheUser() async throws {
    let url = try temporaryLogURL()
    _ = try LogWriter(url: url)
    let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    #expect(mode == 0o600)
}

@Test func anExistingFileIsNeverOpened() async throws {
    let url = try temporaryLogURL()
    try Data("{\"v\":1,\"seq\":57,\"ts\":\"2026-12-11T1".utf8).write(to: url)  // cut by a crash
    #expect(throws: LogWriterError.open(errno: EEXIST)) { try LogWriter(url: url) }
    #expect(try String(contentsOf: url, encoding: .utf8) == "{\"v\":1,\"seq\":57,\"ts\":\"2026-12-11T1")
}

@Test func appendAfterCloseThrows() async throws {
    let writer = try LogWriter(url: try temporaryLogURL())
    await writer.close()
    await #expect(throws: LogWriterError.closed) { try await writer.append(.recordingPaused) }
}

@Test func concurrentAppendsGetDistinctSeqs() async throws {
    let url = try temporaryLogURL()
    let writer = try LogWriter(url: url)
    try await withThrowingTaskGroup { group in
        for _ in 0..<200 {
            group.addTask { try await writer.append(.recordingPaused) }
        }
        try await group.waitForAll()
    }
    let seqs = try lines(of: url).dropLast().compactMap { try LogLine.decode($0)?.seq }
    #expect(seqs == Array(1...200))
}

@Test func appendKeepsTheTimeItIsGiven() async throws {
    let writer = try LogWriter(url: try temporaryLogURL(), now: { Date(timeIntervalSince1970: 0) })
    let given = Date(timeIntervalSince1970: 1_792_161_278.120)
    #expect(try await writer.append(.recordingPaused, at: given).time == given)
    #expect(try await writer.append(.recordingResumed).time == Date(timeIntervalSince1970: 0))
}

// MARK: - Batched fsync

/// Counts the calls to `fsync` instead of making them.
private final class SyncCounter: Sendable {
    private let calls = Mutex(0)
    var count: Int { calls.withLock { $0 } }

    func sync(_: Int32) -> Int32 {
        calls.withLock { $0 += 1 }
        return 0
    }

    /// Waits for the `count`-th sync, however late a busy machine runs the
    /// timer: a fixed sleep made these tests fail on CI when it ran late.
    func waitFor(_ count: Int) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while self.count < count {
            try #require(ContinuousClock.now < deadline, "sync number \(count) never came")
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

private func writer(
    at url: URL, counting counter: SyncCounter, every interval: Duration = .milliseconds(200)
) throws -> LogWriter {
    try LogWriter(url: url, now: { Date() }, timeZone: .current, syncInterval: interval, sync: counter.sync)
}

// Keep the entire batch in one actor turn. The scheduled sync cannot
// reenter LogWriter until the last assertion, even on a slow runner.
private func appendBatch(to writer: isolated LogWriter, counting counter: SyncCounter) throws {
    for _ in 0..<50 { try writer.append(.recordingPaused) }
    #expect(counter.count == 0)
}

@Test func manyAppendsWithinTheIntervalShareOneSync() async throws {
    let counter = SyncCounter()
    let writer = try writer(at: try temporaryLogURL(), counting: counter, every: .zero)
    try await appendBatch(to: writer, counting: counter)

    try await counter.waitFor(1)
    await writer.close()  // nothing pending: closing adds no sync
    #expect(counter.count == 1)
}

@Test func anAppendAfterTheSyncSchedulesAnother() async throws {
    let counter = SyncCounter()
    let writer = try writer(at: try temporaryLogURL(), counting: counter)
    try await writer.append(.recordingPaused)
    try await counter.waitFor(1)
    try await writer.append(.recordingResumed)
    try await counter.waitFor(2)
    #expect(counter.count == 2)
}

@Test func closeSyncsWhatIsPendingAndTheTimerThenDoesNothing() async throws {
    let counter = SyncCounter()
    let writer = try writer(at: try temporaryLogURL(), counting: counter)
    try await writer.append(.recordingPaused)
    await writer.close()
    #expect(counter.count == 1)

    try await Task.sleep(for: .milliseconds(400))
    #expect(counter.count == 1)
}

@Test func closeWithNothingWrittenDoesNotSync() async throws {
    let counter = SyncCounter()
    let writer = try writer(at: try temporaryLogURL(), counting: counter)
    await writer.close()
    #expect(counter.count == 0)
}
