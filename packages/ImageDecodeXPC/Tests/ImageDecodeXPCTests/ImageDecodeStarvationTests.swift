import XCTest
import IOSurface
@testable import ImageDecodeXPC

private final class StarvationService: NSObject, NSXPCListenerDelegate, ImageDecodeServiceXPC {
    private let queue = DispatchQueue(label: "ImageDecodeStarvationTests.service", qos: .userInitiated)
    private var connections: [NSXPCConnection] = []
    private var pending: [() -> Void] = []
    private var holding = true
    private var accepted = 0
    private var received = 0
    var decodeDelay: TimeInterval = 0
    var busyUntil: TimeInterval = 0
    var endpoint: NSXPCListenerEndpoint?
    private let workers: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 2
        return queue
    }()

    var connectionCount: Int { queue.sync { accepted } }
    var requestCount: Int { queue.sync { received } }

    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func attachBoard(_ board: IOSurface) {}
    func memory(reply: @escaping (UInt64) -> Void) { reply(0) }
    func loadedFrameworks(reply: @escaping ([String], [String]) -> Void) { reply([], []) }

    func decode(_ data: Data, options: NSDictionary, slot: Int32, reply: @escaping (IOSurface?, Data?, NSDictionary?) -> Void) {
        queue.async {
            self.received += 1
            if ProcessInfo.processInfo.systemUptime < self.busyUntil {
                reply(nil, nil, ["status": "busy"])
                return
            }
            let send = {
                reply(nil, Data([0, 0, 0, 255]), ["width": 1, "height": 1, "count": 1, "orientation": 1, "pixelWidth": 1, "pixelHeight": 1, "rowBytes": 4, "properties": [:]])
            }
            if self.decodeDelay > 0 {
                let delay = self.decodeDelay
                self.workers.addOperation {
                    Thread.sleep(forTimeInterval: delay)
                    send()
                }
            } else if self.holding { self.pending.append(send) } else { send() }
        }
    }

    func releaseReplies() {
        queue.sync {
            holding = false
            let replies = pending
            pending.removeAll()
            replies.forEach { $0() }
        }
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = ImageDecodeLimits.interface()
        connection.exportedObject = ImageDecodeServiceTransport(self)
        queue.sync { connections.append(connection); accepted += 1 }
        connection.resume()
        return true
    }

    func close() {
        queue.sync {
            connections.forEach { $0.invalidate() }
            connections.removeAll()
            pending.removeAll()
        }
    }
}

final class ImageDecodeStarvationTests: XCTestCase {
    private func fixture(_ body: (ImageDecodeClient, StarvationService) -> Void) {
        let service = StarvationService()
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        service.endpoint = endpoint
        let client = ImageDecodeClient(cachesResults: false) { NSXPCConnection(listenerEndpoint: endpoint) }
        client.makeBoard = { nil }
        defer { service.close(); listener.invalidate() }
        body(client, service)
    }

    func testHealthyTwoWorkerServiceCompletesSecondConnectionAfterTenSecondsOfQueueing() {
        fixture { client, service in
            service.decodeDelay = 4
            let first = expectation(description: "18 four-second decodes on connection A")
            client.decodeBatch((0 ..< 18).map { (Data([UInt8($0)]), ImageDecodeOptions()) }) { results in
                XCTAssertEqual(results.compactMap { $0?.image }.count, 18)
                first.fulfill()
            }
            let admitted = expectation(description: "A fills the service queue")
            let poll = DispatchQueue(label: "ImageDecodeStarvationTests.poll")
            poll.async {
                while service.requestCount < 16 { Thread.sleep(forTimeInterval: 0.01) }
                admitted.fulfill()
            }
            wait(for: [admitted], timeout: 3)
            let second = client.uncached()
            let done = expectation(description: "B receives its queued pixels")
            let start = ProcessInfo.processInfo.systemUptime
            second.log = { XCTAssertFalse($0.contains("progress watchdog"), $0) }
            second.decode(Data([250])) { result in
                XCTAssertNotNil(result?.image)
                XCTAssertGreaterThan(ProcessInfo.processInfo.systemUptime - start, 10)
                done.fulfill()
            }
            wait(for: [done, first], timeout: 48)
            XCTAssertEqual(service.connectionCount, 2)
        }
    }

    func testBusyRepliesKeepServiceProgressAlive() {
        fixture { client, service in
            client.progressTimeout = 0.6
            service.busyUntil = ProcessInfo.processInfo.systemUptime + 1.6
            service.releaseReplies()
            let done = expectation(description: "busy service eventually supplies pixels")
            client.decode(Data([1])) { result in
                XCTAssertNotNil(result?.image)
                done.fulfill()
            }
            wait(for: [done], timeout: 4)
            XCTAssertEqual(service.connectionCount, 1)
        }
    }

