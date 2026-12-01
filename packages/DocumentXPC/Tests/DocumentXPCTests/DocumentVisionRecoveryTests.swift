import XCTest
import AppKit
@testable import DocumentServer
@testable import DocumentXPC

private final class VisionRecoveryConnection: NSXPCConnection {
    let session: DocumentSession

    init(_ session: DocumentSession) {
        self.session = session
        super.init()
    }

    override func resume() {}
    override func invalidate() { invalidationHandler?() }
    override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { session }
}

final class DocumentVisionRecoveryTests: XCTestCase {
    func testFrameworkFailuresAreTransientAndRejectedObservationsAreTerminal() throws {
        let error = NSError(domain: "VisionRecovery", code: 1)
        XCTAssertNil(DocumentParser.recognitionReply(preferred: { throw error }, fallback: { throw error }))
        XCTAssertEqual(DocumentParser.recognitionReply(preferred: { nil }, fallback: { nil }), Data())
        XCTAssertEqual(DocumentParser.recognitionReply(preferred: { nil }, fallback: { throw error }), Data())
        let recovered = DocumentParser.recognitionReply(preferred: { throw error }, fallback: { [] })
        XCTAssertEqual(DocumentWire.decode([DocumentRecognition].self, data: recovered)?.count, 0)
        var fallbackCalls = 0
        let empty = DocumentParser.recognitionReply(preferred: { [] }, fallback: { fallbackCalls += 1; return nil })
        XCTAssertEqual(DocumentWire.decode([DocumentRecognition].self, data: empty)?.count, 0)
        XCTAssertEqual(fallbackCalls, 0)
    }

    func testTransientVisionFailureRetriesSameImageBeforeAndAfterClientRestart() throws {
        #if DEBUG
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("vision-recovery-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = DocumentSession(sandboxed: true)
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        session.testMarker = marker
        let context = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        var calls: Int64 = 0
        var unavailable = true
        func client() -> DocumentClient {
            let client = DocumentClient(poisonFile: directory.appendingPathComponent("poison")) { VisionRecoveryConnection(session) }
            client.requiresBoard = false
            client.testRecognizeWithoutSurface = { _, reply in
                calls += 1
                session.recognize(request: calls, reply: reply) {
                    DocumentParser.recognitionReply(preferred: {
                        if unavailable { throw NSError(domain: "VisionRecovery", code: 1) }
                        return []
                    }, fallback: { throw NSError(domain: "VisionRecovery", code: 2) })
                }
            }
            return client
        }
        let first = client()
        func recognize(_ client: DocumentClient, succeeds: Bool) {
            let completed = expectation(description: "server response")
            client.recognize(image: image, mode: .textAndQR) { result in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(result != nil, succeeds)
                completed.fulfill()
            }
            wait(for: [completed], timeout: 2)
        }
        recognize(first, succeeds: false)
        unavailable = false
        recognize(first, succeeds: true)
        unavailable = true
        recognize(first, succeeds: false)
        unavailable = false
        recognize(client(), succeeds: true)
        XCTAssertEqual(calls, 4)
        #else
        throw XCTSkip("Direct parser session test requires debug-only memory board")
        #endif
    }

    func testExplicitVisionRejectionRemainsTerminalAcrossClientRestart() throws {
        #if DEBUG
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("vision-rejection-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = DocumentSession(sandboxed: true)
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        session.testMarker = marker
        let context = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        var calls: Int64 = 0
        for _ in 0 ..< 2 {
            let client = DocumentClient(poisonFile: directory.appendingPathComponent("poison")) { VisionRecoveryConnection(session) }
            client.requiresBoard = false
            client.testRecognizeWithoutSurface = { _, reply in
                calls += 1
                session.recognize(request: calls, reply: reply) {
                    DocumentParser.recognitionReply(preferred: { nil }, fallback: { nil })
                }
            }
            let completed = expectation(description: "terminal response")
            client.recognize(image: image, mode: .qr) { result in
                XCTAssertNil(result)
                completed.fulfill()
            }
            wait(for: [completed], timeout: 2)
        }
        XCTAssertEqual(calls, 1)
        #else
        throw XCTSkip("Direct parser session test requires debug-only memory board")
        #endif
    }
}
