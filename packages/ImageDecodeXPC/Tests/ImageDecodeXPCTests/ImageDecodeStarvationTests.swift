import XCTest
import IOSurface
@testable import ImageDecodeXPC

final class ImageDecodeStarvationTests: XCTestCase {
    private func fixture(delay: TimeInterval = 0, busyDuration: TimeInterval = 0, _ body: (ImageDecodeClient, FakeImageDecodeService, NSXPCListenerEndpoint) -> Void) {
        let service = FakeImageDecodeService.holding
        let busyUntil = busyDuration > 0 ? ProcessInfo.processInfo.systemUptime + busyDuration : 0
        let workers = OperationQueue()
        workers.maxConcurrentOperationCount = 2
        service.onDecode = { [weak service] _, data, options, _, reply in
            if ProcessInfo.processInfo.systemUptime < busyUntil { reply(nil, nil, ["status": "busy"]); return }
            let send = { let r = FakeImageDecodeService.onePixelReply(data, options: options); reply(r.0, r.1, r.2) }
            if delay > 0 {
                workers.addOperation { Thread.sleep(forTimeInterval: delay); send() }
            } else if service?.isHolding() == true {
                service?.hold(send)
            } else {
                send()
            }
        }
        withFakeClient(service) { client, service, endpoint in body(client, service, endpoint) }
    }

    func testHealthyTwoWorkerServiceCompletesSecondConnectionAfterTenSecondsOfQueueing() {
        fixture(delay: 4) { client, service, _ in
            let first = expectation(description: "18 four-second decodes")
            client.decodeBatch((0 ..< 18).map { (Data([UInt8($0)]), ImageDecodeOptions()) }) {
                XCTAssertEqual($0.compactMap { $0?.image }.count, 18); first.fulfill()
            }
            waitUntil(timeout: 3) { service.callCount >= 16 }
            XCTAssertGreaterThanOrEqual(service.callCount, 16)
            let second = client.uncached(), done = expectation(description: "B receives pixels")
            let start = ProcessInfo.processInfo.systemUptime
            second.log = { XCTAssertFalse($0.contains("progress watchdog"), $0) }
            second.decode(Data([250])) { XCTAssertNotNil($0?.image); XCTAssertGreaterThan(ProcessInfo.processInfo.systemUptime - start, 10); done.fulfill() }
            wait(for: [done, first], timeout: 48)
            XCTAssertEqual(service.connectionCount, 2)
        }
    }

