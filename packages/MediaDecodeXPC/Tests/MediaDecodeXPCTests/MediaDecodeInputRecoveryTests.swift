import XCTest
@testable import MediaDecodeXPC

final class MediaDecodeInputRecoveryTests: XCTestCase {
    func testSharedProviderCancelsLostGenerationReadsOnce() {
        let first = RecoverableInput()
        let second = RecoverableInput()
        var cancelled = 0
        first.read(0, count: 4) { XCTAssertNil($0); cancelled += 1 }
        second.read(0, count: 4) { XCTAssertNil($0); cancelled += 1 }
        MediaDecodeInputRecovery.cancelPendingReads([first, first, second])
        XCTAssertEqual(first.resets, 1)
        XCTAssertEqual(second.resets, 1)
        XCTAssertEqual(cancelled, 2)
        XCTAssertEqual(first.pending.count, 0)
        XCTAssertEqual(second.pending.count, 0)
    }

    func testProviderAcceptsReadsInNextGeneration() {
        let input = RecoverableInput()
        var cancelled = 0
        input.read(0, count: 4) { XCTAssertNil($0); cancelled += 1 }
        MediaDecodeInputRecovery.cancelPendingReads([input])
        var next: Data?
        input.read(4, count: 4) { next = $0 }
        input.reply(Data([1, 2, 3, 4]))
        XCTAssertEqual(cancelled, 1)
        XCTAssertEqual(next, Data([1, 2, 3, 4]))
    }

    func testReadOnlyInputsNeedNoRecoveryLifecycle() {
        let input = ReadOnlyInput()
        MediaDecodeInputRecovery.cancelPendingReads([input, input])
        var data: Data?
        input.read(0, count: 1) { data = $0 }
        XCTAssertEqual(data, Data([1]))
    }
}

private final class RecoverableInput: NSObject, MediaDecodeInputXPC, MediaDecodeInputLifecycle {
    var pending: [(Data?) -> Void] = []
    var resets = 0
    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) { pending.append(reply) }
    func cancelPendingReads() {
        resets += 1
        let callbacks = pending
        pending.removeAll()
        callbacks.forEach { $0(nil) }
    }
    func reply(_ data: Data) {
        let callback = pending.removeFirst()
        callback(data)
    }
}

private final class ReadOnlyInput: NSObject, MediaDecodeInputXPC {
    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) { reply(Data([1])) }
}
