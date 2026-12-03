import XCTest
import IOSurface
@testable import ImageDecodeXPC

private final class LifecycleService: NSObject, NSXPCListenerDelegate, ImageDecodeServiceXPC {
    enum Behavior {
        case busy(Int)
        case delayed(TimeInterval)
        case disconnect(Int)
        case silent
        case noHandshake
        case refusedSandbox
        case staggered
        case poisonFrame(Int)
        case poisonConversion
        case disconnectEach(Int)
        case disconnectTogether(Int)
        case invalid
    }

    let behavior: Behavior
    var attributeSlot: ((Int32) -> Void)?
    var onDelayed: (() -> Void)?
    private let lock = NSLock()
    private var connections: [NSXPCConnection] = []
    private var calls = 0
    private var delayedReply: (() -> Void)?
    private var pings = 0
    private var slots: [Int32] = []
    private var inputs: [UInt8] = []
    private var visibility: [Bool] = []
    private var reconnectTimes: [TimeInterval] = []
    private var connectionPings: [ObjectIdentifier: Int] = [:]

    init(_ behavior: Behavior) { self.behavior = behavior }

    var callCount: Int { lock.lock(); defer { lock.unlock() }; return calls }
    var pingCount: Int { lock.lock(); defer { lock.unlock() }; return pings }
    var connectionCount: Int { lock.lock(); defer { lock.unlock() }; return connections.count }
    var visibleStates: [Bool] { lock.lock(); defer { lock.unlock() }; return visibility }
    var connectionTimes: [TimeInterval] { lock.lock(); defer { lock.unlock() }; return reconnectTimes }
    var usedSlots: [Int32] { lock.lock(); defer { lock.unlock() }; return slots }
    var receivedInputs: [UInt8] { lock.lock(); defer { lock.unlock() }; return inputs }

    func ping(reply: @escaping (Bool) -> Void) {
        lock.lock()
        pings += 1
        let id = ObjectIdentifier(NSXPCConnection.current()!)
        let count = (connectionPings[id] ?? 0) + 1
        connectionPings[id] = count
        lock.unlock()
        if case .noHandshake = behavior { return }
        if case .refusedSandbox = behavior { reply(false); return }
        if case .silent = behavior, count > 1 { return }
        reply(true)
    }

    func setVisibleConsumer(_ visible: Bool) {
        lock.lock()
        visibility.append(visible)
        lock.unlock()
    }

    func memory(reply: @escaping (UInt64) -> Void) { reply(0) }
    func loadedFrameworks(reply: @escaping ([String], [String]) -> Void) { reply([], []) }
    func attachBoard(_ board: IOSurface) {}

    func decode(_ data: Data, options: NSDictionary, slot: Int32, reply: @escaping (IOSurface?, Data?, NSDictionary?) -> Void) {
        lock.lock()
        calls += 1
        slots.append(slot)
        inputs.append(data.first ?? 0)
        let call = calls
        lock.unlock()
        switch behavior {
        case .poisonConversion where (options["probe"] as? Bool) != true:
            attributeSlot?(slot)
            NSXPCConnection.current()?.invalidate()
        case let .poisonFrame(frame) where (options["index"] as? NSNumber)?.intValue == frame:
            attributeSlot?(slot)
            NSXPCConnection.current()?.invalidate()
        case .invalid:
            reply(nil, nil, nil)
        case let .busy(count) where call <= count:
            reply(nil, nil, ["status": "busy"])
        case let .disconnectTogether(count) where call <= count:
            if call == count { close() }
        case let .disconnectEach(count) where call <= count:
            NSXPCConnection.current()?.invalidate()
        case let .disconnect(count) where call <= count:
            if call == count { NSXPCConnection.current()?.invalidate() }
        case .silent:
            break
        default:
            let send = {
                let count: Int
                if case .poisonFrame = self.behavior { count = 3 } else { count = 1 }
                let pixels = (options["probe"] as? NSNumber)?.boolValue == true ? nil : Data([0, 0, 0, 255])
                var metadata: [String: Any] = ["width": 1, "height": 1, "count": count, "orientation": 1, "pixelWidth": 1, "pixelHeight": 1, "rowBytes": 4, "properties": ["input": Int(data.first ?? 0)]]
                if case .poisonConversion = self.behavior { metadata["type"] = "public.tiff" }
                reply(nil, pixels, metadata as NSDictionary)
            }
            if case .poisonFrame = behavior, (options["index"] as? NSNumber)?.intValue == 2 {
                lock.lock()
                delayedReply = send
                lock.unlock()
                onDelayed?()
            } else if case let .delayed(delay) = behavior {
                DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: send)
            } else if case .staggered = behavior, data.first == 1 {
                lock.lock()
                delayedReply = send
                lock.unlock()
            } else {
                send()
            }
        }
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = ImageDecodeLimits.interface()
        connection.exportedObject = ImageDecodeServiceTransport(self)
        lock.lock()
        connections.append(connection)
        reconnectTimes.append(ProcessInfo.processInfo.systemUptime)
        lock.unlock()
        connection.resume()
        return true
    }

    func releaseDelayed() {
        lock.lock()
        let reply = delayedReply
        delayedReply = nil
        lock.unlock()
        reply?()
    }

    func close() {
        lock.lock()
        let connections = connections
        lock.unlock()
        connections.forEach { $0.invalidate() }
    }
}

final class ImageDecodeClientLifecycleTests: XCTestCase {
    private func fixture(_ behavior: LifecycleService.Behavior, cachesResults: Bool = false, _ body: (ImageDecodeClient, LifecycleService) -> Void) {
        let service = LifecycleService(behavior)
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        let client = ImageDecodeClient(cachesResults: cachesResults) { NSXPCConnection(listenerEndpoint: endpoint) }
        client.makeBoard = { nil }
        defer { service.close(); listener.invalidate() }
        body(client, service)
    }

    func testConcurrentIdenticalDecodesShareOneServiceCall() {
        fixture(.delayed(0.3), cachesResults: true) { client, service in
            let done = expectation(description: "all identical decodes complete")
            done.expectedFulfillmentCount = 4
            for _ in 0 ..< 4 {
                client.decode(Data([9, 9, 9]), options: ImageDecodeOptions(maxPixelSize: 64)) { result in
                    XCTAssertNotNil(result?.image)
                    done.fulfill()
                }
            }
            wait(for: [done], timeout: 3)
            XCTAssertEqual(service.callCount, 1, "identical in-flight requests each reached the service")
        }
    }

