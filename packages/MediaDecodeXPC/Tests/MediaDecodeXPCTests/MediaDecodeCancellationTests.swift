import CoreMedia
import IOSurface
import XCTest
@testable import MediaDecodeXPC

final class MediaDecodeCancellationTests: XCTestCase {
    private func expectClosed<T>(_ result: Result<T, MediaDecodeError>) {
        guard case .failure(.closed) = result else { XCTFail("\(result)"); return }
    }

    func testCancellationBeforeAdmissionSendsNoWorkerRequest() throws {
        try withHostClient { host, client in
            host.holdOpens = true
            let request = MediaDecodeOpenCancellation()
            request.cancel()
            let cancelled = expectation(description: "cancelled")
            client.openCancellableLocalInput(StubMediaInput(data: Data([1])), size: 1, identity: "before", audio: true, cancellation: request) {
                self.expectClosed($0); cancelled.fulfill()
            }
            wait(for: [cancelled], timeout: 2)
            XCTAssertEqual(host.openSlots, [])
        }
    }

    func testCancellationRetainsTheBoardSlotUntilTheLateReplyCloses() throws {
        try withHostClient { host, client in
            host.holdOpens = true
            host.shouldReplyToRead = { _ in false }
            let first = MediaDecodeOpenCancellation()
            let admitted = expectation(description: "first admitted"), cancelled = expectation(description: "first cancelled")
            host.onOpenSubmitted = { admitted.fulfill() }
            client.openCancellableLocalInput(StubMediaInput(data: Data([1])), size: 1, identity: "first", audio: true, cancellation: first) {
                self.expectClosed($0); cancelled.fulfill()
            }
            wait(for: [admitted], timeout: 2)
            first.cancel()
            wait(for: [cancelled], timeout: 2)
            XCTAssertEqual(host.closedIDs, [])

            let submitted = expectation(description: "second submitted"), delivered = expectation(description: "second delivered")
            host.onOpenSubmitted = { submitted.fulfill() }
            let second = MediaDecodeOpenCancellation()
            var value: MediaDecodeStream?
            client.openCancellableLocalInput(StubMediaInput(data: Data([1])), size: 1, identity: "second", audio: true, cancellation: second) {
                value = try? $0.get(); delivered.fulfill()
            }
            wait(for: [submitted], timeout: 2)
            XCTAssertEqual(host.openSlots, [0, 1])
            host.releaseOpen(1)
            wait(for: [delivered], timeout: 2)
            let stream = try XCTUnwrap(value)

            let closedLate = expectation(description: "late stream closed")
            host.onClose = { closedLate.fulfill() }
            host.releaseOpen(0)
            wait(for: [closedLate], timeout: 2)
            XCTAssertEqual(host.closedIDs, [1])

            let reading = expectation(description: "read held"), readCancelled = expectation(description: "read cancelled"), closed = expectation(description: "closed")
            host.onRead = { reading.fulfill() }
            stream.read { self.expectClosed($0); readCancelled.fulfill() }
            wait(for: [reading], timeout: 2)
            host.onClose = { closed.fulfill() }
            second.cancel()
            wait(for: [readCancelled, closed], timeout: 2)
            XCTAssertEqual(host.closedIDs, [1, 2])
        }
    }

    func testRemoteInputsKeepUnboundedOpenWhileLocalOpenHasBoundedDeadline() throws {
        try withHostClient { host, client in
            host.holdOpens = true; client.timeout = 0.1
            let admitted = expectation(description: "admitted"), delivered = expectation(description: "delivered")
            host.onOpenSubmitted = { admitted.fulfill() }
            client.open(input: StubMediaInput(data: Data([1])), size: 1, identity: "normal-remote", audio: true) { result in
                guard case let .success(stream) = result else { XCTFail("\(result)"); delivered.fulfill(); return }
                stream.close(); delivered.fulfill()
            }
            wait(for: [admitted], timeout: 2)
            waitBriefly(0.25)
            host.releaseOpen(0)
            wait(for: [delivered], timeout: 2)
        }
        try withHostClient { host, client in
            host.holdOpens = true; client.timeout = 0.25
            let disposed = expectation(description: "local open timed out")
            client.openCancellableLocalInput(StubMediaInput(data: Data([1])), size: 1, identity: "unresponsive", audio: true, cancellation: .init()) { result in
                if case .failure(.interrupted) = result {} else { XCTFail("\(result)") }
                disposed.fulfill()
            }
            wait(for: [disposed], timeout: 2)
            XCTAssertEqual(host.openSlots, [0])
        }
    }

