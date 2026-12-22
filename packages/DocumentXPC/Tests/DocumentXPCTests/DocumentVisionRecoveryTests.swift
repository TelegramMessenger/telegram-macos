import XCTest
import AppKit
import DocumentPreviewCore
@testable import DocumentServer
@testable import DocumentXPC

final class DocumentVisionRecoveryTests: XCTestCase {
    func testFrameworkFailuresAreTransientAndExplicitRejectionsAreTerminal() throws {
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
                    DocumentRecognitionPreview.recognize(preferred: {
                        if unavailable { throw NSError(domain: "VisionRecovery", code: 1) }
                        return []
                    }, fallback: { throw NSError(domain: "VisionRecovery", code: 2) }).map { DocumentWire.encode($0) }.data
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
                session.recognize(request: rejectCalls, reply: reply) { DocumentRecognitionPreview.recognize(preferred: { nil }, fallback: { nil }).map { DocumentWire.encode($0) }.data }
            }
            XCTAssertNil(awaitCallback { client.recognize(image: image, mode: .qr, completion: $0) })
        }
        XCTAssertEqual(rejectCalls, 1)
        #endif
    }
}
