import XCTest
import PlatformServices
@testable import ImageDecodeXPC

final class ImageDecodeClientLifecycleTests: XCTestCase {
    private enum Behavior {
        case busy(Int), delayed(TimeInterval), disconnect(Int), silent, staggered, poisonFrame(Int), poisonConversion, disconnectEach(Int), invalid
    }

    private func fixture(_ behavior: Behavior, cachesResults: Bool = false, workers: Int = 8, limits: (inout IsolatedLimits) -> Void = { _ in },
                         onHeld: (() -> Void)? = nil, _ body: (ImageDecodeClient, FakeImageDecodeService) -> Void) {
        let service = FakeImageDecodeService(workers: workers, limits)
        service.onDecode = { [weak service] call, request, reply in
            let frame = request.options.frameIndex
            switch behavior {
            case .poisonConversion where !request.options.probeOnly: reply(.blamedCrash)
            case let .poisonFrame(poisoned) where frame == poisoned: reply(.blamedCrash)
            case .poisonFrame where frame == 2:
                service?.hold(reply, FakeImageDecodeService.onePixelReply(request, count: 3))
                onHeld?()
            case .poisonFrame: reply(FakeImageDecodeService.onePixelReply(request, count: 3))
            case .poisonConversion: reply(FakeImageDecodeService.onePixelReply(request, type: "com.microsoft.bmp"))
            case .invalid: reply(.failure(.unsupportedInput))
            case let .busy(count) where call <= count: reply(.failure(.resourceLimit))
            case let .disconnectEach(count) where call <= count: reply(.crash)
            case let .disconnect(count) where call <= count: if call == count { reply(.crash) }
            case .silent: break
            case let .delayed(delay) where delay > 0: DispatchQueue.global().asyncAfter(deadline: .now() + delay) { reply(FakeImageDecodeService.onePixelReply(request)) }
            case .staggered where request.source.first == 1: service?.hold(reply, FakeImageDecodeService.onePixelReply(request))
            default: reply(FakeImageDecodeService.onePixelReply(request))
            }
        }
        withFakeClient(service, cachesResults: cachesResults) { body($0, $1) }
    }

    private func decodeSync(_ client: ImageDecodeClient, _ data: Data, options: ImageDecodeOptions = ImageDecodeOptions(), timeout: TimeInterval = 5) -> ImageDecodeResult? {
        let done = expectation(description: "decode"); var result: ImageDecodeResult?
        client.decode(data, options: options) { result = $0; done.fulfill() }
        wait(for: [done], timeout: timeout)
        return result
    }

