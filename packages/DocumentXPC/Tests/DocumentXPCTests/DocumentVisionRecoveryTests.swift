import XCTest
import Foundation
@testable import DocumentServer
@testable import DocumentXPC

final class DocumentVisionRecoveryTests: XCTestCase {
    func testFrameworkFailuresAreTransientAndExplicitRejectionsAreTerminal() throws {
        let error = NSError(domain: "VisionRecovery", code: 1)
        XCTAssertNil(DocumentParser.recognitionReply(preferred: { throw error }, fallback: { throw error }))
        XCTAssertEqual(DocumentParser.recognitionReply(preferred: { nil }, fallback: { nil }), Data())
        XCTAssertEqual(DocumentParser.recognitionReply(preferred: { nil }, fallback: { throw error }), Data())
        XCTAssertEqual(DocumentWire.decode([DocumentRecognition].self, data: DocumentParser.recognitionReply(preferred: { throw error }, fallback: { [] }))?.count, 0)
        var fallbackCalls = 0
        XCTAssertEqual(DocumentWire.decode([DocumentRecognition].self, data: DocumentParser.recognitionReply(preferred: { [] }, fallback: { fallbackCalls += 1; return nil }))?.count, 0)
        XCTAssertEqual(fallbackCalls, 0)

        #if DEBUG
        let image = try makeTestImage(width: 4, height: 4)
        let recoveryFile = try makeTempPoisonFile(prefix: "vision-recovery")
        let session = try makeDebugSession()
        var calls: Int64 = 0, unavailable = true
        func makeRecoveryClient() -> DocumentClient {
            let client = DocumentClient(poisonFile: recoveryFile) { FakeXPCConnection(session) }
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
        let first = makeRecoveryClient()
        for (client, shouldFail) in [(first, true), (first, false), (first, true), (makeRecoveryClient(), false)] {
            unavailable = shouldFail
            let result: [DocumentRecognition]? = awaitCallback { done in client.recognize(image: image, mode: .textAndQR) { XCTAssertFalse(Thread.isMainThread); done($0) } }
            XCTAssertEqual(result != nil, !shouldFail)
        }
        XCTAssertEqual(calls, 4)

        let rejectFile = try makeTempPoisonFile(prefix: "vision-rejection")
        var rejectCalls: Int64 = 0
        for _ in 0 ..< 2 {
            let client = DocumentClient(poisonFile: rejectFile) { FakeXPCConnection(session) }
            client.requiresBoard = false
            client.testRecognizeWithoutSurface = { _, reply in
                rejectCalls += 1
                session.recognize(request: rejectCalls, reply: reply) { DocumentParser.recognitionReply(preferred: { nil }, fallback: { nil }) }
            }
            XCTAssertNil(awaitCallback { client.recognize(image: image, mode: .qr, completion: $0) })
        }
        XCTAssertEqual(rejectCalls, 1)
        #endif
    }
}
