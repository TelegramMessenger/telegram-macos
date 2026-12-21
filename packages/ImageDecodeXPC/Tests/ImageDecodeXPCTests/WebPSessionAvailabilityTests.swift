import XCTest
import ImageDecodeNative
import IOSurface
@testable import ImageDecodeXPC
@testable import ImageDecodeServer

final class WebPSessionAvailabilityTests: XCTestCase {
    private func fixture(onRequest: (() -> Void)? = nil, _ body: (ImageDecodeClient, FakeImageDecodeService, @escaping (Int) -> Void) -> Void) {
        let service = FakeImageDecodeService()
        let replies = Locked<[FakeImageDecodeService.Reply]>([])
        service.onDecode = { _, _, _, _, reply in
            replies.withLock { $0.append(reply) }
            onRequest?()
        }
        let release: (Int) -> Void = { admitted in
            let current = replies.withLock { let r = $0; $0.removeAll(); return r }
            for (index, reply) in current.enumerated() {
                if index < admitted {
                    reply(nil, nil, ["width": 32, "height": 32, "count": 2, "orientation": 1, "properties": [:]])
                } else {
                    reply(nil, nil, ["status": "busy"])
                }
            }
        }
        withFakeClient(service) { client, service in body(client, service, release) }
    }

    private func sessionOptions() throws -> DecodeOptions {
        var options = ImageDecodeOptions(maxPixelSize: 32, probeOnly: true, format: .webP)
        options.webPSession = true
        return try XCTUnwrap(DecodeOptions(options.dictionary))
    }

    func testTwentyFourWebPPreparationsYieldThreeInitializationWorkersAndReturnBusy() {
        let requests = expectation(description: "all WebP probes sent"); requests.expectedFulfillmentCount = 24
        fixture(onRequest: { requests.fulfill() }) { client, _, release in
            let completed = expectation(description: "all WebP probes return"); completed.expectedFulfillmentCount = 24
            let unrelated = expectation(description: "unrelated workers free"); unrelated.expectedFulfillmentCount = 2
            let workers = OperationQueue(); workers.maxConcurrentOperationCount = 3
            let state = Locked<(tasks: [ImageDecodeTask], ready: Int, busy: Int)>(([], 0, 0))
            for index in 0 ..< 24 {
                workers.addOperation {
                    let task = RemoteWebPImageDecoder.prepare(data: Data([UInt8(index)]), scale: 1, client: client) { result in
                        state.withLock {
                            switch result {
                            case .ready: $0.ready += 1
                            case .busy: $0.busy += 1
                            default: XCTFail("Expected admission or retryable busy")
                            }
                        }
                        completed.fulfill()
                    }
                    state.withLock { $0.tasks.append(task) }
                }
            }
            for _ in 0 ..< 2 { workers.addOperation { unrelated.fulfill() } }
            wait(for: [unrelated, requests], timeout: 1)
            release(16)
            wait(for: [completed], timeout: 1)
            let final = state.current
            XCTAssertEqual(final.ready, 16)
            XCTAssertEqual(final.busy, 8)
            withExtendedLifetime(final.tasks) {}
        }
    }

    func testPreparationCancellationBoundedTimeoutAttributionAndDedicatedClientRelease() {
        let cancelSent = expectation(description: "probe sent")
        fixture(onRequest: { cancelSent.fulfill() }) { client, _, release in
            let cancelled = expectation(description: "cancelled probe")
            let task = RemoteWebPImageDecoder.prepare(data: Data([1]), scale: 1, client: client) {
                if case .unavailable = $0 {} else { XCTFail("Cancelled preparation published a result") }
                cancelled.fulfill()
            }
            wait(for: [cancelSent], timeout: 1)
            task.cancel()
            wait(for: [cancelled], timeout: 1)
            release(1)
            withExtendedLifetime(task) {}
        }

        fixture { client, _, _ in
            let completed = expectation(description: "bounded probe")
            let start = ProcessInfo.processInfo.systemUptime
            let task = RemoteWebPImageDecoder.prepare(data: Data([1]), scale: 1, client: client, timeout: 0.1) {
                if case .busy = $0 {} else { XCTFail("Expected retryable busy after deadline") }
                completed.fulfill()
            }
            wait(for: [completed], timeout: 1)
            XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 0.8)
            XCTAssertFalse(client.isPayloadPoisoned(Data([1])))
            withExtendedLifetime(task) {}
        }