    func testWatchdogDoesNotStartWhileWaitingForAReplyWorker() {
        fixture { client, service in
            let sibling = client.uncached()
            let occupied = expectation(description: "32 reply workers drain")
            occupied.expectedFulfillmentCount = 2
            for current in [client, sibling] {
                current.decodeBatch((0 ..< 16).map { (Data([UInt8($0)]), ImageDecodeOptions()) }) { _ in occupied.fulfill() }
            }
            let ready = expectation(description: "reply workers occupied")
            DispatchQueue(label: "ImageDecodeStarvationTests.occupied").async {
                while service.requestCount < 32 { Thread.sleep(forTimeInterval: 0.01) }
                ready.fulfill()
            }
            wait(for: [ready], timeout: 3)
            let queued = client.uncached()
            queued.progressTimeout = 0.15
            queued.log = { XCTAssertFalse($0.contains("progress watchdog"), $0) }
            let done = expectation(description: "client-side queued work survives")
            queued.decode(Data([250])) { result in
                XCTAssertNotNil(result?.image)
                done.fulfill()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { service.releaseReplies() }
            wait(for: [done, occupied], timeout: 3)
            XCTAssertEqual(service.connectionCount, 3)
        }
    }

    func testBatchRetriesResetAndPreservesAdmissionWaiters() {
        fixture { client, service in
            client.progressTimeout = 0.15
            let done = expectation(description: "all batch entries recover")
            client.decodeBatch((0 ..< 136).map { (Data([UInt8($0)]), ImageDecodeOptions()) }) { results in
                XCTAssertEqual(results.compactMap { $0?.image }.count, 136)
                done.fulfill()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { service.releaseReplies() }
            wait(for: [done], timeout: 4)
            XCTAssertEqual(client.admittedRequestCount, 0)
        }
    }

    func testResetPreservesOrdinaryDecodesStillQueuedOnClient() {
        fixture { client, service in
            client.progressTimeout = 0.15
            let failed = expectation(description: "only the 16 dispatched requests fail")
            failed.expectedFulfillmentCount = 16
            let recovered = expectation(description: "120 unsent requests survive the reset")
            recovered.expectedFulfillmentCount = 120
            for index in 0 ..< 136 {
                client.decode(Data([UInt8(index)])) { result in
                    if index < 16 {
                        XCTAssertNil(result)
                        failed.fulfill()
                    } else {
                        XCTAssertNotNil(result?.image)
                        recovered.fulfill()
                    }
                }
            }
            wait(for: [failed], timeout: 2)
            service.releaseReplies()
            wait(for: [recovered], timeout: 3)
            XCTAssertEqual(client.admittedRequestCount, 0)
            XCTAssertEqual(service.connectionCount, 2)
        }
    }

    func testHeartbeatReportsOtherTransportWorkAndDoesNotCountItself() {
        let service = StarvationService()
        service.busyUntil = ProcessInfo.processInfo.systemUptime + 10
        let first = ImageDecodeServiceTransport(service)
        let second = ImageDecodeServiceTransport(service)
        var initial: UInt64 = 0
        second.pingProgress { _, completed in initial = completed }
        let done = expectation(description: "busy reply advances the service counter")
        first.decode(Data([1]), options: [:], slot: 0) { _, _, metadata in
            XCTAssertEqual(metadata?["status"] as? String, "busy")
            second.pingProgress { _, completed in
                XCTAssertGreaterThan(completed, initial)
                second.pingProgress { _, unchanged in XCTAssertEqual(unchanged, completed) }
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 1)
    }

    func testHeartbeatObservesProgressFromConnectionOutsideClientRegistry() {
        fixture { client, service in
            client.progressTimeout = 0.3
            client.heartbeatInterval = 0.025
            let external = NSXPCConnection(listenerEndpoint: service.endpoint!)
            external.remoteObjectInterface = ImageDecodeLimits.interface()
            external.resume()
            defer { external.invalidate() }
            let proxy = external.remoteObjectProxyWithErrorHandler { XCTFail("\($0)") } as! ImageDecodeServiceXPC
            let replies = expectation(description: "independent connection replies")
            replies.expectedFulfillmentCount = 8
            for index in 0 ..< 8 {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(index) * 0.1) {
                    proxy.memory { _ in replies.fulfill() }
                }
            }
            let decoded = expectation(description: "heartbeat progress keeps the queued decode alive")
            client.decode(Data([1])) { result in
                XCTAssertNotNil(result?.image)
                decoded.fulfill()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { service.releaseReplies() }
            wait(for: [replies, decoded], timeout: 2)
            XCTAssertEqual(service.connectionCount, 2)
        }
    }

    func testEightWatchdogObserversChargeOneSharedServiceLoss() {
        fixture { client, service in
            client.progressTimeout = 0.15
            let clients = (0 ..< 8).map { _ in client.uncached() }
            let reset = expectation(description: "eight connections reset once")
            reset.expectedFulfillmentCount = 8
            for current in clients {
                current.decode(Data([1])) { result in
                    XCTAssertNil(result)
                    reset.fulfill()
                }
            }
            wait(for: [reset], timeout: 3)
            service.releaseReplies()
            let recovered = expectation(description: "one shared backoff expires")
            client.decode(Data([2])) { result in
                XCTAssertNotNil(result?.image)
                recovered.fulfill()
            }
            wait(for: [recovered], timeout: 3)
            withExtendedLifetime(clients) {}
        }
    }

    func testTwoHundredGlobalSynchronousDecodesCompleteWithoutPoolStarvation() {
        fixture { client, service in
            let done = expectation(description: "200 synchronous decodes")
            done.expectedFulfillmentCount = 200
            let lock = NSLock()
            var successes = 0
            let start = ProcessInfo.processInfo.systemUptime
            for index in 0 ..< 200 {
                DispatchQueue.global(qos: .userInitiated).async {
                    let result = client.decodeSynchronously(Data([UInt8(index)]), isCancelled: {
                        ProcessInfo.processInfo.systemUptime - start > 8
                    })
                    lock.lock()
                    if result?.image != nil { successes += 1 }
                    lock.unlock()
                    done.fulfill()
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                service.releaseReplies()
            }
            wait(for: [done], timeout: 10)
            lock.lock()
            let completed = successes
            lock.unlock()
            XCTAssertEqual(completed, 200)
            XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 6)
            XCTAssertEqual(client.admittedRequestCount, 0)
            XCTAssertEqual(client.admittedRequestBytes, 0)
        }
    }

    func testLostDecodeRepliesResetDespiteUnchangedHeartbeatsAndRetryBatch() {
        fixture { client, service in
            let done = expectation(description: "batch recovers after stalled replies")
            let reset = expectation(description: "unchanged heartbeats do not hide lost replies")
            let lock = NSLock()
            var watchdogLogs = 0
            client.log = { message in
                if message.contains("progress watchdog") { lock.lock(); watchdogLogs += 1; lock.unlock(); reset.fulfill() }
            }
            let values = (0 ..< 136).map { (Data([UInt8($0)]), ImageDecodeOptions()) }
            client.decodeBatch(values) { results in
                XCTAssertEqual(results.count, 136)
                XCTAssertTrue(results.allSatisfy { $0?.image != nil })
                done.fulfill()
            }
            wait(for: [reset], timeout: 12)
            XCTAssertGreaterThan(client.admittedRequestCount, 0)
            XCTAssertEqual(service.connectionCount, 1)
            lock.lock()
            let logged = watchdogLogs
            lock.unlock()
            XCTAssertEqual(logged, 1)
            service.releaseReplies()
            wait(for: [done], timeout: 3)
            XCTAssertEqual(client.admittedRequestCount, 0)
            XCTAssertEqual(client.admittedRequestBytes, 0)
            let recovered = expectation(description: "fresh request recovers after watchdog")
            client.decode(Data([250])) { result in
                XCTAssertNotNil(result?.image)
                recovered.fulfill()
            }
            wait(for: [recovered], timeout: 3)
            XCTAssertEqual(service.connectionCount, 2)
            XCTAssertFalse(client.isPayloadPoisoned(Data([0])))
        }
    }

    func testWatchdogReleasesCancelledSlotsAndIgnoresLateReplies() {
        fixture { client, service in
            client.progressTimeout = 0.15
            let cancelled = expectation(description: "request times out as retryable")
            let reset = expectation(description: "cancelled slot is reclaimed")
            client.log = { if $0.contains("progress watchdog") { reset.fulfill() } }
            let task = client.decodeWithStatus(Data([1]), timeout: 0.05) { outcome in
                if case .busy = outcome {} else { XCTFail("Expected a retryable timeout") }
                cancelled.fulfill()
            }
            wait(for: [cancelled, reset], timeout: 2)
            XCTAssertEqual(client.admittedRequestCount, 0)
            XCTAssertEqual(client.admittedRequestBytes, 0)
            service.releaseReplies()
            let recovered = expectation(description: "new generation receives pixels")
            client.decode(Data([2])) { result in
                XCTAssertNotNil(result?.image)
                recovered.fulfill()
            }
            wait(for: [recovered], timeout: 2)
            XCTAssertEqual(service.connectionCount, 2)
            withExtendedLifetime(task) {}
        }
    }

    func testWatchdogBackoffAppliesToUncachedClientsWithoutReconnectLoop() {
        fixture { client, service in
            client.progressTimeout = 0.1
            let expired = expectation(description: "lost reply fails once")
            client.decode(Data([1])) { result in
                XCTAssertNil(result)
                expired.fulfill()
            }
            wait(for: [expired], timeout: 2)
            service.releaseReplies()
            let fresh = client.uncached()
            let recovered = expectation(description: "shared backoff expires")
            let start = ProcessInfo.processInfo.systemUptime
            fresh.decode(Data([2])) { result in
                XCTAssertNotNil(result?.image)
                XCTAssertGreaterThan(ProcessInfo.processInfo.systemUptime - start, 0.8)
                recovered.fulfill()
            }
            wait(for: [recovered], timeout: 3)
            XCTAssertEqual(service.connectionCount, 2)
            XCTAssertEqual(fresh.admittedRequestBytes, 0)
        }
    }
}
