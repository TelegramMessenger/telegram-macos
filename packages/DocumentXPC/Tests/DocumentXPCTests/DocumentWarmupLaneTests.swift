import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

private final class WarmupLaneService: NSObject, DocumentServiceXPC {
    final class Connection: NSXPCConnection {
        let service: WarmupLaneService
        init(_ service: WarmupLaneService) {
            self.service = service
            super.init()
            service.lock.lock()
            service.connections += 1
            service.lock.unlock()
        }
        override func resume() {}
        override func invalidate() { invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { service }
    }

    let lock = NSLock()
    let worker = DispatchQueue(label: "warmup-lane.worker")
    let offersParts: Bool
    var connections = 0
    var prewarmCosts: [TimeInterval] = []
    var parts: [Int32] = []
    var legacy: [Bool] = []
    var bufferRequests = 0
    var dispatched: [TimeInterval] = []

    init(offersParts: Bool) {
        self.offersParts = offersParts
    }

    override func responds(to aSelector: Selector!) -> Bool {
        if aSelector == #selector(DocumentServiceXPC.prewarmParts(_:reply:)) { return offersParts }
        return super.responds(to: aSelector)
    }

    private func warm(_ record: () -> Void, reply: @escaping (Bool) -> Void) {
        lock.lock()
        let index = parts.count + legacy.count
        record()
        let cost = index < prewarmCosts.count ? prewarmCosts[index] : (prewarmCosts.last ?? 0)
        lock.unlock()
        worker.async {
            Thread.sleep(forTimeInterval: cost)
            reply(true)
        }
    }

    @objc func prewarm(_ recognition: Bool, reply: @escaping (Bool) -> Void) { warm({ legacy.append(recognition) }, reply: reply) }
    @objc func prewarmParts(_ parts: Int32, reply: @escaping (Bool) -> Void) { warm({ self.parts.append(parts) }, reply: reply) }
    @objc func prepareReceivedPDFBuffers(reply: @escaping ([IOSurface]?) -> Void) {
        lock.lock()
        bufferRequests += 1
        lock.unlock()
        reply(nil)
    }
    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func attachBoard(_ board: IOSurface) {}
    func cancel(_ request: Int64) {}
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { reply(nil, nil) }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { reply(nil) }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) {
        worker.async {
            self.lock.lock()
            self.dispatched.append(ProcessInfo.processInfo.systemUptime)
            self.lock.unlock()
            reply(nil)
        }
    }
}

final class DocumentWarmupLaneTests: XCTestCase {
    private func client(_ service: WarmupLaneService, recognition: WarmupLaneService? = nil) -> DocumentClient {
        let client: DocumentClient
        if let recognition {
            client = DocumentClient(recognitionConnection: { WarmupLaneService.Connection(recognition) }) { WarmupLaneService.Connection(service) }
        } else {
            client = DocumentClient { WarmupLaneService.Connection(service) }
        }
        #if DEBUG
        client.requiresBoard = false
        #endif
        client.backoff = 0.01
        return client
    }

    private func prewarm(_ client: DocumentClient) {
        let ready = expectation(description: "prewarm")
        client.prewarm { XCTAssertTrue($0); ready.fulfill() }
        wait(for: [ready], timeout: 2)
    }

    func testFastLaneSkipsPDFBuffersAndWarmsTextAndContactsOnly() throws {
        #if !DEBUG
        try XCTSkipIf(DocumentLimits.makeBoard() == nil, "IOSurface unavailable")
        #endif
        XCTAssertFalse(DocumentClient.fast.prewarmsPDFBuffers)
        XCTAssertEqual(DocumentClient.fast.warmupParts, [.text, .contact])
        let service = WarmupLaneService(offersParts: true)
        let fast = client(service)
        fast.prewarmsRecognition = false
        fast.prewarmsPDFBuffers = false
        fast.warmupParts = [.text, .contact]
        prewarm(fast)
        XCTAssertEqual(service.bufferRequests, 0)
        XCTAssertEqual(service.parts, [DocumentWarmupParts([.text, .contact]).rawValue])
        let shared = WarmupLaneService(offersParts: true)
        prewarm(client(shared))
        XCTAssertEqual(shared.bufferRequests, 1)
    }

    func testSharedPDFAndRecognitionLanesWarmOnlyTheirOwnParsers() throws {
        #if !DEBUG
        try XCTSkipIf(DocumentLimits.makeBoard() == nil, "IOSurface unavailable")
        #endif
        let pdf = WarmupLaneService(offersParts: true)
        let recognition = WarmupLaneService(offersParts: true)
        prewarm(client(pdf, recognition: recognition))
        XCTAssertEqual(pdf.parts, [DocumentWarmupParts.pdf.rawValue])
        XCTAssertEqual(recognition.parts, [DocumentWarmupParts.vision.rawValue])
        XCTAssertEqual(pdf.bufferRequests, 1)
        XCTAssertEqual(recognition.bufferRequests, 0)
    }

