import XCTest
@testable import DocumentXPC

final class DocumentLatencyTraceTests: XCTestCase {
    func testTraceSeparatesLaunchRoundTripDecodeAndDeliveryWithoutPayloadsOrMainCallbacks() throws {
        #if DEBUG
        let lock = NSLock()
        var events: [(DocumentClient.Stage, Int64?)] = []
        let client = try makeTestClient(service: FakeDocumentService(), trace: { stage, request in
            XCTAssertFalse(Thread.isMainThread)
            lock.lock(); events.append((stage, request)); lock.unlock()
        })
        for _ in 0 ..< 2 {
            let _: DocumentPDFPage? = awaitCallback { client.renderReceivedPDFPreview(data: Data("%PDF-diagnostic".utf8), completion: $0) }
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
}
