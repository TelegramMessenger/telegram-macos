import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC

private final class RecognitionBootstrapService: NSObject, DocumentServiceXPC {
    final class Connection: NSXPCConnection {
        let service: RecognitionBootstrapService
        init(_ service: RecognitionBootstrapService) { self.service = service; super.init() }
        override func resume() {}
        override func invalidate() { invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { service }
    }

    let lock = NSLock()
    var ready: ((Bool) -> Void)?
    var connected: (() -> Void)?
    var recognized: (() -> Void)?

    func ping(reply: @escaping (Bool) -> Void) {
        lock.lock()
        ready = reply
        lock.unlock()
        connected?()
    }
    func allowRequests() {
        lock.lock()
        let reply = ready
        ready = nil
        lock.unlock()
        reply?(true)
    }
    func attachBoard(_ board: IOSurface) {}
    func cancel(_ request: Int64) {}
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { reply(nil, nil) }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { reply(nil) }
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) { reply(nil) }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { recognized?(); reply(DocumentWire.encode([DocumentRecognition]())) }
}

final class DocumentRecognitionBootstrapTests: XCTestCase {
    private func image() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        return try XCTUnwrap(context.makeImage())
    }

    private func client(_ service: RecognitionBootstrapService, file: URL? = nil, seedPoison: Bool = true, hashed: @escaping (Int) -> Void) throws -> DocumentClient {
        #if DEBUG
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("recognition-bootstrap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let file = file ?? directory.appendingPathComponent("poison")
        if seedPoison {
            var policy = DocumentFailurePolicy(file: file)
            policy.record(Data(repeating: 1, count: 32))
        }
        let client = DocumentClient(poisonFile: file) { RecognitionBootstrapService.Connection(service) }
        client.requiresBoard = false
        client.testDidHashBytes = hashed
        client.testRecognizeWithoutSurface = { _, reply in service.recognized?(); reply(DocumentWire.encode([DocumentRecognition]())) }
        return client
        #else
        throw XCTSkip("Bootstrap instrumentation requires debug build")
        #endif
    }

    func testCanonicalPixelPreparationOverlapsStartupOffMainAndRunsOnce() throws {
        let service = RecognitionBootstrapService()
        let ping = expectation(description: "sandbox handshake outstanding")
        let prepared = expectation(description: "pixels prepared while helper starts")
        service.connected = { ping.fulfill() }
        let lock = NSLock()
        var chunks = 0
        let client = try client(service) { _ in
            XCTAssertFalse(Thread.isMainThread)
            lock.lock()
            chunks += 1
            lock.unlock()
            prepared.fulfill()
        }
        let completed = expectation(description: "recognition after sandbox confirmation")
        client.recognize(image: try image(), mode: .textAndQR) { value in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertNotNil(value)
            completed.fulfill()
        }
        wait(for: [ping, prepared], timeout: 0.3)
        service.allowRequests()
        wait(for: [completed], timeout: 2)
        lock.lock()
        let preparedChunks = chunks
        lock.unlock()
        XCTAssertEqual(preparedChunks, 1)
        XCTAssertEqual(client.admittedRequestCount, 0)
    }

    func testCancellationDuringOverlappedPreparationNeverDispatchesRecognition() throws {
        let service = RecognitionBootstrapService()
        let ping = expectation(description: "sandbox handshake outstanding")
        let prepared = expectation(description: "cancelable pixels prepared during startup")
        service.connected = { ping.fulfill() }
        let client = try client(service) { _ in prepared.fulfill() }
        let dispatched = expectation(description: "cancelled request dispatch")
        dispatched.isInverted = true
        service.recognized = { dispatched.fulfill() }
        let callback = expectation(description: "cancelled request callback")
        callback.isInverted = true
        let request = client.recognize(image: try image(), mode: .textAndQR) { _ in callback.fulfill() }
        wait(for: [ping, prepared], timeout: 0.3)
        request.cancel()
        service.allowRequests()
        wait(for: [dispatched, callback], timeout: 0.05)
        XCTAssertEqual(client.admittedRequestCount, 0)
    }

    func testPreparedImageSeesPoisonRecordedWhileSandboxHandshakeIsPending() throws {
        let service = RecognitionBootstrapService()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("recognition-shared-poison-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("poison")
        let ping = expectation(description: "sandbox handshake outstanding")
        service.connected = { ping.fulfill() }
        let lock = NSLock()
        var hashes = 0
        let client = try client(service, file: file, seedPoison: false) { _ in lock.lock(); hashes += 1; lock.unlock() }
        let input = try image()
        let completed = expectation(description: "newly attributed image rejected")
        let dispatched = expectation(description: "terminal image dispatch")
        dispatched.isInverted = true
        service.recognized = { dispatched.fulfill() }
        client.recognize(image: input, mode: .textAndQR) { value in XCTAssertNil(value); completed.fulfill() }
        wait(for: [ping], timeout: 2)
        let sentinel = client.importText(data: Data("queue barrier".utf8), format: .rtf) { _ in XCTFail("cancelled barrier callback") }
        sentinel.cancel()
        let drained = expectation(description: "queued submission follows pixel preparation")
        DispatchQueue.global().async {
            let deadline = Date().addingTimeInterval(2)
            while client.admittedRequestCount != 1 && Date() < deadline { Thread.sleep(forTimeInterval: 0.001) }
            XCTAssertEqual(client.admittedRequestCount, 1)
            drained.fulfill()
        }
        wait(for: [drained], timeout: 3)
        lock.lock()
        let earlyHashes = hashes
        lock.unlock()
        XCTAssertEqual(earlyHashes, 0)
        var otherPolicy = DocumentFailurePolicy(file: file)
        otherPolicy.record(try XCTUnwrap(DocumentClient.pixelDigest(image: input, prefix: "vision:8:8")))
        service.allowRequests()
        wait(for: [completed, dispatched], timeout: 0.1)
        XCTAssertEqual(client.admittedRequestCount, 0)
    }

    func testStartupTimeoutReleasesPreparedRequestAndIgnoresLatePing() throws {
        let service = RecognitionBootstrapService()
        let prepared = expectation(description: "request prepared before startup timeout")
        let client = try client(service) { _ in prepared.fulfill() }
        client.startupTimeout = 0.05
        client.backoff = 0.001
        let completed = expectation(description: "startup timeout placeholder")
        let dispatched = expectation(description: "timed out image dispatch")
        dispatched.isInverted = true
        service.recognized = { dispatched.fulfill() }
        weak var retainedImage: CGImage?
        try autoreleasepool {
            let input = try image()
            retainedImage = input
            client.recognize(image: input, mode: .textAndQR) { value in XCTAssertNil(value); completed.fulfill() }
        }
        wait(for: [prepared, completed], timeout: 2)
        XCTAssertEqual(client.admittedRequestCount, 0)
        XCTAssertNil(retainedImage)
        service.allowRequests()
        wait(for: [dispatched], timeout: 0.05)
    }


    func testBootstrapStagesOnlyFirstQueuedImageAndDispatchesEachOnce() throws {
        let service = RecognitionBootstrapService()
        let firstPrepared = expectation(description: "first image prepared while helper starts")
        let lock = NSLock()
        var hashes = 0
        var calls = 0
        let client = try client(service) { _ in
            lock.lock()
            hashes += 1
            let first = hashes == 1
            lock.unlock()
            if first { firstPrepared.fulfill() }
        }
        service.recognized = { lock.lock(); calls += 1; lock.unlock() }
        let completed = expectation(description: "both received images recognized")
        completed.expectedFulfillmentCount = 2
        client.recognize(image: try image(), mode: .textAndQR) { value in XCTAssertNotNil(value); completed.fulfill() }
        client.recognize(image: try image(), mode: .textAndQR) { value in XCTAssertNotNil(value); completed.fulfill() }
        wait(for: [firstPrepared], timeout: 2)
        let sentinel = client.importText(data: Data("queue barrier".utf8), format: .rtf) { _ in XCTFail("cancelled barrier callback") }
        sentinel.cancel()
        let drained = expectation(description: "all image submissions processed")
        DispatchQueue.global().async {
            let deadline = Date().addingTimeInterval(2)
            while client.admittedRequestCount != 2 && Date() < deadline { Thread.sleep(forTimeInterval: 0.001) }
            XCTAssertEqual(client.admittedRequestCount, 2)
            drained.fulfill()
        }
        wait(for: [drained], timeout: 3)
        lock.lock()
        let earlyHashes = hashes
        let earlyCalls = calls
        lock.unlock()
        XCTAssertEqual(earlyHashes, 1)
        XCTAssertEqual(earlyCalls, 0)
        service.allowRequests()
        wait(for: [completed], timeout: 2)
        lock.lock()
        let finalHashes = hashes
        let finalCalls = calls
        lock.unlock()
        XCTAssertEqual(finalHashes, 2)
        XCTAssertEqual(finalCalls, 2)
        XCTAssertEqual(client.admittedRequestCount, 0)
    }

}