    func testASynchronousDrawJoinsItsInFlightPrefetch() {
        fixture(.delayed(0.3), cachesResults: true) { client, service in
            let prefetched = expectation(description: "prefetch done")
            client.prefetchBatch([(Data([5, 5]), ImageDecodeOptions(maxPixelSize: 64))]) { prefetched.fulfill() }
            let drawn = expectation(description: "draw done")
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
                XCTAssertNotNil(client.decodeSynchronously(Data([5, 5]), options: ImageDecodeOptions(maxPixelSize: 64))?.image)
                drawn.fulfill()
            }
            wait(for: [prefetched, drawn], timeout: 3)
            XCTAssertEqual(service.callCount, 1, "a draw racing its own prefetch decoded again")
        }
    }

    func testTheIdentityIndexDropsEntriesEvictedFromTheMainCache() {
        fixture(.delayed(0), cachesResults: true) { client, service in
            let large = (0 ..< 100).map { index -> Data in
                var data = Data(repeating: UInt8(truncatingIfNeeded: index), count: 300_000)
                data[1] = UInt8(truncatingIfNeeded: index >> 8)
                return data
            }
            let small = (0 ..< 128).map { Data([200, UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)]) }
            let first = expectation(description: "large decoded")
            client.decodeBatch(large.map { ($0, ImageDecodeOptions(maxPixelSize: 64)) }) { _ in first.fulfill() }
            wait(for: [first], timeout: 10)
            let second = expectation(description: "small decoded")
            client.decodeBatch(small.map { ($0, ImageDecodeOptions(maxPixelSize: 64)) }) { _ in second.fulfill() }
            wait(for: [second], timeout: 10)
            let calls = service.callCount
            XCTAssertEqual(calls, 228)
            XCTAssertEqual(client.identityIndexCount, 0)
            var hits = 0
            for data in large {
                let probe = expectation(description: "lookup")
                client.decode(data, options: ImageDecodeOptions(maxPixelSize: 64)) { _ in probe.fulfill() }
                wait(for: [probe], timeout: 5)
            }
            hits = 100 - (service.callCount - calls)
            XCTAssertEqual(hits, 0, "identity cache kept \(hits) large entries (\(hits * 300) KB of inputs plus pixels) after the 128-entry main cache had evicted them")
        }
    }

    func testCancellingOneCoalescedWaiterKeepsTheOthers() {
        fixture(.delayed(0.3), cachesResults: true) { client, service in
            let cancelled = expectation(description: "cancelled waiter answered")
            let kept = expectation(description: "kept waiter decoded")
            let task = client.decodeWithRetry(Data([7, 7, 7]), options: ImageDecodeOptions(maxPixelSize: 64)) { result in
                XCTAssertNil(result?.image)
                cancelled.fulfill()
            }
            let other = client.decodeWithRetry(Data([7, 7, 7]), options: ImageDecodeOptions(maxPixelSize: 64)) { result in
                XCTAssertNotNil(result?.image)
                kept.fulfill()
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { task.cancel() }
            wait(for: [cancelled, kept], timeout: 3)
            XCTAssertEqual(service.callCount, 1)
            withExtendedLifetime(other) {}
        }
    }

    func testCancellingEveryCoalescedWaiterCancelsTheRequest() {
        fixture(.delayed(0.3), cachesResults: true) { client, service in
            let answered = expectation(description: "both waiters answered")
            answered.expectedFulfillmentCount = 2
            let tasks = (0 ..< 2).map { _ in
                client.decodeWithRetry(Data([8, 8, 8]), options: ImageDecodeOptions(maxPixelSize: 64)) { result in
                    XCTAssertNil(result?.image)
                    answered.fulfill()
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { tasks.forEach { $0.cancel() } }
            wait(for: [answered], timeout: 3)
            XCTAssertEqual(client.admittedRequestCount, 0)
        }
    }

    func testACancelledPrefetchBatchCompletes() {
        fixture(.silent, cachesResults: true) { client, _ in
            let done = expectation(description: "prefetch completes after cancel")
            let task = client.cancellablePrefetchBatch([(Data([4, 4]), ImageDecodeOptions(maxPixelSize: 64))]) { done.fulfill() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { task.cancel() }
            wait(for: [done], timeout: 3)
        }
    }

    func testPoisonedImportProbeNeverFallsBackToOriginalBytes() {
        fixture(.poisonFrame(0)) { client, service in
            let markerLock = NSLock()
            var culprit: Int32?
            service.attributeSlot = { slot in markerLock.lock(); culprit = slot; markerLock.unlock() }
            client.readBoard = { _, slot in markerLock.lock(); defer { markerLock.unlock() }; return culprit == slot ? 2 : 0 }
            let done = expectation(description: "poisoned import")
            DispatchQueue.global().async {
                let data = Data([91])
                for compress in [false, true] {
                    XCTAssertNil(isolatedImportFile(data: data, compress: compress, fallbackTypeIdentifier: "public.tiff", client: client))
                    XCTAssertTrue(client.isPayloadPoisoned(data))
                }
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
            XCTAssertEqual(service.callCount, 1)
        }
    }

    func testPoisonedImportConversionNeverFallsBackToOriginalBytes() {
        for compress in [false, true] {
            fixture(.poisonConversion) { client, service in
                let markerLock = NSLock()
                var culprit: Int32?
                service.attributeSlot = { slot in markerLock.lock(); culprit = slot; markerLock.unlock() }
                client.readBoard = { _, slot in markerLock.lock(); defer { markerLock.unlock() }; return culprit == slot ? 2 : 0 }
                let done = expectation(description: "poisoned conversion")
                DispatchQueue.global().async {
                    let data = Data([92])
                    XCTAssertNil(isolatedImportFile(data: data, compress: compress, fallbackTypeIdentifier: "public.tiff", client: client))
                    XCTAssertTrue(client.isPayloadPoisoned(data))
                    XCTAssertNil(isolatedImportFile(data: data, compress: compress, fallbackTypeIdentifier: "public.tiff", client: client.uncached()))
                    done.fulfill()
                }
                wait(for: [done], timeout: 5)
                XCTAssertEqual(service.callCount, 2)
            }
        }
    }

    func testPoisonedPDFImportNeverFallsBackToHostRendering() throws {
        let bytes = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: bytes))
        var box = CGRect(x: 0, y: 0, width: 80, height: 48)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
        let data = bytes as Data
        fixture(.poisonFrame(0)) { client, service in
            let markerLock = NSLock()
            var culprit: Int32?
            service.attributeSlot = { slot in markerLock.lock(); culprit = slot; markerLock.unlock() }
            client.readBoard = { _, slot in markerLock.lock(); defer { markerLock.unlock() }; return culprit == slot ? 2 : 0 }
            let done = expectation(description: "poisoned pdf import")
            done.expectedFulfillmentCount = 2
            isolatedImage(data: data, client: client) { image in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertNil(image)
                XCTAssertTrue(client.isPayloadPoisoned(data))
                DispatchQueue.global().async {
                    XCTAssertNil(isolatedImportCGImage(data: data, client: client))
                    XCTAssertNil(isolatedImportPixelSize(data: data, client: client))
                    done.fulfill()
                }
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
            XCTAssertEqual(service.callCount, 1)
        }
    }

    func testAttributedPayloadRemainsTerminalAcrossSuccessfulFramesAndUncachedClients() {
        fixture(.poisonFrame(1), cachesResults: true) { client, service in
            let markerLock = NSLock()
            var culprit: Int32?
            service.attributeSlot = { slot in markerLock.lock(); culprit = slot; markerLock.unlock() }
            client.readBoard = { _, slot in markerLock.lock(); defer { markerLock.unlock() }; return culprit == slot ? 2 : 0 }
            let done = expectation(description: "poison remains terminal")
            DispatchQueue.global().async {
                let data = Data([91])
                XCTAssertNotNil(client.decodeSynchronously(data)?.image)
                var options = ImageDecodeOptions()
                options.frameIndex = 1
                if case .terminalFailure = client.decodeSynchronouslyWithStatus(data, options: options) {} else { XCTFail("attributed frame must be terminal") }
                XCTAssertTrue(client.isPayloadPoisoned(data))
                XCTAssertNil(client.decodeSynchronously(data))
                XCTAssertNil(client.uncached().decodeSynchronously(data))
                XCTAssertNotNil(client.decodeSynchronously(Data([92]))?.image)
                XCTAssertNil(client.decodeSynchronously(data))
                XCTAssertEqual(service.callCount, 3)
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
        }
    }

    func testColdSynchronousDecodeHashesPayloadOnceBeforeAdmission() {
        fixture(.busy(0)) { client, service in
            let lock = NSLock()
            var hashes = 0
            client.payloadKeyForData = { data in
                XCTAssertFalse(Thread.isMainThread)
                lock.lock()
                hashes += 1
                lock.unlock()
                return ImageDecodeSessionState.key(data)
            }
            let done = expectation(description: "cold decode")
            DispatchQueue.global().async {
                XCTAssertNotNil(client.decodeSynchronously(Data(repeating: 98, count: 1024 * 1024))?.image)
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
            lock.lock()
            let count = hashes
            lock.unlock()
            XCTAssertEqual(count, 1)
            XCTAssertEqual(service.callCount, 1)
        }
    }

    func testUnrelatedPoisonKeepsLargeWarmSourceDrawsWithinMainLookupBudget() {
        fixture(.poisonFrame(1), cachesResults: true) { client, service in
            let markerLock = NSLock()
            var culprit: Int32?
            service.attributeSlot = { slot in markerLock.lock(); culprit = slot; markerLock.unlock() }
            client.readBoard = { _, slot in markerLock.lock(); defer { markerLock.unlock() }; return culprit == slot ? 2 : 0 }
            let data = Data(repeating: 98, count: 16 * 1024 * 1024)
            let source = RemoteImageSource(data: data, client: client)
            let prepared = expectation(description: "large source prepared")
            DispatchQueue.global().async {
                XCTAssertNotNil(remoteImageSourceCreateImageAtIndex(source, 0, nil))
                prepared.fulfill()
            }
            wait(for: [prepared], timeout: 5)
            let measure = { () -> TimeInterval in
                let start = ProcessInfo.processInfo.systemUptime
                for _ in 0 ..< 20 { XCTAssertNotNil(remoteImageSourceCreateImageAtIndex(source, 0, nil)) }
                return ProcessInfo.processInfo.systemUptime - start
            }
            let baseline = measure()
            let poisoned = expectation(description: "unrelated poison attributed")
            DispatchQueue.global().async {
                XCTAssertNil(client.decodeSynchronously(Data([99]), options: ImageDecodeOptions(frameIndex: 1)))
                poisoned.fulfill()
            }
            wait(for: [poisoned], timeout: 5)
            let afterPoison = measure()
            print("POISON_MAIN_LOOKUP before=\(baseline * 1000)ms after=\(afterPoison * 1000)ms draws=20 bytes=\(data.count)")
            XCTAssertLessThan(afterPoison, max(0.005, baseline * 10))
            XCTAssertEqual(service.callCount, 2)
            let sourcePoisoned = expectation(description: "cached source poison attributed")
            DispatchQueue.global().async {
                XCTAssertNil(client.decodeSynchronously(data, options: ImageDecodeOptions(frameIndex: 1)))
                sourcePoisoned.fulfill()
            }
            wait(for: [sourcePoisoned], timeout: 5)
            XCTAssertTrue(source.hasTerminalFailure)
            XCTAssertNil(remoteImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertNil(client.decodeSynchronously(data))
        }
    }

    func testSuccessfulInflightFrameCannotClearSiblingPayloadAttribution() {
        fixture(.poisonFrame(1), cachesResults: true) { client, service in
            let markerLock = NSLock()
            var culprit: Int32?
            service.attributeSlot = { slot in markerLock.lock(); culprit = slot; markerLock.unlock() }
            client.readBoard = { _, slot in markerLock.lock(); defer { markerLock.unlock() }; return culprit == slot ? 2 : 0 }
            let delayed = expectation(description: "good frame pending on sibling connection")
            let completed = expectation(description: "late successful frame is rejected")
            let poisoned = expectation(description: "bad frame attributed")
            service.onDelayed = { delayed.fulfill() }
            let data = Data([97])
            let sibling = client.uncached()
            sibling.decode(data, options: ImageDecodeOptions(frameIndex: 2)) { result in
                XCTAssertNil(result)
                XCTAssertTrue(sibling.isPayloadPoisoned(data))
                completed.fulfill()
            }
            wait(for: [delayed], timeout: 2)
            client.decode(data, options: ImageDecodeOptions(frameIndex: 1)) { result in
                XCTAssertNil(result)
                XCTAssertTrue(client.isPayloadPoisoned(data))
                poisoned.fulfill()
            }
            wait(for: [poisoned], timeout: 2)
            service.releaseDelayed()
            wait(for: [completed], timeout: 2)
            XCTAssertTrue(client.isPayloadPoisoned(data))
            XCTAssertNil(client.decodeSynchronously(data))
            XCTAssertEqual(service.callCount, 2)
        }
    }

    func testAnimatedWebPFailureStopsPlaybackAndNormalEndDoesNotFail() {
        fixture(.poisonFrame(1)) { client, service in
            let markerLock = NSLock()
            var culprit: Int32?
            service.attributeSlot = { slot in markerLock.lock(); culprit = slot; markerLock.unlock() }
            client.readBoard = { _, slot in markerLock.lock(); defer { markerLock.unlock() }; return culprit == slot ? 2 : 0 }
            let done = expectation(description: "animated payload fails terminally")
            DispatchQueue.global().async {
                guard let decoder = RemoteWebPImageDecoder(data: Data([95]), scale: 1, client: client) else { XCTFail("metadata should open"); done.fulfill(); return }
                XCTAssertNil(decoder.frame(at: decoder.frameCount, decodeForDisplay: true))
                XCTAssertFalse(decoder.hasTerminalFailure)
                XCTAssertNotNil(decoder.frame(at: 0, decodeForDisplay: true)?.image)
                XCTAssertNil(decoder.frame(at: 1, decodeForDisplay: true))
                XCTAssertTrue(decoder.hasTerminalFailure)
                XCTAssertNil(decoder.frame(at: 0, decodeForDisplay: true))
                XCTAssertNil(decoder.frame(at: 1, decodeForDisplay: true))
                XCTAssertEqual(service.callCount, 3)
                done.fulfill()
            }
            wait(for: [done], timeout: 3)
        }
    }

    func testImageSourceNormalEndDoesNotBecomeTerminalFailure() {
        fixture(.busy(0)) { client, service in
            let source = RemoteImageSource(data: Data([96]), client: client)
            let done = expectation(description: "source normal end")
            DispatchQueue.global().async {
                XCTAssertNotNil(remoteImageSourceCreateImageAtIndex(source, 0, nil))
                XCTAssertNil(remoteImageSourceCreateImageAtIndex(source, 1, nil))
                XCTAssertFalse(source.hasTerminalFailure)
                XCTAssertEqual(service.callCount, 1)
                done.fulfill()
            }
            wait(for: [done], timeout: 3)
        }
    }

    func testCanceledInflightPayloadStillReceivesTerminalAttribution() {
        fixture(.staggered) { client, service in
            let markerLock = NSLock()
            var culprit: Int32?
            client.readBoard = { _, slot in markerLock.lock(); defer { markerLock.unlock() }; return culprit == slot ? 2 : 0 }
            let canceled = expectation(description: "inflight decode cancels")
            DispatchQueue.global().async {
                let started = ProcessInfo.processInfo.systemUptime
                XCTAssertNil(client.decodeSynchronously(Data([1]), isCancelled: { ProcessInfo.processInfo.systemUptime - started > 0.1 }))
                markerLock.lock()
                culprit = service.usedSlots.first
                markerLock.unlock()
                service.close()
                canceled.fulfill()
            }
            wait(for: [canceled], timeout: 2)
            let attributed = expectation(description: "canceled tombstone is attributed")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                XCTAssertTrue(client.isPayloadPoisoned(Data([1])))
                XCTAssertFalse(client.isPayloadPoisoned(Data([2])))
                XCTAssertEqual(client.admittedRequestCount, 0)
                attributed.fulfill()
            }
            wait(for: [attributed], timeout: 1)
        }
    }

    func testSourceTerminalDecodeFailureDoesNotRetryOrEraseMetadataState() {
        fixture(.invalid) { client, service in
            let source = RemoteImageSource(data: Data([93]), client: client)
            let done = expectation(description: "source fails once")
            DispatchQueue.global().async {
                XCTAssertNil(remoteImageSourceCreateImageAtIndex(source, 0, nil))
                XCTAssertTrue(source.hasTerminalFailure)
                XCTAssertNil(remoteImageSourceCreateImageAtIndex(source, 0, nil))
                XCTAssertEqual(remoteImageSourceGetCount(source), 0)
                XCTAssertEqual(service.callCount, 1)
                done.fulfill()
            }
            wait(for: [done], timeout: 3)
        }
    }

    func testSourceTransientDisconnectCanRecoverWithoutTerminalFailure() {
        fixture(.disconnectEach(2)) { client, service in
            let source = RemoteImageSource(data: Data([94]), client: client)
            let done = expectation(description: "source survives unavailable service")
            DispatchQueue.global().async {
                XCTAssertNil(remoteImageSourceCreateImageAtIndex(source, 0, nil))
                XCTAssertFalse(source.hasTerminalFailure)
                XCTAssertNotNil(remoteImageSourceCreateImageAtIndex(source, 0, nil))
                XCTAssertFalse(source.hasTerminalFailure)
                XCTAssertEqual(service.callCount, 3)
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
        }
    }

    func testSessionPoisonNeverExpiresAndRecoveryHasGlobalMinuteBound() {
        let session = ImageDecodeSessionState()
        let data = Data([1, 2, 3])
        session.attribute(key: ImageDecodeSessionState.key(data))
        for index in 0 ..< ImageDecodeSessionState.maximumLossesPerMinute {
            session.recordLoss(now: Double(index))
        }
        XCTAssertEqual(session.connectionDelay(now: 8), 52)
        XCTAssertEqual(session.connectionDelay(now: 60), 0)
        XCTAssertTrue(session.contains(Data([1, 2, 3])))
        XCTAssertFalse(session.contains(Data([1, 2, 4])))
        session.recordLoss(now: 60)
        XCTAssertGreaterThan(session.connectionDelay(now: 60), 0)
        XCTAssertTrue(session.contains(data))
    }

    private final class LogCollector {
        private let lock = NSLock()
        private var lines: [String] = []
        func append(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
        var messages: [String] { lock.lock(); defer { lock.unlock() }; return lines }
    }

    func testSynchronousDecodeFailsFastWhileTheLossBudgetPausesReconnects() {
        fixture(.busy(0)) { client, service in
            let now = ProcessInfo.processInfo.systemUptime
            for _ in 0 ..< ImageDecodeSessionState.maximumLossesPerMinute { client.session.recordLoss(now: now) }
            XCTAssertGreaterThan(client.session.connectionDelay(now: now), 50)
            let done = expectation(description: "paused synchronous decode returns")
            DispatchQueue.global().async {
                let started = ProcessInfo.processInfo.systemUptime
                let outcome = client.decodeSynchronouslyWithStatus(Data([1]), timeout: 2)
                let elapsed = ProcessInfo.processInfo.systemUptime - started
                if case .unavailable = outcome {} else { XCTFail("Expected unavailable, got \(outcome)") }
                XCTAssertLessThan(elapsed, 0.3)
                XCTAssertEqual(service.callCount, 0)
                done.fulfill()
            }
            wait(for: [done], timeout: 4)
        }
    }

    func testSynchronousDecodeWaitsOutAPauseShorterThanItsDeadline() {
        fixture(.busy(0)) { client, service in
            let now = ProcessInfo.processInfo.systemUptime
            client.session.recordLoss(now: now)
            client.session.recordLoss(now: now)
            XCTAssertGreaterThan(client.session.connectionDelay(now: now), 0)
            let done = expectation(description: "short pause decode succeeds")
            DispatchQueue.global().async {
                XCTAssertNotNil(client.decodeSynchronouslyWithStatus(Data([1]), timeout: 2).result?.image)
                XCTAssertEqual(service.callCount, 1)
                done.fulfill()
            }
            wait(for: [done], timeout: 4)
        }
    }

    func testSynchronousDecodeFailsFastWhenItsLossStartsALongPause() {
        let collector = LogCollector()
        ImageDecodeClient.defaultLog = { collector.append($0) }
        defer { ImageDecodeClient.defaultLog = nil }
        fixture(.disconnect(1)) { client, service in
            let past = ProcessInfo.processInfo.systemUptime - 30
            for _ in 0 ..< ImageDecodeSessionState.maximumLossesPerMinute - 1 { client.session.recordLoss(now: past) }
            XCTAssertEqual(client.session.connectionDelay(now: ProcessInfo.processInfo.systemUptime), 0)
            let done = expectation(description: "decode that hit the budget returns")
            DispatchQueue.global().async {
                let started = ProcessInfo.processInfo.systemUptime
                let outcome = client.decodeSynchronouslyWithStatus(Data([1]), timeout: 2)
                let elapsed = ProcessInfo.processInfo.systemUptime - started
                if case .unavailable = outcome {} else { XCTFail("Expected unavailable, got \(outcome)") }
                XCTAssertLessThan(elapsed, 0.5)
                XCTAssertEqual(service.callCount, 1)
                done.fulfill()
            }
            wait(for: [done], timeout: 4)
        }
        let messages = collector.messages
        XCTAssertTrue(messages.contains { $0.contains("ImageDecodeService lost generation=") && $0.contains("phase=ready") }, "\(messages)")
        XCTAssertTrue(messages.contains { $0.contains("loss budget pauses reconnects") }, "\(messages)")
        XCTAssertTrue(messages.contains { $0.contains("failing 1 synchronous requests") }, "\(messages)")
    }

    func testDefaultLogReachesUncachedClientsAndReportsSandboxRefusal() {
        let collector = LogCollector()
        ImageDecodeClient.defaultLog = { collector.append($0) }
        defer { ImageDecodeClient.defaultLog = nil }
        fixture(.refusedSandbox) { client, _ in
            let decoder = client.uncached()
            let done = expectation(description: "refused")
            decoder.decode(Data([1])) { result in
                XCTAssertNil(result)
                done.fulfill()
            }
            wait(for: [done], timeout: 3)
        }
        XCTAssertTrue(collector.messages.contains { $0.contains("refused its sandbox check generation=") }, "\(collector.messages)")
    }

    func testHealthyConnectionsAfterOneLossDoNotConsumeRecoveryBudget() {
        let session = ImageDecodeSessionState()
        session.recordLoss(now: 0)
        let lock = NSLock()
        var admitted = 0
        DispatchQueue.concurrentPerform(iterations: 64) { _ in
            if session.connectionDelay(now: 0) == 0 {
                lock.lock()
                admitted += 1
                lock.unlock()
            }
        }
        XCTAssertEqual(admitted, 64)
        for time in 1 ... 120 {
            XCTAssertEqual(session.connectionDelay(now: Double(time)), 0)
        }
        session.recordLoss(now: 121)
        XCTAssertEqual(session.connectionDelay(now: 121), 0)
    }

    func testUncachedClientsRemainAvailableAfterOneSharedInterruption() {
        fixture(.disconnectEach(1)) { client, service in
            let done = expectation(description: "healthy decoders after one interruption")
            DispatchQueue.global().async {
                let deadline = ProcessInfo.processInfo.systemUptime + 4
                let isCancelled = { ProcessInfo.processInfo.systemUptime >= deadline }
                XCTAssertNotNil(client.decodeSynchronously(Data([1]), isCancelled: isCancelled)?.image)
                for index in 2 ... 13 {
                    let decoder = client.uncached()
                    XCTAssertNotNil(decoder.decodeSynchronously(Data([UInt8(index)]), isCancelled: isCancelled)?.image)
                }
                XCTAssertEqual(service.callCount, 14)
                XCTAssertEqual(service.connectionCount, 14)
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
        }
    }

    func testEightConnectionsObserveOneServiceLossWithoutRecoveryThrottle() {
        fixture(.disconnectTogether(8)) { client, service in
            let clients = (0 ..< 8).map { _ in client.uncached() }
            let recovered = expectation(description: "all clients recover after one shared process loss")
            recovered.expectedFulfillmentCount = clients.count
            let tasks = clients.enumerated().map { index, decoder in
                decoder.decodeWithStatus(Data([UInt8(index + 1)]), timeout: 2) { outcome in
                    XCTAssertNotNil(outcome.result?.image)
                    recovered.fulfill()
                }
            }
            wait(for: [recovered], timeout: 3)
            XCTAssertEqual(service.callCount, 16)
            XCTAssertEqual(service.connectionCount, 16)
            withExtendedLifetime((clients, tasks)) {}
        }
    }

    func testRecoveryCountsDistinctProcessesAndPIDGenerationsButNotDuplicateObservers() {
        let session = ImageDecodeSessionState()
        let first = ImageDecodeProcessIdentity(pid: 41, generation: 1)
        for _ in 0 ..< 16 { session.recordLoss(process: first, now: 0) }
        XCTAssertEqual(session.connectionDelay(now: 0), 0)
        session.recordLoss(process: ImageDecodeProcessIdentity(pid: 42, generation: 1), now: 1)
        XCTAssertEqual(session.connectionDelay(now: 1), 0.25)
        session.recordLoss(process: ImageDecodeProcessIdentity(pid: 41, generation: 2), now: 2)
        XCTAssertEqual(session.connectionDelay(now: 2), 0.5)
        session.recordLoss(process: first, now: 3)
        XCTAssertEqual(session.connectionDelay(now: 3), 0)
        XCTAssertEqual(session.connectionDelay(now: 62), 0)
        session.recordLoss(process: first, now: 63)
        XCTAssertEqual(session.connectionDelay(now: 63), 0)
    }

    func testRecoveryThrottleExpiresWithLossWindowDespiteContinuousConnections() {
        let session = ImageDecodeSessionState()
        for index in 0 ..< ImageDecodeSessionState.maximumLossesPerMinute {
            session.recordLoss(now: Double(index))
        }
        for time in 8 ..< 60 {
            XCTAssertEqual(session.connectionDelay(now: Double(time)), Double(60 - time))
        }
        for time in 60 ... 180 {
            XCTAssertEqual(session.connectionDelay(now: Double(time)), 0)
        }
        session.recordLoss(now: 181)
        XCTAssertEqual(session.connectionDelay(now: 181), 0)
        session.recordLoss(now: 182)
        XCTAssertEqual(session.connectionDelay(now: 182), 0.25)
        XCTAssertEqual(session.connectionDelay(now: 242), 0)
    }

    func testIncrementalBatchPublishesBeforeSlowRequestAndCompletesAfterCallbacks() {
        fixture(.staggered) { client, service in
            let first = expectation(description: "fast result arrives while slow image is pending")
            let done = expectation(description: "batch callbacks finish before completion")
            let lock = NSLock()
            var received: [Int] = []
            client.decodeBatch([(Data([1]), ImageDecodeOptions()), (Data([2]), ImageDecodeOptions())], onResult: { index, result in
                XCTAssertNotNil(result?.image)
                lock.lock()
                received.append(index)
                if received.count == 1 { XCTAssertEqual(index, 1); first.fulfill() }
                lock.unlock()
            }, completion: {
                lock.lock()
                XCTAssertEqual(received, [1, 0])
                lock.unlock()
                done.fulfill()
            })
            wait(for: [first], timeout: 2)
            service.releaseDelayed()
            wait(for: [done], timeout: 2)
            XCTAssertEqual(service.callCount, 2)
        }
    }

    func testDefaultRequestsDoNotHoldSmallImageBehindGuessedOutputBudget() {
        fixture(.delayed(0.5)) { client, service in
            let done = expectation(description: "all requests complete")
            client.decodeBatch((1 ... 3).map { (Data([UInt8($0)]), ImageDecodeOptions()) } + [(Data([4]), ImageDecodeOptions(maxPixelSize: 64))]) { results in
                XCTAssertTrue(results.allSatisfy { $0?.image != nil })
                done.fulfill()
            }
            let sent = expectation(description: "small image is admitted with default requests")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                XCTAssertEqual(service.callCount, 4)
                sent.fulfill()
            }
            wait(for: [sent, done], timeout: 3)
        }
    }

    func testBatchPrioritizesSmallDefaultInputsWithoutChangingCallbackIndicesOrBatchOrder() {
        fixture(.delayed(0.02)) { client, service in
            let firstInputs = (0 ..< 18).map { index in
                (Data(repeating: UInt8(index + 1), count: (18 - index) / 2 + 10), ImageDecodeOptions())
            }
            let secondInputs = [(Data([19]), ImageDecodeOptions()), (Data([20]), ImageDecodeOptions())]
            let done = expectation(description: "both ordered batches complete")
            done.expectedFulfillmentCount = 2
            for values in [firstInputs, secondInputs] {
                client.decodeBatch(values, onResult: { index, result in
                    XCTAssertNotNil(result?.image)
                    XCTAssertEqual(result?.properties["input"] as? Int, Int(values[index].0.first!))
                }, completion: { done.fulfill() })
            }
            wait(for: [done], timeout: 2)
            let expected = firstInputs.enumerated().sorted { left, right in
                left.element.0.count == right.element.0.count ? left.offset < right.offset : left.element.0.count < right.element.0.count
            }.map { $0.element.0.first! } + [19, 20]
            XCTAssertEqual(service.receivedInputs, expected)
            XCTAssertEqual(client.admittedRequestCount, 0)
            XCTAssertEqual(client.admittedRequestBytes, 0)
        }
    }

    func testDisconnectLogsAtMostOneProxyErrorForTheLostGeneration() {
        fixture(.disconnect(ImageDecodeLimits.maximumPending)) { client, service in
            let lock = NSLock()
            var messages: [String] = []
            client.log = { message in
                lock.lock()
                messages.append(message)
                lock.unlock()
            }
            let done = expectation(description: "all pending requests recover")
            client.decodeBatch((0 ..< ImageDecodeLimits.maximumPending).map { (Data([UInt8($0)]), ImageDecodeOptions()) }) { results in
                XCTAssertEqual(results.count, ImageDecodeLimits.maximumPending)
                XCTAssertTrue(results.allSatisfy { $0?.image != nil })
                done.fulfill()
            }
            wait(for: [done], timeout: 3)
            lock.lock()
            let errors = messages.filter { $0.contains("connection failed:") }
            lock.unlock()
            XCTAssertLessThanOrEqual(errors.count, 1)
            for error in errors {
                XCTAssertTrue(error.contains("generation=1 phase=decode"))
            }
            XCTAssertEqual(service.connectionCount, 2)
            XCTAssertEqual(service.callCount, ImageDecodeLimits.maximumPending * 2)
        }
    }

    func testFirstReconnectHasNoQuarterSecondFloor() {
        fixture(.disconnect(1)) { client, service in
            let done = expectation(description: "immediate retry succeeds")
            client.decode(Data([1])) { result in
                XCTAssertNotNil(result?.image)
                done.fulfill()
            }
            wait(for: [done], timeout: 2)
            let times = service.connectionTimes
            XCTAssertEqual(times.count, 2)
            if times.count == 2 { XCTAssertLessThan(times[1] - times[0], 0.2) }
            XCTAssertEqual(ImageDecodeClient.reconnectDelay(after: 1), 0)
            XCTAssertEqual(ImageDecodeClient.reconnectDelay(after: 2), 0.25)
            XCTAssertEqual(ImageDecodeClient.reconnectDelay(after: 3), 0.5)
            XCTAssertEqual(ImageDecodeClient.reconnectDelay(after: 100), 8)
        }
    }

    func testVisibleConsumerIsRestoredAfterCrashAndReleasedOnce() {
        fixture(.disconnect(1)) { client, service in
            let first = client.acquireVisibleConsumer()
            var second: ImageDecodeConsumer? = client.acquireVisibleConsumer()
            let done = expectation(description: "visible connection recovers")
            client.decode(Data([1])) { result in
                XCTAssertNotNil(result?.image)
                done.fulfill()
            }
            wait(for: [done], timeout: 2)
            first.invalidate()
            first.invalidate()
            second = nil
            let released = expectation(description: "visibility released")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { released.fulfill() }
            wait(for: [released], timeout: 1)
            XCTAssertEqual(service.visibleStates.last, false)
            XCTAssertGreaterThanOrEqual(service.visibleStates.filter { $0 }.count, 2)
            withExtendedLifetime(second) {}
        }
    }

    func testReleasingLastVisibleConsumerCancelsPendingReconnect() {
        fixture(.noHandshake) { client, service in
            client.responseTimeout = 0.05
            let consumer = client.acquireVisibleConsumer()
            let done = expectation(description: "request exhausts handshake attempts")
            client.decode(Data([1])) { result in
                XCTAssertNil(result)
                done.fulfill()
            }
            wait(for: [done], timeout: 2)
            XCTAssertEqual(service.connectionCount, 2)
            consumer.invalidate()
            let settled = expectation(description: "released visibility does not reconnect")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { settled.fulfill() }
            wait(for: [settled], timeout: 2)
            XCTAssertEqual(service.connectionCount, 2)
        }
    }

    func testSandboxRefusalDoesNotReconnectForVisibleConsumer() {
        fixture(.refusedSandbox) { client, service in
            let consumer = client.acquireVisibleConsumer()
            let done = expectation(description: "sandbox refusal completes request")
            client.decode(Data([1])) { result in
                XCTAssertNil(result)
                done.fulfill()
            }
            wait(for: [done], timeout: 2)
            let settled = expectation(description: "sandbox refusal remains terminal")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { settled.fulfill() }
            wait(for: [settled], timeout: 2)
            XCTAssertEqual(service.connectionCount, 1)
            consumer.invalidate()
        }
    }

    func testPrewarmConnectsWithoutRequestsOrVisibleConsumers() {
        fixture(.busy(0)) { client, service in
            client.prewarm()
            let connected = expectation(description: "prewarm establishes idle connection")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { connected.fulfill() }
            wait(for: [connected], timeout: 2)
            XCTAssertEqual(service.connectionCount, 1)
            XCTAssertEqual(service.pingCount, 1)
            XCTAssertEqual(service.callCount, 0)
        }
    }

    func testBusyRetriesWithoutConsumingCrashAttemptsOrCompletingNil() {
        fixture(.busy(5)) { client, service in
            let done = expectation(description: "busy eventually produces pixels")
            client.decode(Data([1])) { result in
                XCTAssertNotNil(result?.image)
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
            XCTAssertEqual(service.callCount, 6)
            XCTAssertEqual(service.connectionCount, 1)
            XCTAssertEqual(client.admittedRequestCount, 0)
        }
    }

    func testMissingBoardDoesNotBlameAnyInflightPayloadOnDisconnect() {
        fixture(.disconnect(2)) { client, service in
            let done = expectation(description: "all unmarked payloads retry")
            done.expectedFulfillmentCount = 2
            client.log = { XCTAssertFalse($0.contains("failed while decoding payload")) }
            for value in 1 ... 2 {
                client.decode(Data([UInt8(value)])) { result in
                    XCTAssertNotNil(result?.image)
                    done.fulfill()
                }
            }
            wait(for: [done], timeout: 5)
            XCTAssertEqual(service.callCount, 4)
            XCTAssertEqual(service.connectionCount, 2)
            XCTAssertEqual(client.admittedRequestBytes, 0)
        }
    }

    func testHeartbeatsKeepQueuedWorkAlivePastFormerSendTimeout() {
        fixture(.delayed(ImageDecodeLimits.timeout + 0.3)) { client, service in
            let done = expectation(description: "healthy queued service stays connected")
            client.decode(Data([1])) { result in
                XCTAssertNotNil(result?.image)
                done.fulfill()
            }
            wait(for: [done], timeout: ImageDecodeLimits.timeout + 3)
            XCTAssertEqual(service.callCount, 1)
            XCTAssertEqual(service.connectionCount, 1)
            XCTAssertGreaterThan(service.pingCount, 2)
        }
    }

    func testMissingHeartbeatFinishesAfterBoundedReconnectsWithoutBlame() {
        fixture(.silent) { client, service in
            client.heartbeatInterval = 0.02
            client.responseTimeout = 0.1
            client.log = { XCTAssertFalse($0.contains("failed while decoding payload")) }
            let done = expectation(description: "unresponsive service completes once")
            client.decode(Data([1])) { result in
                XCTAssertNil(result)
                done.fulfill()
            }
            wait(for: [done], timeout: 3)
            XCTAssertEqual(service.connectionCount, 2)
            XCTAssertEqual(client.admittedRequestCount, 0)
        }
    }

    func testUnansweredHandshakeFinishesAfterBoundedReconnects() {
        fixture(.noHandshake) { client, service in
            client.responseTimeout = 0.1
            let done = expectation(description: "handshake stops retrying")
            client.decode(Data([1])) { result in
                XCTAssertNil(result)
                done.fulfill()
            }
            wait(for: [done], timeout: 3)
            XCTAssertEqual(service.connectionCount, 2)
            XCTAssertEqual(client.admittedRequestCount, 0)
        }
    }

    func testSynchronousDrawWaitsForAdmissionCapacityInsteadOfFailing() {
        fixture(.delayed(0.3)) { client, service in
            let prefetched = expectation(description: "prefetch fills the client queue")
            client.prefetchBatch((0 ..< ImageDecodeLimits.maximumQueued).map { (Data([UInt8($0 % 200), 1]), ImageDecodeOptions()) }) { prefetched.fulfill() }
            XCTAssertEqual(client.admittedRequestCount, ImageDecodeLimits.maximumQueued)
            let drawn = expectation(description: "draw gets pixels once capacity returns")
            DispatchQueue.global().async {
                XCTAssertNotNil(client.decodeSynchronously(Data([250]))?.image)
                drawn.fulfill()
            }
            wait(for: [drawn, prefetched], timeout: 15)
            XCTAssertEqual(client.admittedRequestCount, 0)
        }
    }

    func testBatchEntriesOverCapacityWaitInsteadOfFailing() {
        fixture(.delayed(0.05)) { client, service in
            let done = expectation(description: "every batch entry decodes")
            let count = ImageDecodeLimits.maximumQueued + 8
            client.decodeBatch((0 ..< count).map { (Data([UInt8($0 % 200), 2]), ImageDecodeOptions()) }) { results in
                XCTAssertEqual(results.count, count)
                XCTAssertTrue(results.allSatisfy { $0?.image != nil })
                done.fulfill()
            }
            wait(for: [done], timeout: 15)
            XCTAssertEqual(client.admittedRequestCount, 0)
        }
    }

    func testPrefetchOverCapacityCompletesWithoutWaiting() {
        fixture(.delayed(1)) { client, service in
            let done = expectation(description: "prefetch beyond capacity completes")
            client.prefetchBatch((0 ..< ImageDecodeLimits.maximumQueued).map { (Data([UInt8($0 % 200), 3]), ImageDecodeOptions()) }) {}
            let started = ProcessInfo.processInfo.systemUptime
            client.prefetchBatch([(Data([251]), ImageDecodeOptions())]) {
                XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 0.5)
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
        }
    }

    func testCancelledDrawWaitingForCapacityReleasesNothingAndReturns() {
        fixture(.delayed(1)) { client, service in
            client.prefetchBatch((0 ..< ImageDecodeLimits.maximumQueued).map { (Data([UInt8($0 % 200), 4]), ImageDecodeOptions()) }) {}
            let done = expectation(description: "waiting draw cancels")
            DispatchQueue.global().async {
                let started = ProcessInfo.processInfo.systemUptime
                XCTAssertNil(client.decodeSynchronously(Data([252]), isCancelled: { ProcessInfo.processInfo.systemUptime - started > 0.1 }))
                XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 0.5)
                done.fulfill()
            }
            wait(for: [done], timeout: 3)
            let deadline = Date().addingTimeInterval(12)
            while client.admittedRequestCount > 0, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
            XCTAssertEqual(client.admittedRequestCount, 0)
            XCTAssertFalse(service.receivedInputs.contains(252))
        }
    }

    func testMainCacheMissesStayCheapWhenPayloadsShareLongPrefixes() {
        fixture(.delayed(0), cachesResults: true) { client, service in
            let prefix = Data((0 ..< 64 * 1024).map { UInt8(truncatingIfNeeded: $0 &* 31) })
            func payload(_ index: UInt32) -> Data {
                var data = prefix
                var tag = index
                data.append(Data(bytes: &tag, count: 4))
                return data
            }
            let filled = expectation(description: "cache filled")
            client.decodeBatch((0 ..< 128).map { (payload(UInt32($0)), ImageDecodeOptions()) }) { results in
                XCTAssertTrue(results.allSatisfy { $0 != nil })
                filled.fulfill()
            }
            wait(for: [filled], timeout: 15)
            XCTAssertNotNil(client.decodeSynchronously(payload(5)))
            let misses = (1000 ..< 1060).map { payload(UInt32($0)) }
            let started = ProcessInfo.processInfo.systemUptime
            for data in misses { XCTAssertNil(client.decodeSynchronously(data)) }
            XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 0.002)
        }
    }

    func testSynchronousDecodeWithoutTimeoutIsStillBounded() {
        fixture(.delayed(1000)) { client, service in
            client.synchronousTimeout = 0.3
            let done = expectation(description: "bounded wait")
            DispatchQueue.global().async {
                let started = ProcessInfo.processInfo.systemUptime
                XCTAssertNil(client.decodeSynchronously(Data([7])))
                XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 2)
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
        }
    }

    func testNewReservationsQueueBehindAdmissionWaiters() {
        let admission = ImageDecodeAdmission(maximumCount: 2, maximumBytes: 100)
        admission.waiting = 1
        XCTAssertNil(admission.reserve(cost: 1))
        XCTAssertNotNil(admission.reserve(cost: 1, bypassingWaiters: true))
        admission.waiting = 0
        XCTAssertNotNil(admission.reserve(cost: 1))
    }

    func testCancellationWhileBusyReleasesReservation() {
        fixture(.busy(Int.max)) { client, service in
            let done = expectation(description: "busy work cancels")
            DispatchQueue.global().async {
                let started = ProcessInfo.processInfo.systemUptime
                XCTAssertNil(client.decodeSynchronously(Data([1]), isCancelled: { ProcessInfo.processInfo.systemUptime - started > 0.1 }))
                done.fulfill()
            }
            wait(for: [done], timeout: 2)
            let drained = expectation(description: "reservation drains")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { drained.fulfill() }
            wait(for: [drained], timeout: 1)
            XCTAssertGreaterThan(service.callCount, 0)
            XCTAssertEqual(client.admittedRequestCount, 0)
        }
    }

    func testCancelledInflightSlotIsNotReusedUntilServiceReplies() {
        fixture(.delayed(0.4)) { client, service in
            let done = expectation(description: "new work follows cancellation")
            DispatchQueue.global().async {
                let started = ProcessInfo.processInfo.systemUptime
                XCTAssertNil(client.decodeSynchronously(Data([1]), isCancelled: { ProcessInfo.processInfo.systemUptime - started > 0.1 }))
                client.decode(Data([2])) { result in
                    XCTAssertNotNil(result?.image)
                    done.fulfill()
                }
            }
            wait(for: [done], timeout: 2)
            XCTAssertEqual(service.usedSlots.count, 2)
            XCTAssertNotEqual(service.usedSlots.first, service.usedSlots.last)
        }
    }
}