    func testCompletedConnectStandbyAndCloseCancelTheirTimeoutTimers() throws {
        try withHostClient { host, client in
            host.holdOpens = true
            let standbyQueue = DispatchQueue(label: "test.mediadecode.standby")
            let standby = MediaDecodeStandby(queue: standbyQueue, makeConnection: host.makeConnection)
            let standbyReady = expectation(description: "standby ready")
            standbyQueue.async { standby.prepare(timeout: 0.08) { XCTAssertTrue($0); standbyReady.fulfill() } }
            wait(for: [standbyReady], timeout: 2)
            client.timeout = 0.08
            let opened = expectation(description: "opened"), closed = expectation(description: "closed")
            host.onOpenSubmitted = { host.releaseOpen(0) }
            host.onClose = { closed.fulfill() }
            client.open(input: StubMediaInput(data: Data([1])), size: 1, identity: "timer-cancel", audio: true) { result in
                guard case let .success(stream) = result else { XCTFail("\(result)"); opened.fulfill(); return }
                stream.close(); opened.fulfill()
            }
            wait(for: [opened, closed], timeout: 2)
            waitBriefly(0.16)
            XCTAssertEqual(standbyQueue.sync { standby.timeoutWakeups }, 0)
            XCTAssertEqual(client.syncState { client.connectTimeoutWakeups }, 0)
            XCTAssertEqual(client.syncState { client.closeTimeoutWakeups }, 0)
        }
    }

    func testCancelledFirstFrameDuringConnectSkipsRemoteRPC() throws {
        try withHostClient { host, client in
            let pingArrived = expectation(description: "ping arrived")
            var replyPing: ((Bool) -> Void)?, firstFrameCalls = 0
            host.pingReply = { replyPing = $0; pingArrived.fulfill() }
            host.firstFrameReply = { _, _, reply in firstFrameCalls += 1; reply(-1, nil) }
            let request = client.firstFrame(input: StubMediaInput(data: Data([1])), size: 1, identity: "cancel-during-connect", maximumSize: CGSize(width: 64, height: 64)) { _ in
                XCTFail("cancelled request should not deliver completion")
            }
            wait(for: [pingArrived], timeout: 2)
            request.cancel()
            replyPing?(true)
            waitBriefly(0.1)
            XCTAssertEqual(firstFrameCalls, 0)
        }
    }

    func testRequestCancellationCompletionAndOwnerRelease() {
        let pre = MediaDecodeRequest()
        pre.cancel()
        var preCalls = 0
        pre.onCancel { preCalls += 1 }; pre.cancel()
        XCTAssertEqual(preCalls, 1); XCTAssertTrue(pre.isCancelled)

        let finished = MediaDecodeRequest()
        var finishCalls = 0
        finished.onCancel { finishCalls += 1 }; finished.finish(); finished.cancel()
        XCTAssertEqual(finishCalls, 0)

        let owned = MediaDecodeRequest()
        var owner: NSObject? = NSObject()
        weak var weakOwner = owner
        owned.onCancel { [owner] in _ = owner }
        owner = nil
        XCTAssertNotNil(weakOwner)
        owned.cancel()
        XCTAssertNil(weakOwner)
    }

    func testInputRecoveryCancelsLostReadsAcceptsNextGenerationAndSkipsReadOnly() {
        let first = RecoverableInput(), second = RecoverableInput()
        var cancelled = 0
        first.read(0, count: 4) { XCTAssertNil($0); cancelled += 1 }
        second.read(0, count: 4) { XCTAssertNil($0); cancelled += 1 }
        MediaDecodeInputRecovery.cancelPendingReads([first, first, second])
        XCTAssertEqual(first.resets, 1); XCTAssertEqual(second.resets, 1); XCTAssertEqual(cancelled, 2)
        XCTAssertTrue(first.pending.isEmpty && second.pending.isEmpty)
        var next: Data?
        first.read(4, count: 4) { next = $0 }
        first.reply(Data([1, 2, 3, 4]))
        XCTAssertEqual(next, Data([1, 2, 3, 4]))
        let readOnly = StubMediaInput(data: Data([1]))
        MediaDecodeInputRecovery.cancelPendingReads([readOnly, readOnly])
        var data: Data?
        readOnly.read(0, count: 1) { data = $0 }
        XCTAssertEqual(data, Data([1]))
    }
}

private final class RecoverableInput: NSObject, MediaDecodeInputXPC, MediaDecodeInputLifecycle {
    var pending: [(Data?) -> Void] = []
    var resets = 0
    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) { pending.append(reply) }
    func cancelPendingReads() { resets += 1; let cbs = pending; pending.removeAll(); cbs.forEach { $0(nil) } }
    func reply(_ data: Data) { pending.removeFirst()(data) }
}