    func testBusyRepliesAndExternalHeartbeatsKeepProgressAlive() {
        fixture(busyDuration: 1.6) { client, service, _ in
            client.progressTimeout = 0.6
            service.releaseHeld()
            let done = expectation(description: "busy eventually replies")
            client.decode(Data([1])) { XCTAssertNotNil($0?.image); done.fulfill() }
            wait(for: [done], timeout: 4)
            XCTAssertEqual(service.connectionCount, 1)
        }
        let service = FakeImageDecodeService.fixed(pixels: nil, metadata: ["status": "busy"])
        let first = ImageDecodeServiceTransport(service), second = ImageDecodeServiceTransport(service)
        var initial: UInt64 = 0
        second.pingProgress { _, completed in initial = completed }
        let counterDone = expectation(description: "busy advances counter")
        first.decode(Data([1]), options: [:], slot: 0) { _, _, metadata in
            XCTAssertEqual(metadata?["status"] as? String, "busy")
            second.pingProgress { _, completed in
                XCTAssertGreaterThan(completed, initial)
                second.pingProgress { _, unchanged in XCTAssertEqual(unchanged, completed) }
            }
            counterDone.fulfill()
        }
        wait(for: [counterDone], timeout: 1)

        fixture { client, service, endpoint in
            client.progressTimeout = 0.3; client.heartbeatInterval = 0.025
            let external = NSXPCConnection(listenerEndpoint: endpoint)
            external.remoteObjectInterface = ImageDecodeLimits.interface()
            external.resume()
            defer { external.invalidate() }
            let proxy = external.remoteObjectProxyWithErrorHandler { XCTFail("\($0)") } as! ImageDecodeServiceXPC
            let replies = expectation(description: "external replies"); replies.expectedFulfillmentCount = 8
            for index in 0 ..< 8 { DispatchQueue.main.asyncAfter(deadline: .now() + Double(index) * 0.1) { proxy.memory { _ in replies.fulfill() } } }
            let decoded = expectation(description: "heartbeat keeps alive")
            client.decode(Data([1])) { XCTAssertNotNil($0?.image); decoded.fulfill() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { service.releaseHeld() }
            wait(for: [replies, decoded], timeout: 2)
            XCTAssertEqual(service.connectionCount, 2)
        }
    }

    func testWatchdogWaitsForReplyWorkerPreservesQueuedWorkAndChargesSharedLoss() {
        fixture { client, service, _ in
            let sibling = client.uncached()
            let occupied = expectation(description: "32 drain"); occupied.expectedFulfillmentCount = 2
            for current in [client, sibling] { current.decodeBatch((0 ..< 16).map { (Data([UInt8($0)]), ImageDecodeOptions()) }) { _ in occupied.fulfill() } }
            waitUntil(timeout: 3) { service.callCount >= 32 }
            let queued = client.uncached()
            queued.progressTimeout = 0.15
            queued.log = { XCTAssertFalse($0.contains("progress watchdog"), $0) }
            let done = expectation(description: "queued survives")
            queued.decode(Data([250])) { XCTAssertNotNil($0?.image); done.fulfill() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { service.releaseHeld() }
            wait(for: [done, occupied], timeout: 3)
            XCTAssertEqual(service.connectionCount, 3)
        }
        fixture { client, service, _ in
            client.progressTimeout = 0.15
            let done = expectation(description: "batch recovers")
            client.decodeBatch((0 ..< 136).map { (Data([UInt8($0)]), ImageDecodeOptions()) }) { XCTAssertEqual($0.compactMap { $0?.image }.count, 136); done.fulfill() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { service.releaseHeld() }
            wait(for: [done], timeout: 4)
            XCTAssertEqual(client.admittedRequestCount, 0)
        }
        fixture { client, service, _ in
            client.progressTimeout = 0.15
            let failed = expectation(description: "16 dispatched fail"); failed.expectedFulfillmentCount = 16
            let recovered = expectation(description: "120 unsent survive"); recovered.expectedFulfillmentCount = 120
            for index in 0 ..< 136 {
                client.decode(Data([UInt8(index)])) { result in
                    if index < 16 { XCTAssertNil(result); failed.fulfill() } else { XCTAssertNotNil(result?.image); recovered.fulfill() }
                }
            }
            wait(for: [failed], timeout: 2)
            service.releaseHeld()
            wait(for: [recovered], timeout: 3)
            XCTAssertEqual(client.admittedRequestCount, 0)
            XCTAssertEqual(service.connectionCount, 2)
        }
        fixture { client, service, _ in
            client.progressTimeout = 0.15
            let clients = (0 ..< 8).map { _ in client.uncached() }
            let reset = expectation(description: "eight reset once"); reset.expectedFulfillmentCount = 8
            for current in clients { current.decode(Data([1])) { XCTAssertNil($0); reset.fulfill() } }
            wait(for: [reset], timeout: 3)
            service.releaseHeld()
            let recovered = expectation(description: "backoff expires")
            client.decode(Data([2])) { XCTAssertNotNil($0?.image); recovered.fulfill() }
            wait(for: [recovered], timeout: 3)
            withExtendedLifetime(clients) {}
        }
    }

    func testTwoHundredGlobalSynchronousDecodesCompleteWithoutPoolStarvation() {
        fixture { client, service, _ in
            let done = expectation(description: "200 sync decodes"); done.expectedFulfillmentCount = 200
            let successes = Locked(0)
            let start = ProcessInfo.processInfo.systemUptime
            for index in 0 ..< 200 {
                DispatchQueue.global(qos: .userInitiated).async {
                    if client.decodeSynchronously(Data([UInt8(index)]), isCancelled: { ProcessInfo.processInfo.systemUptime - start > 8 })?.image != nil {
                        successes.withLock { $0 += 1 }
                    }
                    done.fulfill()
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { service.releaseHeld() }
            wait(for: [done], timeout: 10)
            XCTAssertEqual(successes.current, 200)
            XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 6)
            XCTAssertEqual(client.admittedRequestCount, 0)
            XCTAssertEqual(client.admittedRequestBytes, 0)
        }
    }

    func testLostRepliesCancelledSlotsAndUncachedBackoff() {
        fixture { client, service, _ in
            let done = expectation(description: "batch recovers"), reset = expectation(description: "watchdog fires")
            let logs = Locked(0)
            client.log = { if $0.contains("progress watchdog") { logs.withLock { $0 += 1 }; reset.fulfill() } }
            client.decodeBatch((0 ..< 136).map { (Data([UInt8($0)]), ImageDecodeOptions()) }) {
                XCTAssertEqual($0.count, 136); XCTAssertTrue($0.allSatisfy { $0?.image != nil }); done.fulfill()
            }
            wait(for: [reset], timeout: 12)
            XCTAssertGreaterThan(client.admittedRequestCount, 0)
            XCTAssertEqual(service.connectionCount, 1)
            XCTAssertEqual(logs.current, 1)
            service.releaseHeld()
            wait(for: [done], timeout: 3)
            XCTAssertEqual(client.admittedRequestCount, 0)
            XCTAssertEqual(client.admittedRequestBytes, 0)
            let recovered = expectation(description: "fresh recovers")
            client.decode(Data([250])) { XCTAssertNotNil($0?.image); recovered.fulfill() }
            wait(for: [recovered], timeout: 3)
            XCTAssertEqual(service.connectionCount, 2)
            XCTAssertFalse(client.isPayloadPoisoned(Data([0])))
        }
        fixture { client, service, _ in
            client.progressTimeout = 0.15
            let cancelled = expectation(description: "timeout busy"), reset = expectation(description: "slot reclaimed")
            client.log = { if $0.contains("progress watchdog") { reset.fulfill() } }
            let task = client.decodeWithStatus(Data([1]), timeout: 0.05) {
                if case .busy = $0 {} else { XCTFail("Expected retryable timeout") }
                cancelled.fulfill()
            }
            wait(for: [cancelled, reset], timeout: 2)
            XCTAssertEqual(client.admittedRequestCount, 0)
            XCTAssertEqual(client.admittedRequestBytes, 0)
            service.releaseHeld()
            let recovered = expectation(description: "new gen")
            client.decode(Data([2])) { XCTAssertNotNil($0?.image); recovered.fulfill() }
            wait(for: [recovered], timeout: 2)
            XCTAssertEqual(service.connectionCount, 2)
            withExtendedLifetime(task) {}
        }
        fixture { client, service, _ in
            client.progressTimeout = 0.1
            let expired = expectation(description: "lost reply fails")
            client.decode(Data([1])) { XCTAssertNil($0); expired.fulfill() }
            wait(for: [expired], timeout: 2)
            service.releaseHeld()
            let fresh = client.uncached(), recovered = expectation(description: "shared backoff")
            let start = ProcessInfo.processInfo.systemUptime
            fresh.decode(Data([2])) { XCTAssertNotNil($0?.image); XCTAssertGreaterThan(ProcessInfo.processInfo.systemUptime - start, 0.8); recovered.fulfill() }
            wait(for: [recovered], timeout: 3)
            XCTAssertEqual(service.connectionCount, 2)
            XCTAssertEqual(fresh.admittedRequestBytes, 0)
        }
    }
}
