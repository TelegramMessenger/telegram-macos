import XCTest
import Foundation
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

private final class WarmupLaneService: FakeDocumentService {
    let lock = NSLock()
    let worker = DispatchQueue(label: "warmup-lane.worker")
    let offersParts: Bool
    var connections = 0, bufferRequests = 0
    var prewarmCosts: [TimeInterval] = [], parts: [Int32] = [], legacy: [Bool] = [], dispatched: [TimeInterval] = []

    init(offersParts: Bool) { self.offersParts = offersParts }

    override func responds(to aSelector: Selector!) -> Bool {
        aSelector == #selector(DocumentServiceXPC.prewarmParts(_:reply:)) ? offersParts : super.responds(to: aSelector)
    }

    private func warm(_ record: () -> Void, reply: @escaping (Bool) -> Void) {
        lock.lock()
        let index = parts.count + legacy.count
        record()
        let cost = index < prewarmCosts.count ? prewarmCosts[index] : (prewarmCosts.last ?? 0)
        lock.unlock()
        worker.async { Thread.sleep(forTimeInterval: cost); reply(true) }
    }

    @objc func prewarm(_ recognition: Bool, reply: @escaping (Bool) -> Void) { warm({ legacy.append(recognition) }, reply: reply) }
    @objc func prewarmParts(_ parts: Int32, reply: @escaping (Bool) -> Void) { warm({ self.parts.append(parts) }, reply: reply) }
    @objc func prepareReceivedPDFBuffers(reply: @escaping ([IOSurface]?) -> Void) { lock.lock(); bufferRequests += 1; lock.unlock(); reply(nil) }
    override func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) {
        worker.async { self.lock.lock(); self.dispatched.append(ProcessInfo.processInfo.systemUptime); self.lock.unlock(); reply(nil) }
    }
}

final class DocumentWarmupLaneTests: XCTestCase {
    private func client(_ service: WarmupLaneService, recognition: WarmupLaneService? = nil) throws -> DocumentClient {
        let client = try makeTestClient(service: service, recognition: recognition, onLaunch: { service.lock.lock(); service.connections += 1; service.lock.unlock() })
        client.backoff = 0.01
        return client
    }

    func testLaneWarmupPartsLegacyFallbackAndSlowPrewarmTimeout() throws {
        XCTAssertFalse(DocumentClient.fast.prewarmsPDFBuffers)
        XCTAssertEqual(DocumentClient.fast.warmupParts, [.text, .contact])
        let fastSvc = WarmupLaneService(offersParts: true)
        let fast = try client(fastSvc)
        fast.prewarmsRecognition = false; fast.prewarmsPDFBuffers = false; fast.warmupParts = [.text, .contact]
        XCTAssertTrue(awaitCallback { fast.prewarm(completion: $0) })
        XCTAssertEqual(fastSvc.bufferRequests, 0)
        XCTAssertEqual(fastSvc.parts, [DocumentWarmupParts([.text, .contact]).rawValue])

        let pdf = WarmupLaneService(offersParts: true), recognition = WarmupLaneService(offersParts: true)
        let split = try client(pdf, recognition: recognition)
        XCTAssertTrue(awaitCallback { split.prewarm(completion: $0) })
        XCTAssertEqual(pdf.parts, [DocumentWarmupParts.pdf.rawValue])
        XCTAssertEqual(recognition.parts, [DocumentWarmupParts.vision.rawValue])
        XCTAssertEqual([pdf.bufferRequests, recognition.bufferRequests], [1, 0])

        let oldPDF = WarmupLaneService(offersParts: false), oldRec = WarmupLaneService(offersParts: false)
        let legacy = try client(oldPDF, recognition: oldRec)
        XCTAssertTrue(awaitCallback { legacy.prewarm(completion: $0) })
        XCTAssertEqual(oldPDF.legacy, [false]); XCTAssertEqual(oldRec.legacy, [true]); XCTAssertTrue(oldPDF.parts.isEmpty)

        func runSlow(warmupTimeout: TimeInterval?) throws -> (calls: Int, connections: Int, latency: TimeInterval?) {
            let service = WarmupLaneService(offersParts: true)
            service.prewarmCosts = [0.4, 0.01]
            let c = try client(service)
            c.startupTimeout = 0.05; c.warmRetryInterval = 0.01; c.keepaliveInterval = 100
            if let warmupTimeout { c.warmupTimeout = warmupTimeout }
            let lease = c.keepWarm()
            let start = ProcessInfo.processInfo.systemUptime
            let _: Data? = awaitCallback(timeout: 3) { done in _ = c.parseNative(data: Data("+12025550143".utf8), kind: DocumentNativeKind.phone.rawValue, validate: { _ in true }, completion: done) }
            lease.cancel()
            service.lock.lock(); defer { service.lock.unlock() }
            return (service.parts.count, service.connections, service.dispatched.first.map { $0 - start })
        }
        let normal = try runSlow(warmupTimeout: nil)
        XCTAssertEqual([normal.calls, normal.connections], [1, 1])
        let latency = try XCTUnwrap(normal.latency)
        XCTAssertGreaterThanOrEqual(latency, 0.35); XCTAssertLessThan(latency, 2)
        XCTAssertGreaterThan(try runSlow(warmupTimeout: 0.05).connections, 1)
    }

    func testSessionWarmupMaskValidationAndContactWarmup() {
        let session = DocumentSession(sandboxed: true)
        XCTAssertTrue(awaitCallback(timeout: 10) { session.prewarmParts(DocumentWarmupParts.contact.rawValue, reply: $0) })
        XCTAssertFalse(awaitCallback { session.prewarmParts(64, reply: $0) })
        XCTAssertFalse(awaitCallback { session.prewarmParts(0, reply: $0) })
        XCTAssertFalse(awaitCallback { DocumentSession(sandboxed: false).prewarmParts(DocumentWarmupParts.text.rawValue, reply: $0) })
        let warmup = DocumentServiceWarmup()
        XCTAssertTrue(warmup.prepareText()); XCTAssertTrue(warmup.prepareContact())
        let vCard = "BEGIN:VCARD\nVERSION:3.0\nN:Doe;John;;;\nFN:John Doe\nTEL;TYPE=CELL:+1 202 555 0143\nEMAIL:john@example.org\nEND:VCARD\n"
        XCTAssertNotNil(DocumentNativeParser.parse(data: Data(vCard.utf8), kind: DocumentNativeKind.contact.rawValue, surface: nil))
    }
}
