import XCTest
import IOSurface
@testable import DocumentXPC

private final class LatencyTraceService: NSObject, DocumentServiceXPC {
    final class Connection: NSXPCConnection {
        let service: LatencyTraceService
        init(_ service: LatencyTraceService) { self.service = service; super.init() }
        override func resume() {}
        override func invalidate() { invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { service }
    }
    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func attachBoard(_ board: IOSurface) {}
    func cancel(_ request: Int64) {}
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { reply(nil, nil) }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { reply(nil) }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) { reply(nil) }
}

final class DocumentLatencyTraceTests: XCTestCase {
    func testTraceSeparatesLaunchRoundTripDecodeAndDeliveryWithoutPayloadsOrMainCallbacks() throws {
        #if DEBUG
        let lock = NSLock()
        var events: [(DocumentClient.Stage, Int64?)] = []
        let service = LatencyTraceService()
        let client = DocumentClient(trace: { stage, request in
            XCTAssertFalse(Thread.isMainThread)
            lock.lock()
            events.append((stage, request))
            lock.unlock()
        }) { LatencyTraceService.Connection(service) }
        client.requiresBoard = false
        for _ in 0 ..< 2 {
            let completed = expectation(description: "request delivered")
            client.renderReceivedPDFPreview(data: Data("%PDF-diagnostic".utf8)) { _ in completed.fulfill() }
            wait(for: [completed], timeout: 2)
        }
        lock.lock()
        let recorded = events
        lock.unlock()
        XCTAssertEqual(recorded.map(\.0), [.connectionStarted, .sandboxConfirmed, .requestSent, .replyDequeued, .replyDecoded, .completionDelivered, .requestSent, .replyDequeued, .replyDecoded, .completionDelivered])
        XCTAssertEqual(recorded.map(\.1), [nil, nil, 1, 1, 1, 1, 2, 2, 2, 2])
        #else
        throw XCTSkip("Board-free trace transport requires debug build")
        #endif
    }

    func testSignedDiagnosticsCaptureStagesOnlyAfterAcceptanceMeasurements() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/Sources/DocsLab/main.swift"))
        let start = try XCTUnwrap(source.range(of: "func runColdOCRDiagnostic"))
        let end = try XCTUnwrap(source.range(of: "func run(output:", range: start.upperBound ..< source.endIndex))
        let diagnostic = String(source[start.lowerBound ..< end.lowerBound])
        XCTAssertTrue(diagnostic.contains("trace:"))
        XCTAssertTrue(diagnostic.contains("\"client_stages\""))
        XCTAssertTrue(diagnostic.contains("\"pdf_followup\""))
        XCTAssertTrue(diagnostic.contains("originalReceivedPDFPreview"))
        XCTAssertFalse(diagnostic.contains("metrics.json"))
        XCTAssertFalse(source[end.lowerBound...].contains("trace:"))
    }
}
