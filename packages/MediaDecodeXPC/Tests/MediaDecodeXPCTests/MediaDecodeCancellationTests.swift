import CoreMedia
import IOSurface
import XCTest
@testable import MediaDecodeXPC

private final class MockInput: NSObject, MediaDecodeInputXPC {
    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) { reply(Data([1])) }
}

private final class ControlledWorker: NSObject, NSXPCListenerDelegate, MediaDecodeServiceXPC {
    let listener = NSXPCListener.anonymous()
    private let lock = NSLock()
    private var connections: [NSXPCConnection] = []
    private var pending: [(slot: Int32, ready: () -> Void)] = []
    private var closed: [Int64] = []
    var onRead: (() -> Void)?
    var onOpen: (() -> Void)?
    var onClose: (() -> Void)?

    override init() {
        super.init()
        listener.delegate = self
        listener.resume()
    }

    var slots: [Int32] {
        lock.lock()
        defer { lock.unlock() }
        return pending.map(\.slot)
    }

    var closedIDs: [Int64] {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }

    func releaseOpen(_ index: Int) {
        lock.lock()
        let release = pending[index].ready
        lock.unlock()
        release()
    }

    func disconnect() {
        lock.lock()
        let current = connections
        connections.removeAll()
        lock.unlock()
        current.forEach { $0.invalidate() }
        listener.invalidate()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = MediaDecodeLimits.interface()
        connection.exportedObject = self
        lock.lock()
        connections.append(connection)
        lock.unlock()
        connection.resume()
        return true
    }

    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func open(_ file: FileHandle, board: IOSurface, slot: Int32, audio: Bool, hardware: Bool, ignoreEditList: Bool, ring: IOSurface?, reply: @escaping (Int64, IOSurface?, Data?) -> Void) { reply(0, nil, nil) }
    func openInput(_ input: MediaDecodeInputXPC, size: Int64, board: IOSurface, slot: Int32, audio: Bool, hardware: Bool, ignoreEditList: Bool, ring: IOSurface?, reply: @escaping (Int64, IOSurface?, Data?) -> Void) {
        lock.lock()
        let id = Int64(pending.count + 1)
        pending.append((slot, {
            XCTAssertTrue(MediaDecodeLimits.writeMetadata([0, 0, 16_000, 1, 3, 1, 0, Int64(bitPattern: Double(1).bitPattern)], board: board, slot: slot))
            reply(id, nil, nil)
        }))
        lock.unlock()
        onOpen?()
    }
    func openAsset(_ file: FileHandle, board: IOSurface, slot: Int32, audio: Bool, options: Data, fileExtension: String, ring: IOSurface?, reply: @escaping (Int64) -> Void) { reply(0) }
    func read(_ id: Int64, reply: @escaping (Int32, IOSurface?) -> Void) { onRead?() }
    func releaseFrame(_ id: Int64, frame: Int64) {}
    func seek(_ id: Int64, value: Int64, timescale: Int32, reply: @escaping (Bool) -> Void) { reply(false) }
    func close(_ id: Int64, reply: @escaping () -> Void) {
        lock.lock()
        closed.append(id)
        lock.unlock()
        reply()
        onClose?()
    }
    func timing(_ file: FileHandle, board: IOSurface, slot: Int32, fragment: Bool, reply: @escaping (Bool) -> Void) { reply(false) }
    func metadata(_ file: FileHandle, board: IOSurface, slot: Int32, fileExtension: String, reply: @escaping (Bool, String?, String?, IOSurface?) -> Void) { reply(false, nil, nil, nil) }
    func firstFrame(_ input: MediaDecodeInputXPC, size: Int64, board: IOSurface, slot: Int32, width: Int32, height: Int32, reply: @escaping (Int32, IOSurface?) -> Void) { reply(-1, nil) }
    func thumbnail(_ file: FileHandle, board: IOSurface, slot: Int32, maximumSide: Int32, reply: @escaping (IOSurface?) -> Void) { reply(nil) }
}

final class MediaDecodeCancellationTests: XCTestCase {
    private func expectClosed<T>(_ result: Result<T, MediaDecodeError>) {
        guard case .failure(.closed) = result else { XCTFail("\(result)"); return }
    }