    func testOlderHelperReceivesTheLegacyRecognitionFlag() throws {
        #if !DEBUG
        try XCTSkipIf(DocumentLimits.makeBoard() == nil, "IOSurface unavailable")
        #endif
        let pdf = WarmupLaneService(offersParts: false)
        let recognition = WarmupLaneService(offersParts: false)
        prewarm(client(pdf, recognition: recognition))
        XCTAssertEqual(pdf.legacy, [false])
        XCTAssertEqual(recognition.legacy, [true])
        XCTAssertTrue(pdf.parts.isEmpty)
    }

    private func dispatchBehindSlowPrewarm(warmupTimeout: TimeInterval?) -> (calls: Int, connections: Int, latency: TimeInterval?) {
        let service = WarmupLaneService(offersParts: true)
        service.prewarmCosts = [0.4, 0.01]
        let client = client(service)
        client.startupTimeout = 0.05
        if let warmupTimeout { client.warmupTimeout = warmupTimeout }
        client.warmRetryInterval = 0.01
        client.keepaliveInterval = 100
        let lease = client.keepWarm()
        let start = ProcessInfo.processInfo.systemUptime
        let delivered = expectation(description: "request")
        _ = client.parseNative(data: Data("+12025550143".utf8), kind: DocumentNativeKind.phone.rawValue, validate: { _ in true }) { _ in delivered.fulfill() }
        _ = XCTWaiter().wait(for: [delivered], timeout: 3)
        lease.cancel()
        service.lock.lock()
        defer { service.lock.unlock() }
        return (service.parts.count, service.connections, service.dispatched.first.map { $0 - start })
    }

    func testSlowPrewarmUsesItsOwnTimeoutInsteadOfReconnecting() throws {
        #if !DEBUG
        try XCTSkipIf(DocumentLimits.makeBoard() == nil, "IOSurface unavailable")
        #endif
        let result = dispatchBehindSlowPrewarm(warmupTimeout: nil)
        XCTAssertEqual(result.calls, 1)
        XCTAssertEqual(result.connections, 1)
        let latency = try XCTUnwrap(result.latency)
        XCTAssertGreaterThanOrEqual(latency, 0.35)
        XCTAssertLessThan(latency, 2)
        let bounded = dispatchBehindSlowPrewarm(warmupTimeout: 0.05)
        XCTAssertGreaterThan(bounded.connections, 1)
        print(String(format: "prewarm 0.4s with startupTimeout 0.05s: calls=%d connections=%d first dispatch=%.3fs | warmupTimeout 0.05s: calls=%d connections=%d", result.calls, result.connections, latency, bounded.calls, bounded.connections))
    }

    func testSessionWarmsRequestedPartsAndRejectsUnknownBits() {
        let session = DocumentSession(sandboxed: true)
        let ready = expectation(description: "contact warmup")
        session.prewarmParts(DocumentWarmupParts.contact.rawValue) { XCTAssertTrue($0); ready.fulfill() }
        let unknown = expectation(description: "unknown bits")
        session.prewarmParts(64) { XCTAssertFalse($0); unknown.fulfill() }
        let empty = expectation(description: "empty mask")
        session.prewarmParts(0) { XCTAssertFalse($0); empty.fulfill() }
        wait(for: [ready, unknown, empty], timeout: 10)
        let unsandboxed = expectation(description: "unsandboxed")
        DocumentSession(sandboxed: false).prewarmParts(DocumentWarmupParts.text.rawValue) { XCTAssertFalse($0); unsandboxed.fulfill() }
        wait(for: [unsandboxed], timeout: 2)
    }

    func testContactWarmupMakesTheFirstReceivedContactWarm() throws {
        let warmup = DocumentServiceWarmup()
        let start = ProcessInfo.processInfo.systemUptime
        XCTAssertTrue(warmup.prepareText())
        XCTAssertTrue(warmup.prepareContact())
        let warm = ProcessInfo.processInfo.systemUptime - start
        let vCard = "BEGIN:VCARD\nVERSION:3.0\nN:Doe;John;;;\nFN:John Doe\nTEL;TYPE=CELL:+1 202 555 0143\nEMAIL:john@example.org\nEND:VCARD\n"
        var samples: [TimeInterval] = []
        for index in 0 ..< 51 {
            let source = vCard.replacingOccurrences(of: "0143", with: String(format: "%04d", index))
            let begin = ProcessInfo.processInfo.systemUptime
            XCTAssertNotNil(DocumentNativeParser.parse(data: Data(source.utf8), kind: DocumentNativeKind.contact.rawValue, surface: nil))
            samples.append(ProcessInfo.processInfo.systemUptime - begin)
        }
        let first = samples[0]
        let median = samples.sorted()[25]
        print(String(format: "fast-lane warmup(text+contact)=%.1fms first contact=%.2fms median of 51=%.3fms", warm * 1000, first * 1000, median * 1000))
        XCTAssertLessThan(first, max(0.002, median * 10))
    }
}