    func testCoalescingCancellationAndIdentityIndexEviction() {
        fixture(.delayed(0.3), cachesResults: true) { client, service in
            let done = expectation(description: "identical"); done.expectedFulfillmentCount = 4
            for _ in 0 ..< 4 { client.decode(Data([9, 9, 9]), options: ImageDecodeOptions(maxPixelSize: 64)) { XCTAssertNotNil($0?.image); done.fulfill() } }
            wait(for: [done], timeout: 3); XCTAssertEqual(service.callCount, 1)
        }
        fixture(.delayed(0.3), cachesResults: true) { client, service in
            let prefetched = expectation(description: "prefetch"), drawn = expectation(description: "draw")
            client.prefetchBatch([(Data([5, 5]), ImageDecodeOptions(maxPixelSize: 64))]) { prefetched.fulfill() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { XCTAssertNotNil(client.decodeSynchronously(Data([5, 5]), options: ImageDecodeOptions(maxPixelSize: 64))?.image); drawn.fulfill() }
            wait(for: [prefetched, drawn], timeout: 3); XCTAssertEqual(service.callCount, 1)
        }
        fixture(.delayed(0.3), cachesResults: true) { client, service in
            let cancelled = expectation(description: "cancelled"), kept = expectation(description: "kept")
            let task = client.decodeWithRetry(Data([7, 7, 7]), options: ImageDecodeOptions(maxPixelSize: 64)) { XCTAssertNil($0?.image); cancelled.fulfill() }
            let other = client.decodeWithRetry(Data([7, 7, 7]), options: ImageDecodeOptions(maxPixelSize: 64)) { XCTAssertNotNil($0?.image); kept.fulfill() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { task.cancel() }
            wait(for: [cancelled, kept], timeout: 3); XCTAssertEqual(service.callCount, 1); withExtendedLifetime(other) {}
        }
        fixture(.delayed(0.3), cachesResults: true) { client, _ in
            let answered = expectation(description: "both"); answered.expectedFulfillmentCount = 2
            let tasks = (0 ..< 2).map { _ in client.decodeWithRetry(Data([8, 8, 8]), options: ImageDecodeOptions(maxPixelSize: 64)) { XCTAssertNil($0?.image); answered.fulfill() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { tasks.forEach { $0.cancel() } }
            wait(for: [answered], timeout: 3); XCTAssertEqual(client.admittedRequestCount, 0)
        }
        fixture(.silent, cachesResults: true) { client, _ in
            let done = expectation(description: "prefetch cancel")
            let task = client.cancellablePrefetchBatch([(Data([4, 4]), ImageDecodeOptions(maxPixelSize: 64))]) { done.fulfill() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { task.cancel() }
            wait(for: [done], timeout: 3)
        }
        fixture(.delayed(0), cachesResults: true) { client, service in
            let large = (0 ..< 100).map { makePhotoPayload($0, count: 300_000) }
            let small = (0 ..< 128).map { Data([200, UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)]) }
            let opt = ImageDecodeOptions(maxPixelSize: 64)
            for batch in [large, small] {
                let done = expectation(description: "batch")
                client.decodeBatch(batch.map { ($0, opt) }) { _ in done.fulfill() }
                wait(for: [done], timeout: 10)
            }
            let calls = service.callCount
            XCTAssertEqual(calls, 228); XCTAssertEqual(client.identityIndexCount, 0)
            for data in large { _ = decodeSync(client, data, options: opt) }
            XCTAssertEqual(100 - (service.callCount - calls), 0)
        }
    }

    func testPoisonedImportsPersistenceWarmSourceSiblingAndWebPPlayback() throws {
        fixture(.poisonFrame(0)) { client, service in
            onBackground(timeout: 5) {
                let data = Data([91])
                for compress in [false, true] {
                    XCTAssertNil(isolatedImportFile(data: data, compress: compress, fallbackTypeIdentifier: "public.tiff", client: client))
                    XCTAssertTrue(client.isPayloadPoisoned(data))
                }
            }
            XCTAssertEqual(service.callCount, 1)
        }
        for compress in [false, true] {
            fixture(.poisonConversion) { client, service in
                onBackground(timeout: 5) {
                    let data = Data([92])
                    XCTAssertNil(isolatedImportFile(data: data, compress: compress, fallbackTypeIdentifier: "public.tiff", client: client))
                    XCTAssertTrue(client.isPayloadPoisoned(data))
                    XCTAssertNil(isolatedImportFile(data: data, compress: compress, fallbackTypeIdentifier: "public.tiff", client: client.uncached()))
                }
                XCTAssertEqual(service.callCount, 2)
            }
        }
#if canImport(CoreGraphics)
        let pdf = try makeSimplePDF()
        fixture(.poisonFrame(0)) { client, service in
            let done = expectation(description: "poisoned pdf"); done.expectedFulfillmentCount = 2
            isolatedImage(data: pdf, client: client) { image in
                XCTAssertTrue(Thread.isMainThread); XCTAssertNil(image); XCTAssertTrue(client.isPayloadPoisoned(pdf))
                DispatchQueue.global().async { XCTAssertNil(isolatedImportCGImage(data: pdf, client: client)); XCTAssertNil(isolatedImportPixelSize(data: pdf, client: client)); done.fulfill() }
                done.fulfill()
            }
            wait(for: [done], timeout: 5); XCTAssertEqual(service.callCount, 1)
        }
#endif
        fixture(.poisonFrame(1), cachesResults: true) { client, service in
            onBackground(timeout: 5) {
                let data = Data([91])
                XCTAssertNotNil(client.decodeSynchronously(data)?.image)
                if case .terminalFailure = client.decodeSynchronouslyWithStatus(data, options: ImageDecodeOptions(frameIndex: 1)) {} else { XCTFail("must be terminal") }
                XCTAssertTrue(client.isPayloadPoisoned(data)); XCTAssertNil(client.decodeSynchronously(data)); XCTAssertNil(client.uncached().decodeSynchronously(data))
                XCTAssertNotNil(client.decodeSynchronously(Data([92]))?.image); XCTAssertNil(client.decodeSynchronously(data)); XCTAssertEqual(service.callCount, 3)
            }
        }
        fixture(.poisonFrame(1), cachesResults: true) { client, service in
            let data = Data(repeating: 98, count: 16 * 1024 * 1024), source = RemoteImageSource(data: data, client: client)
            onBackground(timeout: 5) { XCTAssertNotNil(remoteImageSourceCreateImageAtIndex(source, 0, nil)) }
            let measure = { () -> TimeInterval in let s = ProcessInfo.processInfo.systemUptime; for _ in 0 ..< 20 { XCTAssertNotNil(remoteImageSourceCreateImageAtIndex(source, 0, nil)) }; return ProcessInfo.processInfo.systemUptime - s }
            let baseline = measure()
            onBackground(timeout: 5) { XCTAssertNil(client.decodeSynchronously(Data([99]), options: ImageDecodeOptions(frameIndex: 1))) }
            XCTAssertLessThan(measure(), max(0.005, baseline * 10)); XCTAssertEqual(service.callCount, 2)
            onBackground(timeout: 5) { XCTAssertNil(client.decodeSynchronously(data, options: ImageDecodeOptions(frameIndex: 1))) }
            XCTAssertTrue(source.hasTerminalFailure); XCTAssertNil(remoteImageSourceCreateImageAtIndex(source, 0, nil)); XCTAssertNil(client.decodeSynchronously(data))
        }
        let delayed = expectation(description: "sibling pending")
        fixture(.poisonFrame(1), cachesResults: true, onHeld: { delayed.fulfill() }) { client, service in
            let completed = expectation(description: "late rejected"), poisoned = expectation(description: "bad attributed")
            let data = Data([97]), sibling = client.uncached()
            sibling.decode(data, options: ImageDecodeOptions(frameIndex: 2)) { XCTAssertNil($0); XCTAssertTrue(sibling.isPayloadPoisoned(data)); completed.fulfill() }
            wait(for: [delayed], timeout: 2)
            client.decode(data, options: ImageDecodeOptions(frameIndex: 1)) { XCTAssertNil($0); XCTAssertTrue(client.isPayloadPoisoned(data)); poisoned.fulfill() }
            wait(for: [poisoned], timeout: 10); service.releaseHeld(); wait(for: [completed], timeout: 10)
            XCTAssertTrue(client.isPayloadPoisoned(data)); XCTAssertNil(client.decodeSynchronously(data)); XCTAssertEqual(service.callCount, 2)
        }
        fixture(.poisonFrame(1)) { client, service in
            onBackground(timeout: 3) {
                guard let decoder = RemoteWebPImageDecoder(data: Data([95]), client: client) else { return XCTFail("metadata should open") }
                XCTAssertNil(decoder.frame(at: decoder.frameCount, decodeForDisplay: true)); XCTAssertFalse(decoder.hasTerminalFailure)
                XCTAssertNotNil(decoder.frame(at: 0, decodeForDisplay: true)?.image); XCTAssertNil(decoder.frame(at: 1, decodeForDisplay: true))
                XCTAssertTrue(decoder.hasTerminalFailure); XCTAssertNil(decoder.frame(at: 0, decodeForDisplay: true)); XCTAssertNil(decoder.frame(at: 1, decodeForDisplay: true))
                XCTAssertEqual(service.callCount, 3)
            }
        }
    }

    func testCanceledAttributionSourceStatesSingleHashAndSessionRecovery() {
        fixture(.busy(0)) { client, service in
            let hashes = Locked(0)
            client.payloadKeyForData = { XCTAssertFalse(Thread.isMainThread); hashes.withLock { $0 += 1 }; return ImageDecodeSessionState.key($0) }
            onBackground(timeout: 5) { XCTAssertNotNil(client.decodeSynchronously(Data(repeating: 98, count: 1024 * 1024))?.image) }
            XCTAssertEqual(hashes.current, 1); XCTAssertEqual(service.callCount, 1)
            let source = RemoteImageSource(data: Data([96]), client: client)
            onBackground(timeout: 3) { XCTAssertNotNil(remoteImageSourceCreateImageAtIndex(source, 0, nil)); XCTAssertNil(remoteImageSourceCreateImageAtIndex(source, 1, nil)); XCTAssertFalse(source.hasTerminalFailure) }
            XCTAssertEqual(service.callCount, 2)
        }
        fixture(.staggered) { client, service in
            onBackground(timeout: 2) {
                let s = ProcessInfo.processInfo.systemUptime
                XCTAssertNil(client.decodeSynchronously(Data([1]), isCancelled: { ProcessInfo.processInfo.systemUptime - s > 0.1 }))
                service.releaseHeld(with: .blamedCrash)
            }
            waitUntil(timeout: 5) { client.isPayloadPoisoned(Data([1])) }
            XCTAssertTrue(client.isPayloadPoisoned(Data([1]))); XCTAssertFalse(client.isPayloadPoisoned(Data([2]))); XCTAssertEqual(client.admittedRequestCount, 0)
        }
        fixture(.invalid) { client, service in
            let source = RemoteImageSource(data: Data([93]), client: client)
            onBackground(timeout: 3) {
                XCTAssertNil(remoteImageSourceCreateImageAtIndex(source, 0, nil)); XCTAssertTrue(source.hasTerminalFailure)
                XCTAssertNil(remoteImageSourceCreateImageAtIndex(source, 0, nil)); XCTAssertEqual(remoteImageSourceGetCount(source), 0); XCTAssertEqual(service.callCount, 1)
            }
        }
        fixture(.disconnectEach(2)) { client, service in
            let source = RemoteImageSource(data: Data([94]), client: client)
            onBackground(timeout: 5) {
                XCTAssertNil(remoteImageSourceCreateImageAtIndex(source, 0, nil)); XCTAssertFalse(source.hasTerminalFailure)
                XCTAssertNotNil(remoteImageSourceCreateImageAtIndex(source, 0, nil)); XCTAssertFalse(source.hasTerminalFailure); XCTAssertEqual(service.callCount, 3)
            }
        }

        let session = ImageDecodeSessionState(), data = Data([1, 2, 3])
        session.attribute(key: ImageDecodeSessionState.key(data))
        XCTAssertTrue(session.contains(Data([1, 2, 3]))); XCTAssertFalse(session.contains(Data([1, 2, 4])))
    }

    func testSynchronousDecodesFailAtOnceWhileACrashingHelperIsPaused() {
        let log = LogCollector(); ImageDecodeClient.defaultLog = { log.append($0) }
        defer { ImageDecodeClient.defaultLog = nil }
        fixture(.disconnect(1), limits: { $0.maximumLossesPerMinute = 1 }) { client, service in
            onBackground(timeout: 4) {
                for data in [Data([1]), Data([2])] {
                    let start = ProcessInfo.processInfo.systemUptime
                    if case .unavailable = client.decodeSynchronouslyWithStatus(data, timeout: 2) {} else { XCTFail("Expected unavailable") }
                    XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 0.5)
                }
            }
            XCTAssertEqual(service.callCount, 1); XCTAssertEqual(client.pendingTimeoutCount, 0)
            let tasks = (0 ..< ImageDecodeLimits.maximumQueued + 4).map { client.decodeWithRetry(Data([3, UInt8($0)])) { _ in } }
            waitUntil(timeout: 2) { client.admittedRequestCount == ImageDecodeLimits.maximumQueued }
            onBackground(timeout: 4) {
                let start = ProcessInfo.processInfo.systemUptime
                XCTAssertNil(client.decodeSynchronously(Data([4])))
                XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 0.5)
            }
            XCTAssertEqual(service.connectionCount, 1)
            withExtendedLifetime(tasks) {}
        }
        XCTAssertTrue(log.messages.contains { $0.contains("lost a request: connectionLost") })
        fixture(.disconnectEach(1)) { client, service in
            onBackground(timeout: 5) {
                XCTAssertNotNil(client.decodeSynchronously(Data([1]))?.image)
                for i in 2 ... 13 { XCTAssertNotNil(client.uncached().decodeSynchronously(Data([UInt8(i)]))?.image) }
            }
            XCTAssertEqual(service.callCount, 14); XCTAssertEqual(service.connectionCount, 2)
        }
    }

    func testAHelperThatNeverStartsFailsOneTimeRequestsAndKeepsRetryingTheOthers() {
        for backend in [StuckBackend(), StuckBackend(closes: true)] {
            let client = backend.client(), consumer = client.acquireVisibleConsumer()
            XCTAssertNil(decodeSync(client, Data([1]), timeout: 3)); XCTAssertEqual(client.admittedRequestCount, 0)
            waitUntil { backend.launches.current >= 1 }; XCTAssertGreaterThanOrEqual(backend.launches.current, 1)
            let task = client.decodeWithRetry(Data([2])) { XCTAssertNil($0) }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3)); XCTAssertEqual(client.admittedRequestCount, 1)
            task.cancel(); waitUntil { client.admittedRequestCount == 0 }; XCTAssertEqual(client.admittedRequestCount, 0)
            consumer.invalidate()
        }
    }

