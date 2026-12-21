import XCTest
@testable import DocumentServer
@testable import DocumentXPC

final class DocumentServiceTests: XCTestCase {
    func testChainedRequestsAdmissionReleaseAndDistinctParserRejection() throws {
        #if DEBUG
        let session = try makeDebugSession()
        let input = Data("{\\rtf1\\ansi hello}".utf8)
        awaitCallback("chained parser requests") { done in
            session.importText(input, request: 1, format: DocumentTextFormat.rtf.rawValue) { first in
                XCTAssertNotNil(DocumentWire.decode(DocumentAttributedText.self, data: first))
                session.importText(input, request: 2, format: DocumentTextFormat.rtf.rawValue) { second in
                    XCTAssertNotNil(DocumentWire.decode(DocumentAttributedText.self, data: second))
                    done()
                }
            }
        }
        let rejected: Data? = awaitCallback("terminal parser rejection") { session.importText(Data([255, 0, 255]), request: 1, format: DocumentTextFormat.rtf.rawValue, reply: $0) }
        XCTAssertEqual(rejected, Data())
        #else
        throw XCTSkip("Direct parser session test requires debug-only memory board")
        #endif
    }

    func testFreshRecognitionHelperRunLoopAndWarmTransactions() throws {
        let data = try Data(contentsOf: repoRoot.appendingPathComponent("Telegram-Mac/DocumentService/Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual((plist["XPCService"] as? [String: Any])?["RunLoopType"] as? String, "NSRunLoop")

        let session = DocumentSession(sandboxed: true)
        var replies = 0
        session.retainWarmth { replies += 1 }; XCTAssertEqual(replies, 0)
        session.retainWarmth { replies += 1 }; XCTAssertEqual(replies, 1)
        session.releaseWarmth(); session.releaseWarmth(); XCTAssertEqual(replies, 2)

        let invalidated = DocumentSession(sandboxed: true)
        var invReplies = 0
        invalidated.retainWarmth { invReplies += 1 }
        invalidated.invalidate(); XCTAssertEqual(invReplies, 1)
        invalidated.retainWarmth { invReplies += 1 }; invalidated.releaseWarmth(); XCTAssertEqual(invReplies, 2)

        var unsandboxedReplies = 0
        DocumentSession(sandboxed: false).retainWarmth { unsandboxedReplies += 1 }
        XCTAssertEqual(unsandboxedReplies, 1)
    }
}