        let timedSent = expectation(description: "probe sent")
        fixture(onRequest: { timedSent.fulfill() }) { client, service, _ in
            withPoisonBoard(for: client) { markCulprit in
                let timedOut = expectation(description: "probe deadline")
                let task = RemoteWebPImageDecoder.prepare(data: Data([31]), scale: 1, client: client, timeout: 0.05) {
                    if case .busy = $0 {} else { XCTFail("Expected retryable deadline") }
                    timedOut.fulfill()
                }
                wait(for: [timedSent, timedOut], timeout: 1)
                let attributed = expectation(description: "watchdog marker observed after caller timeout")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    markCulprit(service.usedSlots.first)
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

        let dedicatedSent = expectation(description: "dedicated probe sent")
        fixture(onRequest: { dedicatedSent.fulfill() }) { client, service, release in
            var dedicated: ImageDecodeClient? = client.uncached()
            weak var retained = dedicated
            let completed = expectation(description: "caller cancelled")
            let task = dedicated!.decodeWithStatus(Data([33]), options: ImageDecodeOptions(probeOnly: true)) {
                if case .unavailable = $0 {} else { XCTFail("Expected cancellation") }
                completed.fulfill()
            }
            wait(for: [dedicatedSent], timeout: 1)
            task.cancel()
            wait(for: [completed], timeout: 1)
            dedicated = nil
            XCTAssertNotNil(retained)
            XCTAssertEqual(retained?.admittedRequestCount, 0)
            let disconnected = expectation(description: "client released after late reply")
            service.onDisconnect = { disconnected.fulfill() }
            release(1)
            wait(for: [disconnected], timeout: 1)
            XCTAssertNil(retained)
            XCTAssertFalse(client.isPayloadPoisoned(Data([33])))
            withExtendedLifetime(task) {}
        }
    }

    func testStaticAndAnimatedWebPSessionEvictionAndBufferRelease() throws {
        let staticData = try makeAnimatedWebP(animated: false)
        let decoder = try XCTUnwrap(ImageDecodeWebP(data: staticData))
        let metadataBytes = decoder.nativeAllocationBytes
        let first = try XCTUnwrap(decoder.createFrame(at: 0)), second = try XCTUnwrap(decoder.createFrame(at: 0))
        XCTAssertEqual(decoder.nativeAllocationBytes, metadataBytes)
        XCTAssertEqual(decoder.decodedFrameCount, 1)
        XCTAssertNil(decoder.createFrame(at: 1))
        XCTAssertEqual(try XCTUnwrap(first.dataProvider?.data as Data?), try XCTUnwrap(second.dataProvider?.data as Data?))

        let options = try sessionOptions()
        var now: TimeInterval = 0
        let staticSessions = (0 ..< 16).map { _ in ImageDecodeEngine.SourceSession(clock: { now }) }
        for session in staticSessions { XCTAssertEqual(ImageDecodeEngine.decode(staticData, options: options, session: session)?.2["count"] as? Int, 1); now += 0.01 }
        XCTAssertNotNil(ImageDecodeEngine.decode(staticData, options: options, session: staticSessions[0]))
        XCTAssertEqual(ImageDecodeEngine.decode(staticData, options: options, session: ImageDecodeEngine.SourceSession(clock: { now }))?.2["count"] as? Int, 1)
        XCTAssertNotNil(ImageDecodeEngine.decode(staticData, options: options, session: staticSessions[0]))
        XCTAssertEqual(staticSessions[0].creationCount, 1)
        XCTAssertNotNil(ImageDecodeEngine.decode(staticData, options: options, session: staticSessions[1]))
        XCTAssertEqual(staticSessions[1].creationCount, 2)
        withExtendedLifetime(staticSessions) {}

        let animatedData = try makeAnimatedWebP(animated: true)
        now = 0
        let animatedSessions = (0 ..< 16).map { _ in ImageDecodeEngine.SourceSession(clock: { now }) }
        for session in animatedSessions { XCTAssertNotNil(ImageDecodeEngine.decode(animatedData, options: options, session: session)) }
        let next = ImageDecodeEngine.SourceSession(clock: { now })
        XCTAssertEqual(ImageDecodeEngine.decode(animatedData, options: options, session: next)?.2["status"] as? String, "busy")
        now = 1.1
        XCTAssertNotNil(ImageDecodeEngine.decode(animatedData, options: options, session: animatedSessions[0]))
        XCTAssertEqual(ImageDecodeEngine.decode(animatedData, options: options, session: next)?.2["count"] as? Int, 2)
        XCTAssertNotNil(ImageDecodeEngine.decode(animatedData, options: options, session: animatedSessions[0]))
        XCTAssertEqual(animatedSessions[0].creationCount, 1)
        withExtendedLifetime(animatedSessions) {}
    }
}