    func testAStuckDecodeIsBlamedAndQueuedWorkSurvives() {
        let service = FakeImageDecodeService(workers: 2)
        service.onDecode = { _, request, reply in if request.source.first != 1 { reply(FakeImageDecodeService.onePixelReply(request)) } }
        withFakeClient(service) { client, service in
            let stuck = expectation(description: "stuck fails"), others = expectation(description: "others decode"); others.expectedFulfillmentCount = 20
            client.decodeWithStatusForTest(Data([1])) { if case .terminalFailure = $0 {} else { XCTFail("Expected a terminal failure") }; stuck.fulfill() }
            for i in 2 ..< 22 { client.uncached().decode(Data([UInt8(i)])) { _ in } ; client.decode(Data([UInt8(i)])) { XCTAssertNotNil($0?.image); others.fulfill() } }
            wait(for: [stuck, others], timeout: ImageDecodeLimits.timeout + 3)
            XCTAssertTrue(client.isPayloadPoisoned(Data([1]))); XCTAssertFalse(client.isPayloadPoisoned(Data([2])))
            XCTAssertNotNil(decodeSync(client, Data([30]))?.image); XCTAssertEqual(service.connectionCount, 2)
        }
    }

    func testBatchOrderingDisconnectLoggingVisibilityPrewarmAndHeartbeats() {
        fixture(.staggered) { client, service in
            let first = expectation(description: "fast"), done = expectation(description: "done"), received = Locked<[Int]>([])
            client.decodeBatch([(Data([1]), ImageDecodeOptions()), (Data([2]), ImageDecodeOptions())], onResult: { i, r in
                XCTAssertNotNil(r?.image); received.withLock { $0.append(i); if $0.count == 1 { XCTAssertEqual(i, 1); first.fulfill() } }
            }, completion: { XCTAssertEqual(received.current, [1, 0]); done.fulfill() })
            wait(for: [first], timeout: 2); service.releaseHeld(); wait(for: [done], timeout: 2); XCTAssertEqual(service.callCount, 2)
        }
        fixture(.delayed(0.5)) { client, service in
            let done = expectation(description: "all"), sent = expectation(description: "small admitted")
            client.decodeBatch((1 ... 3).map { (Data([UInt8($0)]), ImageDecodeOptions()) } + [(Data([4]), ImageDecodeOptions(maxPixelSize: 64))]) { XCTAssertTrue($0.allSatisfy { $0?.image != nil }); done.fulfill() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { XCTAssertEqual(service.callCount, 4); sent.fulfill() }
            wait(for: [sent, done], timeout: 3)
        }
        fixture(.delayed(0.02)) { client, service in
            let first: [(Data, ImageDecodeOptions)] = (0 ..< 18).map { (Data(repeating: UInt8($0 + 1), count: (18 - $0) / 2 + 10), ImageDecodeOptions()) }
            let second = [(Data([19]), ImageDecodeOptions()), (Data([20]), ImageDecodeOptions())]
            let done = expectation(description: "ordered"); done.expectedFulfillmentCount = 2
            for values in [first, second] { client.decodeBatch(values, onResult: { i, r in XCTAssertNotNil(r?.image); XCTAssertEqual(r?.properties["input"] as? Int, Int(values[i].0.first!)) }, completion: { done.fulfill() }) }
            wait(for: [done], timeout: 2)
            let bySize = first.map(\.0).enumerated().sorted { ($0.element.count, $0.offset) < ($1.element.count, $1.offset) }
            XCTAssertEqual(service.receivedInputs, bySize.map { $0.element[0] } + [19, 20]); XCTAssertEqual(client.admittedRequestCount, 0); XCTAssertEqual(client.admittedRequestBytes, 0)
        }
        fixture(.disconnect(ImageDecodeLimits.maximumPending), workers: ImageDecodeLimits.maximumPending) { client, service in
            let done = expectation(description: "pending recover")
            client.decodeBatch((0 ..< ImageDecodeLimits.maximumPending).map { (Data([UInt8($0)]), ImageDecodeOptions()) }) {
                XCTAssertEqual($0.count, ImageDecodeLimits.maximumPending); XCTAssertTrue($0.allSatisfy { $0?.image != nil }); done.fulfill()
            }
            wait(for: [done], timeout: 3)
            XCTAssertEqual(service.connectionCount, 2); XCTAssertEqual(service.callCount, ImageDecodeLimits.maximumPending * 2)
        }
        fixture(.disconnect(1), limits: { $0.idleTime = 0.1 }) { client, service in
            let first = client.acquireVisibleConsumer(); var second: ImageDecodeConsumer? = client.acquireVisibleConsumer()
            waitUntil { service.warmUpCount == 1 }; XCTAssertEqual(service.warmUpCount, 1); XCTAssertEqual(service.callCount, 0)
            XCTAssertNotNil(decodeSync(client, Data([1]), timeout: 2)?.image)
            waitUntil { service.warmUpCount == 2 }; XCTAssertEqual(service.connectionCount, 2)
            first.invalidate(); first.invalidate()
            RunLoop.current.run(until: Date().addingTimeInterval(0.4)); XCTAssertNotNil(decodeSync(client, Data([2]))); XCTAssertEqual(service.connectionCount, 2)
            second = nil
            RunLoop.current.run(until: Date().addingTimeInterval(0.4)); XCTAssertNotNil(decodeSync(client, Data([3]))); XCTAssertEqual(service.connectionCount, 3)
            withExtendedLifetime(second) {}
        }
        fixture(.busy(0)) { client, service in
            client.prewarm(); waitUntil(timeout: 2) { service.warmUpCount == 1 }
            XCTAssertEqual(service.connectionCount, 1); XCTAssertEqual(service.warmUpCount, 1); XCTAssertEqual(service.callCount, 0)
        }
        fixture(.busy(5)) { client, service in
            XCTAssertNotNil(decodeSync(client, Data([1]))?.image)
            XCTAssertEqual(service.callCount, 6); XCTAssertEqual(service.connectionCount, 1); XCTAssertEqual(client.admittedRequestCount, 0)
        }
        fixture(.disconnect(2)) { client, service in
            let done = expectation(description: "unmarked retry"); done.expectedFulfillmentCount = 2
            client.log = { XCTAssertFalse($0.contains("failed while decoding payload")) }
            for v in 1 ... 2 { client.decode(Data([UInt8(v)])) { XCTAssertNotNil($0?.image); done.fulfill() } }
            wait(for: [done], timeout: 5); XCTAssertEqual(service.callCount, 4); XCTAssertEqual(service.connectionCount, 2); XCTAssertEqual(client.admittedRequestBytes, 0)
        }
    }

    func testAPictureThatFoundTheHelperBusyIsAlwaysAskedForAgain() {
        var answers = 0
        for round in 0 ..< 40 where answers == round {
            Thread.sleep(forTimeInterval: Double(round % 8) * 0.002)
            fixture(.busy(2)) { client, service in
                if decodeSync(client, Data([1]), timeout: 2)?.image != nil, service.callCount == 3 { answers += 1 }
            }
        }
        XCTAssertEqual(answers, 40)
    }

    func testCapacityWaitersCacheMissSpeedTimersDeinitAndUndispatchedCancellation() {
        fixture(.delayed(0.3)) { client, _ in
            let prefetched = expectation(description: "prefetch fills")
            client.prefetchBatch((0 ..< ImageDecodeLimits.maximumQueued).map { (Data([UInt8($0 % 200), 1]), ImageDecodeOptions()) }) { prefetched.fulfill() }
            XCTAssertEqual(client.admittedRequestCount, ImageDecodeLimits.maximumQueued)
            let drawn = expectation(description: "draw waits")
            DispatchQueue.global().async { XCTAssertNotNil(client.decodeSynchronously(Data([250]))?.image); drawn.fulfill() }
            wait(for: [drawn, prefetched], timeout: 15); XCTAssertEqual(client.admittedRequestCount, 0)
        }
        fixture(.delayed(0.05)) { client, _ in
            let done = expectation(description: "batch over cap"), count = ImageDecodeLimits.maximumQueued + 8
            client.decodeBatch((0 ..< count).map { (Data([UInt8($0 % 200), 2]), ImageDecodeOptions()) }) { XCTAssertEqual($0.count, count); XCTAssertTrue($0.allSatisfy { $0?.image != nil }); done.fulfill() }
            wait(for: [done], timeout: 15); XCTAssertEqual(client.admittedRequestCount, 0)
        }
        fixture(.delayed(1)) { client, _ in
            let done = expectation(description: "prefetch overflow")
            client.prefetchBatch((0 ..< ImageDecodeLimits.maximumQueued).map { (Data([UInt8($0 % 200), 3]), ImageDecodeOptions()) }) {}
            let s = ProcessInfo.processInfo.systemUptime
            client.prefetchBatch([(Data([251]), ImageDecodeOptions())]) { XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - s, 0.5); done.fulfill() }
            wait(for: [done], timeout: 5)
        }
        fixture(.delayed(1), workers: ImageDecodeLimits.maximumPending) { client, service in
            client.prefetchBatch((0 ..< ImageDecodeLimits.maximumQueued).map { (Data([UInt8($0 % 200), 4]), ImageDecodeOptions()) }) {}
            onBackground(timeout: 3) {
                let s = ProcessInfo.processInfo.systemUptime
                XCTAssertNil(client.decodeSynchronously(Data([252]), isCancelled: { ProcessInfo.processInfo.systemUptime - s > 0.1 }))
                XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - s, 0.5)
            }
            waitUntil(timeout: 12) { client.admittedRequestCount == 0 }
            XCTAssertEqual(client.admittedRequestCount, 0); XCTAssertFalse(service.receivedInputs.contains(252))
        }
        fixture(.delayed(0), cachesResults: true) { client, _ in
            let prefix = Data((0 ..< 64 * 1024).map { UInt8(truncatingIfNeeded: $0 &* 31) })
            func payload(_ i: UInt32) -> Data { prefix + Data([UInt8(i & 255), UInt8((i >> 8) & 255), UInt8((i >> 16) & 255), UInt8((i >> 24) & 255)]) }
            let filled = expectation(description: "cache filled")
            client.decodeBatch((0 ..< 128).map { (payload(UInt32($0)), ImageDecodeOptions()) }) { XCTAssertTrue($0.allSatisfy { $0 != nil }); filled.fulfill() }
            wait(for: [filled], timeout: 15); XCTAssertNotNil(client.decodeSynchronously(payload(5)))
            let misses = (1000 ..< 1060).map { payload(UInt32($0)) }, s = DispatchTime.now().uptimeNanoseconds
            for data in misses { XCTAssertNil(client.decodeSynchronously(data)) }
            XCTAssertLessThan(Double(DispatchTime.now().uptimeNanoseconds - s) / 1e9, cacheMissesTimeLimit)
        }
        fixture(.delayed(1000)) { client, _ in
            client.synchronousTimeout = 0.3
            onBackground(timeout: 5) { let s = ProcessInfo.processInfo.systemUptime; XCTAssertNil(client.decodeSynchronously(Data([7]))); XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - s, 2) }
        }
        let admission = ImageDecodeAdmission(maximumCount: 2, maximumBytes: 100); admission.waiting = 1
        XCTAssertNil(admission.reserve(cost: 1)); XCTAssertNotNil(admission.reserve(cost: 1, bypassingWaiters: true))
        admission.waiting = 0; XCTAssertNotNil(admission.reserve(cost: 1))

        fixture(.busy(Int.max)) { client, service in
            onBackground(timeout: 2) { let s = ProcessInfo.processInfo.systemUptime; XCTAssertNil(client.decodeSynchronously(Data([1]), isCancelled: { ProcessInfo.processInfo.systemUptime - s > 0.1 })) }
            waitUntil(timeout: 1) { client.admittedRequestCount == 0 }
            XCTAssertGreaterThan(service.callCount, 0); XCTAssertEqual(client.admittedRequestCount, 0)
        }
        withFakeClient(FakeImageDecodeService(workers: 1, holding: true)) { client, service in
            let first = client.decodeWithRetry(Data([1])) { _ in }
            waitUntil { service.callCount == 1 }
            let tasks = (0 ..< 16).map { i -> ImageDecodeTask in
                let task = client.decodeWithRetry(Data([2, UInt8(i)])) { XCTAssertNil($0) }
                task.cancel()
                return task
            }
            service.releaseHeld()
            XCTAssertNotNil(decodeSync(client, Data([9]), timeout: 3)); XCTAssertEqual(service.receivedInputs.last, 9); XCTAssertLessThanOrEqual(service.callCount, 3)
            withExtendedLifetime((first, tasks)) {}
        }

        let stuck = StuckBackend(closes: true).client(), total = ImageDecodeLimits.maximumQueued + 4
        let done = expectation(description: "every waiter fails"); done.expectedFulfillmentCount = total
        for i in 0 ..< total { stuck.decode(Data([1]), options: ImageDecodeOptions(maxPixelSize: 64 + i, probeOnly: true)) { XCTAssertNil($0); done.fulfill() } }
        wait(for: [done], timeout: 15); XCTAssertEqual(stuck.admittedRequestCount, 0)
    }

    func testClientDeinitCancelsPendingTimeoutsAndFailsWaiters() {
        let failed = expectation(description: "deinit fails waiter")
        var gotUnavailable = false, heldTask: ImageDecodeTask?
        weak var weakClient: ImageDecodeClient?
        var localClient: ImageDecodeClient? = StuckBackend().client(startupTime: 60)
        weakClient = localClient
        heldTask = localClient?.decodeWithStatus(Data([1]), options: ImageDecodeOptions(maxPixelSize: 32), timeout: 5) { if case .unavailable = $0 { gotUnavailable = true }; failed.fulfill() }
        waitUntil(timeout: 5) { (localClient?.pendingTimeoutCount ?? 0) > 0 }
        XCTAssertGreaterThan(localClient?.pendingTimeoutCount ?? 0, 0)
        localClient = nil
        waitUntil(timeout: 1) { weakClient == nil }
        XCTAssertNil(weakClient)
        wait(for: [failed], timeout: 2); XCTAssertTrue(gotUnavailable); withExtendedLifetime(heldTask) {}
    }
}

private extension ImageDecodeClient {
    func decodeWithStatusForTest(_ data: Data, completion: @escaping (ImageDecodeOutcome) -> Void) {
        let client = self
        DispatchQueue(label: "status").async { completion(client.decodeSynchronouslyWithStatus(data, timeout: 20)) }
    }
}