    func testCancellationBeforeAdmissionSendsNoWorkerRequest() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface unavailable") }
        let worker = ControlledWorker()
        defer { worker.disconnect() }
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: worker.listener.endpoint) })
        let request = MediaDecodeOpenCancellation()
        request.cancel()
        let cancelled = expectation(description: "completion without admission")
        client.openCancellableLocalInput(MockInput(), size: 1, identity: "before", audio: true, cancellation: request) { result in
            self.expectClosed(result)
            cancelled.fulfill()
        }
        wait(for: [cancelled], timeout: 2)
        XCTAssertEqual(worker.slots, [])
    }

    func testCancellationRetainsTheBoardSlotUntilTheLateReplyCloses() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface unavailable") }
        let worker = ControlledWorker()
        defer { worker.disconnect() }
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: worker.listener.endpoint) })
        let first = MediaDecodeOpenCancellation()
        let admitted = expectation(description: "first remote open submitted")
        worker.onOpen = { admitted.fulfill() }
        let cancelled = expectation(description: "cancelled without awaiting worker")
        client.openCancellableLocalInput(MockInput(), size: 1, identity: "first", audio: true, cancellation: first) { result in
            self.expectClosed(result)
            cancelled.fulfill()
        }
        wait(for: [admitted], timeout: 2)
        first.cancel()
        wait(for: [cancelled], timeout: 2)
        XCTAssertEqual(worker.closedIDs, [])

        let submitted = expectation(description: "second open uses another slot")
        worker.onOpen = { submitted.fulfill() }
        let second = MediaDecodeOpenCancellation()
        let delivered = expectation(description: "second open succeeds")
        var value: MediaDecodeStream?
        client.openCancellableLocalInput(MockInput(), size: 1, identity: "second", audio: true, cancellation: second) { result in
            value = try? result.get()
            delivered.fulfill()
        }
        wait(for: [submitted], timeout: 2)
        XCTAssertEqual(worker.slots, [0, 1])
        worker.releaseOpen(1)
        wait(for: [delivered], timeout: 2)
        let stream = try XCTUnwrap(value)

        let closedLate = expectation(description: "the late worker stream is closed")
        worker.onClose = { closedLate.fulfill() }
        worker.releaseOpen(0)
        wait(for: [closedLate], timeout: 2)
        XCTAssertEqual(worker.closedIDs, [1])

        let reading = expectation(description: "stream read is held")
        worker.onRead = { reading.fulfill() }
        let readCancelled = expectation(description: "cancelled stream read completes")
        stream.read { result in self.expectClosed(result); readCancelled.fulfill() }
        wait(for: [reading], timeout: 2)
        let closed = expectation(description: "cancel after delivery closes the stream")
        worker.onClose = { closed.fulfill() }
        second.cancel()
        wait(for: [readCancelled, closed], timeout: 2)
        XCTAssertEqual(worker.closedIDs, [1, 2])
    }

    func testExistingRemoteInputsKeepTheUnboundedOpenPolicy() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface unavailable") }
        let worker = ControlledWorker()
        defer { worker.disconnect() }
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: worker.listener.endpoint) })
        client.timeout = 0.1
        let admitted = expectation(description: "existing open is submitted")
        worker.onOpen = { admitted.fulfill() }
        let delivered = expectation(description: "existing remote open succeeds")
        client.open(input: MockInput(), size: 1, identity: "normal-remote", audio: true) { result in
            guard case let .success(stream) = result else { XCTFail("\(result)"); delivered.fulfill(); return }
            stream.close()
            delivered.fulfill()
        }
        wait(for: [admitted], timeout: 2)
        let pastDeadline = expectation(description: "more than two scoped timeouts passed")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.25) { pastDeadline.fulfill() }
        wait(for: [pastDeadline], timeout: 2)
        worker.releaseOpen(0)
        wait(for: [delivered], timeout: 2)
    }

    func testLocalOpenHasABoundedDeadlineBeforeFirstFrame() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface unavailable") }
        let worker = ControlledWorker()
        defer { worker.disconnect() }
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: worker.listener.endpoint) })
        client.timeout = 0.25
        let disposed = expectation(description: "local open is bounded even when worker never replies")
        client.openCancellableLocalInput(MockInput(), size: 1, identity: "unresponsive", audio: true, cancellation: .init()) { result in
            if case .failure(.interrupted) = result {} else { XCTFail("\(result)") }
            disposed.fulfill()
        }
        wait(for: [disposed], timeout: 2)
        XCTAssertEqual(worker.slots, [0])
    }
}
