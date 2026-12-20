import Foundation
import Testing
@testable import TerminalKit

@Test func stalledRecorderKeepsOnlyTheOrderedPrefix() async {
    let output = TerminalOutput()
    let block = [UInt8](repeating: 65, count: 128 * 1024)
    for _ in 0..<512 { output.send(block) }
    #expect(output.pendingBytes == 4 * 1024 * 1024)
    #expect(output.overflowed)
    output.send([99])
    output.finish()
    var count = 0
    await output.consume { input in
        if case .bytes(let bytes, _) = input {
            #expect(bytes == block)
            count += bytes.count
        }
    }
    #expect(count == 4 * 1024 * 1024)
    #expect(output.pendingBytes == 0)
}

@Test func tinyPacketsAndTimerTicksAreBoundedSeparately() async {
    let output = TerminalOutput(limit: 100, packetLimit: 2)
    output.send([1])
    for _ in 0..<500 { output.tick() }
    output.send([2])
    #expect(!output.overflowed)
    output.send([3])
    #expect(output.overflowed)
    var values = [UInt8]()
    await output.consume { input in
        switch input {
        case .bytes(let bytes, _): values += bytes
        case .action: Issue.record("Unexpected action")
        case .tick: values.append(0)
        }
    }
    #expect(values == [1, 0, 2])
}

@Test func drainingMakesRoomForMoreData() async {
    let output = TerminalOutput(limit: 4)
    output.send([1, 2])
    output.send([3, 4])
    var values = [UInt8]()
    await output.consume { input in
        guard case .bytes(let bytes, _) = input else { return }
        values += bytes
        if values.count == 4 {
            output.send([5, 6])
            output.finish()
        }
    }
    #expect(!output.overflowed)
    #expect(values == [1, 2, 3, 4, 5, 6])
}

@Test func rejectedEvidenceDoesNotStopRecordingAndPauseIsOrdered() async {
    let output = TerminalOutput(limit: 4, packetLimit: 4)
    output.send([1])
    #expect(!output.enqueue(.evidence("large")))
    #expect(output.enqueue(.pause(true)))
    output.send([2])
    #expect(output.enqueue(.pause(false)))
    output.finish()
    #expect(!output.enqueue(.pause(true)))
    var order = [Int]()
    await output.consume { input in
        switch input {
        case .bytes(let bytes, _): order.append(Int(bytes[0]))
        case .action(.pause(let paused), _): order.append(paused ? 3 : 4)
        default: break
        }
    }
    #expect(order == [1, 3, 2, 4])
    #expect(!output.overflowed)
    #expect(output.pendingBytes == 0)
}
