import XCTest
import ImageDecodeNative
import IOSurface
import libwebp
@testable import ImageDecodeXPC
@testable import ImageDecodeServer

private final class WebPAvailabilityService: NSObject, NSXPCListenerDelegate, ImageDecodeServiceXPC {
    private let lock = NSLock()
    private var connections: [NSXPCConnection] = []
    private var replies: [(IOSurface?, Data?, NSDictionary?) -> Void] = []
    var onRequest: (() -> Void)?
    var onDisconnect: (() -> Void)?

    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func setVisibleConsumer(_ visible: Bool) {}
    func memory(reply: @escaping (UInt64) -> Void) { reply(0) }
    func loadedFrameworks(reply: @escaping ([String], [String]) -> Void) { reply([], []) }
    func attachBoard(_ board: IOSurface) {}

    func decode(_ data: Data, options: NSDictionary, slot: Int32, reply: @escaping (IOSurface?, Data?, NSDictionary?) -> Void) {
        lock.lock()
        replies.append(reply)
        lock.unlock()
        onRequest?()
    }

    func releaseReplies(admitted: Int) {
        lock.lock()
        let replies = self.replies
        self.replies.removeAll()
        lock.unlock()
        for (index, reply) in replies.enumerated() {
            if index < admitted {
                reply(nil, nil, ["width": 32, "height": 32, "count": 2, "orientation": 1, "properties": [:]])
            } else {
                reply(nil, nil, ["status": "busy"])
            }
        }
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = ImageDecodeLimits.interface()
        connection.exportedObject = ImageDecodeServiceTransport(self)
        connection.invalidationHandler = { [weak self] in self?.onDisconnect?() }
        lock.lock()
        connections.append(connection)
        lock.unlock()
        connection.resume()
        return true
    }

    func close() {
        lock.lock()
        let connections = self.connections
        self.connections.removeAll()
        replies.removeAll()
        lock.unlock()
        connections.forEach { $0.invalidate() }
    }
}

final class WebPSessionAvailabilityTests: XCTestCase {
    private func fixture(_ body: (ImageDecodeClient, WebPAvailabilityService) -> Void) {
        let service = WebPAvailabilityService()
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        let client = ImageDecodeClient(cachesResults: false) { NSXPCConnection(listenerEndpoint: endpoint) }
        client.makeBoard = { nil }
        defer { service.close(); listener.invalidate() }
        body(client, service)
    }

    func testTwentyFourWebPPreparationsYieldThreeInitializationWorkersAndReturnBusy() {
        fixture { client, service in
            let requests = expectation(description: "all WebP probes sent")
            requests.expectedFulfillmentCount = 24
            service.onRequest = { requests.fulfill() }
            let completed = expectation(description: "all WebP probes return")
            completed.expectedFulfillmentCount = 24
            let unrelated = expectation(description: "TGS and WebM initialization workers remain available")
            unrelated.expectedFulfillmentCount = 2
            let workers = OperationQueue()
            workers.maxConcurrentOperationCount = 3
            let lock = NSLock()
            var tasks: [ImageDecodeTask] = []
            var ready = 0
            var busy = 0
            for index in 0 ..< 24 {
                workers.addOperation {
                    let task = RemoteWebPImageDecoder.prepare(data: Data([UInt8(index)]), scale: 1, client: client) { result in
                        lock.lock()
                        switch result {
                        case .ready: ready += 1
                        case .busy: busy += 1
                        default: XCTFail("Expected admission or retryable busy")
                        }
                        lock.unlock()
                        completed.fulfill()
                    }
                    lock.lock()
                    tasks.append(task)
                    lock.unlock()
                }
            }
            for _ in 0 ..< 2 { workers.addOperation { unrelated.fulfill() } }
            wait(for: [unrelated, requests], timeout: 1)
            service.releaseReplies(admitted: 16)
            wait(for: [completed], timeout: 1)
            XCTAssertEqual(ready, 16)
            XCTAssertEqual(busy, 8)
            withExtendedLifetime(tasks) {}
        }
    }

