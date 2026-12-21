import XCTest
import IOSurface
@testable import ImageDecodeXPC

final class ImageDecodeClientLifecycleTests: XCTestCase {
    private enum Behavior {
        case busy(Int), delayed(TimeInterval), disconnect(Int), silent, noHandshake, refusedSandbox
        case staggered, poisonFrame(Int), poisonConversion, disconnectEach(Int), disconnectTogether(Int), invalid
    }

    private func fixture(_ behavior: Behavior, cachesResults: Bool = false, onDelayed: (() -> Void)? = nil, attributeSlot: ((Int32) -> Void)? = nil, _ body: (ImageDecodeClient, FakeImageDecodeService) -> Void) {
        let service = FakeImageDecodeService()
        service.onPing = { count, reply in
            switch behavior {
            case .noHandshake: return
            case .refusedSandbox: reply(false)
            case .silent where count > 1: return
            default: reply(true)
            }
        }
        service.onDecode = { [weak service] call, data, options, slot, reply in
            switch behavior {
            case .poisonConversion where (options["probe"] as? Bool) != true: attributeSlot?(slot); NSXPCConnection.current()?.invalidate()
            case let .poisonFrame(frame) where (options["index"] as? NSNumber)?.intValue == frame: attributeSlot?(slot); NSXPCConnection.current()?.invalidate()
            case .invalid: reply(nil, nil, nil)
            case let .busy(count) where call <= count: reply(nil, nil, ["status": "busy"])
            case let .disconnectTogether(count) where call <= count: if call == count { service?.close() }
            case let .disconnectEach(count) where call <= count: NSXPCConnection.current()?.invalidate()
            case let .disconnect(count) where call <= count: if call == count { NSXPCConnection.current()?.invalidate() }
            case .silent: break
            default:
                let count: Int = { if case .poisonFrame = behavior { return 3 }; return 1 }()
                let type: String? = { if case .poisonConversion = behavior { return "public.tiff" }; return nil }()
                let send = { let r = FakeImageDecodeService.onePixelReply(data, options: options, count: count, type: type); reply(r.0, r.1, r.2) }
                if case .poisonFrame = behavior, (options["index"] as? NSNumber)?.intValue == 2 { service?.hold(send); onDelayed?() }
                else if case let .delayed(delay) = behavior { DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: send) }
                else if case .staggered = behavior, data.first == 1 { service?.hold(send) }
                else { send() }
            }
        }
        withFakeClient(service, cachesResults: cachesResults) { body($0, $1) }
    }

    private func poisonFixture(_ behavior: Behavior, cachesResults: Bool = false, onDelayed: (() -> Void)? = nil, _ body: (ImageDecodeClient, FakeImageDecodeService, @escaping (Int32?) -> Void) -> Void) {
        let mark = Locked<((Int32?) -> Void)?>(nil)
        fixture(behavior, cachesResults: cachesResults, onDelayed: onDelayed, attributeSlot: { mark.current?($0) }) { client, service in
            withPoisonBoard(for: client) { setter in mark.withLock { $0 = setter }; body(client, service, setter) }
        }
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
        poisonFixture(.poisonFrame(0)) { client, service, _ in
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
            poisonFixture(.poisonConversion) { client, service, _ in
                onBackground(timeout: 5) {
                    let data = Data([92])
                    XCTAssertNil(isolatedImportFile(data: data, compress: compress, fallbackTypeIdentifier: "public.tiff", client: client))
                    XCTAssertTrue(client.isPayloadPoisoned(data))
                    XCTAssertNil(isolatedImportFile(data: data, compress: compress, fallbackTypeIdentifier: "public.tiff", client: client.uncached()))
                }
                XCTAssertEqual(service.callCount, 2)
            }
        }
        let pdf = try makeSimplePDF()
        poisonFixture(.poisonFrame(0)) { client, service, _ in
            let done = expectation(description: "poisoned pdf"); done.expectedFulfillmentCount = 2
            isolatedImage(data: pdf, client: client) { image in
                XCTAssertTrue(Thread.isMainThread); XCTAssertNil(image); XCTAssertTrue(client.isPayloadPoisoned(pdf))
                DispatchQueue.global().async { XCTAssertNil(isolatedImportCGImage(data: pdf, client: client)); XCTAssertNil(isolatedImportPixelSize(data: pdf, client: client)); done.fulfill() }
                done.fulfill()
            }
            wait(for: [done], timeout: 5); XCTAssertEqual(service.callCount, 1)
        }
        poisonFixture(.poisonFrame(1), cachesResults: true) { client, service, _ in
            onBackground(timeout: 5) {
                let data = Data([91])
                XCTAssertNotNil(client.decodeSynchronously(data)?.image)
                if case .terminalFailure = client.decodeSynchronouslyWithStatus(data, options: ImageDecodeOptions(frameIndex: 1)) {} else { XCTFail("must be terminal") }
                XCTAssertTrue(client.isPayloadPoisoned(data)); XCTAssertNil(client.decodeSynchronously(data)); XCTAssertNil(client.uncached().decodeSynchronously(data))
                XCTAssertNotNil(client.decodeSynchronously(Data([92]))?.image); XCTAssertNil(client.decodeSynchronously(data)); XCTAssertEqual(service.callCount, 3)
            }
        }
        poisonFixture(.poisonFrame(1), cachesResults: true) { client, service, _ in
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
        poisonFixture(.poisonFrame(1), cachesResults: true, onDelayed: { delayed.fulfill() }) { client, service, _ in
            let completed = expectation(description: "late rejected"), poisoned = expectation(description: "bad attributed")
            let data = Data([97]), sibling = client.uncached()
            sibling.decode(data, options: ImageDecodeOptions(frameIndex: 2)) { XCTAssertNil($0); XCTAssertTrue(sibling.isPayloadPoisoned(data)); completed.fulfill() }
            wait(for: [delayed], timeout: 2)
            client.decode(data, options: ImageDecodeOptions(frameIndex: 1)) { XCTAssertNil($0); XCTAssertTrue(client.isPayloadPoisoned(data)); poisoned.fulfill() }
            wait(for: [poisoned], timeout: 2); service.releaseHeld(); wait(for: [completed], timeout: 2)
            XCTAssertTrue(client.isPayloadPoisoned(data)); XCTAssertNil(client.decodeSynchronously(data)); XCTAssertEqual(service.callCount, 2)
        }
        poisonFixture(.poisonFrame(1)) { client, service, _ in
            onBackground(timeout: 3) {
                guard let decoder = RemoteWebPImageDecoder(data: Data([95]), scale: 1, client: client) else { return XCTFail("metadata should open") }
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
        poisonFixture(.staggered) { client, service, markCulprit in
            onBackground(timeout: 2) {
                let s = ProcessInfo.processInfo.systemUptime
                XCTAssertNil(client.decodeSynchronously(Data([1]), isCancelled: { ProcessInfo.processInfo.systemUptime - s > 0.1 }))
                markCulprit(service.usedSlots.first); service.close()
            }
            waitUntil(timeout: 1) { client.isPayloadPoisoned(Data([1])) }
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
        for i in 0 ..< ImageDecodeSessionState.maximumLossesPerMinute { session.recordLoss(now: Double(i)) }
        XCTAssertEqual(session.connectionDelay(now: 8), 52); XCTAssertEqual(session.connectionDelay(now: 60), 0)
        XCTAssertTrue(session.contains(Data([1, 2, 3]))); XCTAssertFalse(session.contains(Data([1, 2, 4])))
        session.recordLoss(now: 60); XCTAssertGreaterThan(session.connectionDelay(now: 60), 0); XCTAssertTrue(session.contains(data))

        let healthy = ImageDecodeSessionState(); healthy.recordLoss(now: 0)
        let admitted = Locked(0)
        DispatchQueue.concurrentPerform(iterations: 64) { _ in if healthy.connectionDelay(now: 0) == 0 { admitted.withLock { $0 += 1 } } }
        XCTAssertEqual(admitted.current, 64)
        for t in 1 ... 120 { XCTAssertEqual(healthy.connectionDelay(now: Double(t)), 0) }
        healthy.recordLoss(now: 121); XCTAssertEqual(healthy.connectionDelay(now: 121), 0)

        let processes = ImageDecodeSessionState(), first = ImageDecodeProcessIdentity(pid: 41, generation: 1)
        for _ in 0 ..< 16 { processes.recordLoss(process: first, now: 0) }
        XCTAssertEqual(processes.connectionDelay(now: 0), 0)
        processes.recordLoss(process: ImageDecodeProcessIdentity(pid: 42, generation: 1), now: 1); XCTAssertEqual(processes.connectionDelay(now: 1), 0.25)
        processes.recordLoss(process: ImageDecodeProcessIdentity(pid: 41, generation: 2), now: 2); XCTAssertEqual(processes.connectionDelay(now: 2), 0.5)
        processes.recordLoss(process: first, now: 3); XCTAssertEqual(processes.connectionDelay(now: 3), 0); XCTAssertEqual(processes.connectionDelay(now: 62), 0)
        processes.recordLoss(process: first, now: 63); XCTAssertEqual(processes.connectionDelay(now: 63), 0)

        let window = ImageDecodeSessionState()
        for i in 0 ..< ImageDecodeSessionState.maximumLossesPerMinute { window.recordLoss(now: Double(i)) }
        for t in 8 ..< 60 { XCTAssertEqual(window.connectionDelay(now: Double(t)), Double(60 - t)) }
        for t in 60 ... 180 { XCTAssertEqual(window.connectionDelay(now: Double(t)), 0) }
        window.recordLoss(now: 181); XCTAssertEqual(window.connectionDelay(now: 181), 0)
        window.recordLoss(now: 182); XCTAssertEqual(window.connectionDelay(now: 182), 0.25); XCTAssertEqual(window.connectionDelay(now: 242), 0)
    }

    func testSynchronousPauseHandlingLossLoggingAndSharedInterruptions() {
        fixture(.busy(0)) { client, service in
            let now = ProcessInfo.processInfo.systemUptime
            for _ in 0 ..< ImageDecodeSessionState.maximumLossesPerMinute { client.session.recordLoss(now: now) }
            XCTAssertGreaterThan(client.session.connectionDelay(now: now), 50)
            onBackground(timeout: 4) {
                let s = ProcessInfo.processInfo.systemUptime
                if case .unavailable = client.decodeSynchronouslyWithStatus(Data([1]), timeout: 2) {} else { XCTFail("Expected unavailable") }
                XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - s, 0.3); XCTAssertEqual(service.callCount, 0)
            }
        }
        fixture(.busy(0)) { client, service in
            let now = ProcessInfo.processInfo.systemUptime
            client.session.recordLoss(now: now); client.session.recordLoss(now: now)
            XCTAssertGreaterThan(client.session.connectionDelay(now: now), 0)
            onBackground(timeout: 4) {
                XCTAssertNotNil(client.decodeSynchronouslyWithStatus(Data([1]), timeout: 2).result?.image)
                XCTAssertEqual(client.pendingTimeoutCount, 0); XCTAssertEqual(service.callCount, 1)
            }
        }
        let lossLog = LogCollector(); ImageDecodeClient.defaultLog = { lossLog.append($0) }
        defer { ImageDecodeClient.defaultLog = nil }
        fixture(.disconnect(1)) { client, service in
            let past = ProcessInfo.processInfo.systemUptime - 30
            for _ in 0 ..< ImageDecodeSessionState.maximumLossesPerMinute - 1 { client.session.recordLoss(now: past) }
            XCTAssertEqual(client.session.connectionDelay(now: ProcessInfo.processInfo.systemUptime), 0)
            onBackground(timeout: 4) {
                let s = ProcessInfo.processInfo.systemUptime
                if case .unavailable = client.decodeSynchronouslyWithStatus(Data([1]), timeout: 2) {} else { XCTFail("Expected unavailable") }
                XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - s, 0.5); XCTAssertEqual(service.callCount, 1)
            }
        }
        XCTAssertTrue(lossLog.messages.contains { $0.contains("ImageDecodeService lost generation=") && $0.contains("phase=ready") })
        XCTAssertTrue(lossLog.messages.contains { $0.contains("loss budget pauses reconnects") })
        XCTAssertTrue(lossLog.messages.contains { $0.contains("failing 1 synchronous requests") })

        let refusalLog = LogCollector(); ImageDecodeClient.defaultLog = { refusalLog.append($0) }
        fixture(.refusedSandbox) { client, _ in XCTAssertNil(decodeSync(client.uncached(), Data([1]), timeout: 3)) }
        XCTAssertTrue(refusalLog.messages.contains { $0.contains("refused its sandbox check generation=") })

        fixture(.disconnectEach(1)) { client, service in
            onBackground(timeout: 5) {
                let deadline = ProcessInfo.processInfo.systemUptime + 4, cancel = { ProcessInfo.processInfo.systemUptime >= deadline }
                XCTAssertNotNil(client.decodeSynchronously(Data([1]), isCancelled: cancel)?.image)
                for i in 2 ... 13 { XCTAssertNotNil(client.uncached().decodeSynchronously(Data([UInt8(i)]), isCancelled: cancel)?.image) }
                XCTAssertEqual(service.callCount, 14); XCTAssertEqual(service.connectionCount, 14)
            }
        }
        fixture(.disconnectTogether(8)) { client, service in
            let clients = (0 ..< 8).map { _ in client.uncached() }
            let recovered = expectation(description: "shared loss"); recovered.expectedFulfillmentCount = 8
            let tasks = clients.enumerated().map { i, d in d.decodeWithStatus(Data([UInt8(i + 1)]), timeout: 2) { XCTAssertNotNil($0.result?.image); recovered.fulfill() } }
            wait(for: [recovered], timeout: 3); XCTAssertEqual(service.callCount, 16); XCTAssertEqual(service.connectionCount, 16)
            withExtendedLifetime((clients, tasks)) {}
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
            let first = (0 ..< 18).map { (Data(repeating: UInt8($0 + 1), count: (18 - $0) / 2 + 10), ImageDecodeOptions()) }
            let second = [(Data([19]), ImageDecodeOptions()), (Data([20]), ImageDecodeOptions())]
            let done = expectation(description: "ordered"); done.expectedFulfillmentCount = 2
            for values in [first, second] { client.decodeBatch(values, onResult: { i, r in XCTAssertNotNil(r?.image); XCTAssertEqual(r?.properties["input"] as? Int, Int(values[i].0.first!)) }, completion: { done.fulfill() }) }
            wait(for: [done], timeout: 2)
            let expected = first.enumerated().sorted { $0.element.0.count == $1.element.0.count ? $0.offset < $1.offset : $0.element.0.count < $1.element.0.count }.map { $0.element.0.first! } + [19, 20]
            XCTAssertEqual(service.receivedInputs, expected); XCTAssertEqual(client.admittedRequestCount, 0); XCTAssertEqual(client.admittedRequestBytes, 0)
        }
        fixture(.disconnect(ImageDecodeLimits.maximumPending)) { client, service in
            let collector = LogCollector(); client.log = { collector.append($0) }
            let done = expectation(description: "pending recover")
            client.decodeBatch((0 ..< ImageDecodeLimits.maximumPending).map { (Data([UInt8($0)]), ImageDecodeOptions()) }) {
                XCTAssertEqual($0.count, ImageDecodeLimits.maximumPending); XCTAssertTrue($0.allSatisfy { $0?.image != nil }); done.fulfill()
            }
            wait(for: [done], timeout: 3)
            let errors = collector.messages.filter { $0.contains("connection failed:") }
            XCTAssertLessThanOrEqual(errors.count, 1)
            for error in errors { XCTAssertTrue(error.contains("generation=1 phase=decode")) }
            XCTAssertEqual(service.connectionCount, 2); XCTAssertEqual(service.callCount, ImageDecodeLimits.maximumPending * 2)
        }
        fixture(.disconnect(1)) { client, service in
            XCTAssertNotNil(decodeSync(client, Data([1]), timeout: 2)?.image)
            let times = service.connectionTimes; XCTAssertEqual(times.count, 2)
            if times.count == 2 { XCTAssertLessThan(times[1] - times[0], 0.2) }
            XCTAssertEqual(ImageDecodeClient.reconnectDelay(after: 1), 0); XCTAssertEqual(ImageDecodeClient.reconnectDelay(after: 2), 0.25)
            XCTAssertEqual(ImageDecodeClient.reconnectDelay(after: 3), 0.5); XCTAssertEqual(ImageDecodeClient.reconnectDelay(after: 100), 8)
        }
        fixture(.disconnect(1)) { client, service in
            let first = client.acquireVisibleConsumer(); var second: ImageDecodeConsumer? = client.acquireVisibleConsumer()
            XCTAssertNotNil(decodeSync(client, Data([1]), timeout: 2)?.image)
            first.invalidate(); first.invalidate(); second = nil
            waitUntil(timeout: 1) { service.visibleStates.last == false }
            XCTAssertEqual(service.visibleStates.last, false); XCTAssertGreaterThanOrEqual(service.visibleStates.filter { $0 }.count, 2)
            withExtendedLifetime(second) {}
        }
        fixture(.noHandshake) { client, service in
            client.responseTimeout = 0.05; let consumer = client.acquireVisibleConsumer()
            XCTAssertNil(decodeSync(client, Data([1]), timeout: 2)); XCTAssertEqual(service.connectionCount, 2)
            consumer.invalidate(); RunLoop.current.run(until: Date().addingTimeInterval(0.5)); XCTAssertEqual(service.connectionCount, 2)
        }
        fixture(.refusedSandbox) { client, service in
            let consumer = client.acquireVisibleConsumer()
            XCTAssertNil(decodeSync(client, Data([1]), timeout: 2))
            RunLoop.current.run(until: Date().addingTimeInterval(0.35)); XCTAssertEqual(service.connectionCount, 1); consumer.invalidate()
        }
        fixture(.busy(0)) { client, service in
            client.prewarm(); waitUntil(timeout: 2) { service.pingCount == 1 }
            XCTAssertEqual(service.connectionCount, 1); XCTAssertEqual(service.pingCount, 1); XCTAssertEqual(service.callCount, 0)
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
        fixture(.delayed(ImageDecodeLimits.timeout + 0.3)) { client, service in
            XCTAssertNotNil(decodeSync(client, Data([1]), timeout: ImageDecodeLimits.timeout + 3)?.image)
            XCTAssertEqual(service.callCount, 1); XCTAssertEqual(service.connectionCount, 1); XCTAssertGreaterThan(service.pingCount, 2)
        }
        fixture(.silent) { client, service in
            client.heartbeatInterval = 0.02; client.responseTimeout = 0.1
            client.log = { XCTAssertFalse($0.contains("failed while decoding payload")) }
            XCTAssertNil(decodeSync(client, Data([1]), timeout: 3)); XCTAssertEqual(service.connectionCount, 2); XCTAssertEqual(client.admittedRequestCount, 0)
        }
        fixture(.noHandshake) { client, service in
            client.responseTimeout = 0.1
            XCTAssertNil(decodeSync(client, Data([1]), timeout: 3)); XCTAssertEqual(service.connectionCount, 2); XCTAssertEqual(client.admittedRequestCount, 0)
        }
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
        fixture(.delayed(1)) { client, service in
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
            let misses = (1000 ..< 1060).map { payload(UInt32($0)) }, s = ProcessInfo.processInfo.systemUptime
            for data in misses { XCTAssertNil(client.decodeSynchronously(data)) }
            XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - s, 0.002)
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
        fixture(.delayed(0.4)) { client, service in
            let done = expectation(description: "slot not reused early")
            DispatchQueue.global().async {
                let s = ProcessInfo.processInfo.systemUptime
                XCTAssertNil(client.decodeSynchronously(Data([1]), isCancelled: { ProcessInfo.processInfo.systemUptime - s > 0.1 }))
                client.decode(Data([2])) { XCTAssertNotNil($0?.image); done.fulfill() }
            }
            wait(for: [done], timeout: 2); XCTAssertEqual(service.usedSlots.count, 2); XCTAssertNotEqual(service.usedSlots.first, service.usedSlots.last)
        }
        fixture(.delayed(0)) { client, service in
            client.heartbeatInterval = 0.05; client.responseTimeout = 0.5
            XCTAssertNotNil(decodeSync(client, Data([1]), timeout: 2)?.image)
            XCTAssertFalse(client.hasPendingIdleTimers); Thread.sleep(forTimeInterval: 0.1); XCTAssertEqual(service.pingCount, 1)
        }

        withFakeClient(.fixed(pixels: nil, metadata: ["width": 1, "height": 1, "count": 1, "orientation": 1, "properties": [:], "type": "public.png"]), disableBoard: false) { client, service in
            client.progressTimeout = 30
            XCTAssertNotNil(decodeSync(client, Data([1]), options: ImageDecodeOptions(maxPixelSize: 64, probeOnly: true)))
            let callsBefore = service.callCount
            let tasks = (0 ..< 16).map { i -> ImageDecodeTask in
                let t = client.decodeWithRetry(Data([1]), options: ImageDecodeOptions(maxPixelSize: 64 + i, probeOnly: true)) { _ in }
                t.cancel(); return t
            }
            XCTAssertNotNil(decodeSync(client, Data([1]), options: ImageDecodeOptions(maxPixelSize: 99, probeOnly: true), timeout: 3))
            withExtendedLifetime(tasks) {}; XCTAssertEqual(service.callCount - callsBefore, 1)
        }

        withFakeClient(.unsandboxed, disableBoard: false) { client, service in
            let total = ImageDecodeLimits.maximumQueued + 4, done = expectation(description: "sandbox refusal waiters"); done.expectedFulfillmentCount = total
            for i in 0 ..< total { client.decode(Data([1]), options: ImageDecodeOptions(maxPixelSize: 64 + i, probeOnly: true)) { XCTAssertNil($0); done.fulfill() } }
            wait(for: [done], timeout: 5); RunLoop.current.run(until: Date().addingTimeInterval(0.1)); XCTAssertEqual(service.connectionCount, 1)
        }
    }

    func testClientDeinitCancelsPendingTimeoutsAndFailsWaiters() {
        let holding = FakeImageDecodeService.holding, listener = NSXPCListener.anonymous()
        holding.onPing = { _, _ in }
        listener.delegate = holding; listener.resume(); defer { holding.close(); listener.invalidate() }
        let endpoint = listener.endpoint, failed = expectation(description: "deinit fails waiter")
        var gotUnavailable = false, heldTask: ImageDecodeTask?
        weak var weakClient: ImageDecodeClient?
        var localClient: ImageDecodeClient? = ImageDecodeClient(cachesResults: false) { NSXPCConnection(listenerEndpoint: endpoint) }
        weakClient = localClient
        heldTask = localClient?.decodeWithStatus(Data([1]), options: ImageDecodeOptions(maxPixelSize: 32), timeout: 5) { if case .unavailable = $0 { gotUnavailable = true }; failed.fulfill() }
        waitUntil(timeout: 1) { (localClient?.pendingTimeoutCount ?? 0) > 0 }
        XCTAssertGreaterThan(localClient?.pendingTimeoutCount ?? 0, 0)
        localClient = nil
        XCTAssertNil(weakClient)
        wait(for: [failed], timeout: 2); XCTAssertTrue(gotUnavailable); withExtendedLifetime(heldTask) {}
    }
}