    func testCancelledPreparationCompletesOnceAndLateReplyCannotPublishDecoder() {
        fixture { client, service in
            let sent = expectation(description: "probe sent")
            service.onRequest = { sent.fulfill() }
            let cancelled = expectation(description: "cancelled probe")
            let task = RemoteWebPImageDecoder.prepare(data: Data([1]), scale: 1, client: client) { result in
                if case .unavailable = result {} else { XCTFail("Cancelled preparation published a result") }
                cancelled.fulfill()
            }
            wait(for: [sent], timeout: 1)
            task.cancel()
            wait(for: [cancelled], timeout: 1)
            service.releaseReplies(admitted: 1)
            withExtendedLifetime(task) {}
        }
    }

    func testUnansweredPreparationHasBoundedRetryableCompletion() {
        fixture { client, _ in
            let completed = expectation(description: "bounded probe")
            let start = ProcessInfo.processInfo.systemUptime
            let task = RemoteWebPImageDecoder.prepare(data: Data([1]), scale: 1, client: client, timeout: 0.1) { result in
                if case .busy = result {} else { XCTFail("Expected retryable busy after deadline") }
                completed.fulfill()
            }
            wait(for: [completed], timeout: 1)
            XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 0.8)
            XCTAssertFalse(client.isPayloadPoisoned(Data([1])))
            withExtendedLifetime(task) {}
        }
    }

    func testTimedOutPreparationRetainsAttributionUntilServiceLoss() {
        fixture { client, service in
            let markerLock = NSLock()
            var culprit = false
            client.readBoard = { _, _ in markerLock.lock(); defer { markerLock.unlock() }; return culprit ? 2 : 0 }
            let sent = expectation(description: "probe sent")
            service.onRequest = { sent.fulfill() }
            let timedOut = expectation(description: "probe deadline")
            let task = RemoteWebPImageDecoder.prepare(data: Data([31]), scale: 1, client: client, timeout: 0.05) { result in
                if case .busy = result {} else { XCTFail("Expected retryable deadline") }
                timedOut.fulfill()
            }
            wait(for: [sent, timedOut], timeout: 1)
            let attributed = expectation(description: "watchdog marker observed after caller timeout")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                markerLock.lock()
                culprit = true
                markerLock.unlock()
                service.close()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    XCTAssertTrue(client.isPayloadPoisoned(Data([31])))
                    XCTAssertFalse(client.isPayloadPoisoned(Data([32])))
                    attributed.fulfill()
                }
            }
            wait(for: [attributed], timeout: 1)
            withExtendedLifetime(task) {}
        }
    }

    func testCancelledDedicatedClientLivesUntilLateReplyThenReleases() {
        fixture { client, service in
            var dedicated: ImageDecodeClient? = client.uncached()
            weak var retained = dedicated
            let sent = expectation(description: "probe sent")
            service.onRequest = { sent.fulfill() }
            let completed = expectation(description: "caller cancelled")
            let task = dedicated!.decodeWithStatus(Data([33]), options: ImageDecodeOptions(probeOnly: true)) { outcome in
                if case .unavailable = outcome {} else { XCTFail("Expected cancellation") }
                completed.fulfill()
            }
            wait(for: [sent], timeout: 1)
            task.cancel()
            wait(for: [completed], timeout: 1)
            dedicated = nil
            XCTAssertNotNil(retained)
            XCTAssertEqual(retained?.admittedRequestCount, 0)
            let disconnected = expectation(description: "client released after late reply")
            service.onDisconnect = { disconnected.fulfill() }
            service.releaseReplies(admitted: 1)
            wait(for: [disconnected], timeout: 1)
            XCTAssertNil(retained)
            XCTAssertFalse(client.isPayloadPoisoned(Data([33])))
            withExtendedLifetime(task) {}
        }
    }

    private func webP(animated: Bool) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo))
        context.setFillColor(CGColor(red: 0.9, green: 0.7, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let frame = try XCTUnwrap(convertToWebP(try XCTUnwrap(context.makeImage()), 90))
        if !animated { return frame }
        func little(_ value: Int, bytes: Int) -> Data { Data((0 ..< bytes).map { UInt8((value >> ($0 * 8)) & 255) }) }
        func chunk(_ name: String, _ data: Data) -> Data { Data(name.utf8) + little(data.count, bytes: 4) + data + (data.count % 2 == 0 ? Data() : Data([0])) }
        var body = Data("WEBP".utf8)
        body += chunk("VP8X", Data([2, 0, 0, 0]) + little(31, bytes: 3) + little(31, bytes: 3))
        body += chunk("ANIM", Data(repeating: 0, count: 6))
        for _ in 0 ..< 2 {
            let header = Data(repeating: 0, count: 6) + little(31, bytes: 3) + little(31, bytes: 3) + little(20, bytes: 3) + Data([2])
            body += chunk("ANMF", header + frame.dropFirst(12))
        }
        return Data("RIFF".utf8) + little(body.count, bytes: 4) + body
    }

    func testStaticDecoderKeepsTheFrameAndReleasesItsAnimationBuffers() throws {
        let decoder = try XCTUnwrap(ImageDecodeWebP(data: webP(animated: false)))
        let metadataBytes = decoder.nativeAllocationBytes
        let first = try XCTUnwrap(decoder.createFrame(at: 0))
        let second = try XCTUnwrap(decoder.createFrame(at: 0))
        XCTAssertEqual(decoder.nativeAllocationBytes, metadataBytes)
        XCTAssertEqual(decoder.decodedFrameCount, 1)
        XCTAssertNil(decoder.createFrame(at: 1))
        XCTAssertEqual(try XCTUnwrap(first.dataProvider?.data as Data?), try XCTUnwrap(second.dataProvider?.data as Data?))
    }

    private func options() throws -> DecodeOptions {
        var options = ImageDecodeOptions(maxPixelSize: 32, probeOnly: true, format: .webP)
        options.webPSession = true
        return try XCTUnwrap(DecodeOptions(options.dictionary))
    }

    func testStaticSessionsEvictLeastRecentlyUsedWithoutWaitingForExpiry() throws {
        let data = try webP(animated: false)
        let options = try options()
        var now: TimeInterval = 0
        let sessions = (0 ..< 16).map { _ in ImageDecodeEngine.SourceSession(clock: { now }) }
        for session in sessions {
            XCTAssertEqual(ImageDecodeEngine.decode(data, options: options, session: session)?.2["count"] as? Int, 1)
            now += 0.01
        }
        XCTAssertNotNil(ImageDecodeEngine.decode(data, options: options, session: sessions[0]))
        let next = ImageDecodeEngine.SourceSession(clock: { now })
        XCTAssertEqual(ImageDecodeEngine.decode(data, options: options, session: next)?.2["count"] as? Int, 1)
        XCTAssertNotNil(ImageDecodeEngine.decode(data, options: options, session: sessions[0]))
        XCTAssertEqual(sessions[0].creationCount, 1)
        XCTAssertNotNil(ImageDecodeEngine.decode(data, options: options, session: sessions[1]))
        XCTAssertEqual(sessions[1].creationCount, 2)
        withExtendedLifetime(sessions) {}
    }

    func testIdleAnimatedSessionsYieldToNewSessionsButRecentPlaybackIsRetained() throws {
        let data = try webP(animated: true)
        let options = try options()
        var now: TimeInterval = 0
        let sessions = (0 ..< 16).map { _ in ImageDecodeEngine.SourceSession(clock: { now }) }
        for session in sessions { XCTAssertNotNil(ImageDecodeEngine.decode(data, options: options, session: session)) }
        let next = ImageDecodeEngine.SourceSession(clock: { now })
        XCTAssertEqual(ImageDecodeEngine.decode(data, options: options, session: next)?.2["status"] as? String, "busy")
        now = 1.1
        XCTAssertNotNil(ImageDecodeEngine.decode(data, options: options, session: sessions[0]))
        XCTAssertEqual(ImageDecodeEngine.decode(data, options: options, session: next)?.2["count"] as? Int, 2)
        XCTAssertNotNil(ImageDecodeEngine.decode(data, options: options, session: sessions[0]))
        XCTAssertEqual(sessions[0].creationCount, 1)
        withExtendedLifetime(sessions) {}
    }
}
