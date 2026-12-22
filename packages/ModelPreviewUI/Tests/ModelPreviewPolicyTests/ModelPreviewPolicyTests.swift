import ModelPreviewPolicy
import XCTest

final class ModelPreviewPolicyTests: XCTestCase {
    private let digest = Data(repeating: 42, count: 32)

    func testReservationAndFinishAreSingleUse() throws {
        let admission = ModelPreviewAdmission(maximumRequests: 2, maximumReplyBytes: 5)
        let first = try XCTUnwrap(admission.take())
        let second = try XCTUnwrap(admission.take())
        XCTAssertNil(admission.take())
        XCTAssertFalse(first.reserveReply(bytes: -1))
        XCTAssertTrue(first.reserveReply(bytes: 4))
        XCTAssertFalse(first.reserveReply(bytes: 1))
        XCTAssertFalse(second.reserveReply(bytes: 2))
        XCTAssertEqual(first.reply(Data([1]), error: nil), .failure(.invalidPayload))
        XCTAssertNil(first.reply(Data(), error: nil))
        first.finish()
        first.finish()
        XCTAssertFalse(first.reserveReply(bytes: 1))
        XCTAssertTrue(second.reserveReply(bytes: 5))
        let bytes = Data(repeating: 1, count: 5)
        XCTAssertEqual(second.reply(bytes, error: nil), .success(bytes))
        let third = try XCTUnwrap(admission.take())
        XCTAssertNil(admission.take())
        XCTAssertEqual(third.reply(Data([1]), error: nil), .failure(.busy))
        withExtendedLifetime(second) {}
    }

    func testAbandonedTicketReturnsBothBudgets() throws {
        let admission = ModelPreviewAdmission(maximumRequests: 1, maximumReplyBytes: 4)
        for _ in 0..<10 {
            let ticket = try XCTUnwrap(admission.take())
            XCTAssertTrue(ticket.reserveReply(bytes: 4))
        }
    }

    func testReplyLimitsAndRetryableErrors() {
        let admission = ModelPreviewAdmission()
        let message = String(repeating: "é", count: 2048)
        XCTAssertEqual(admission.take()?.reply(nil, error: message), .failure(.service(message)))
        XCTAssertEqual(admission.take()?.reply(nil, error: message + "x"), .failure(.invalidPayload))
        XCTAssertEqual(admission.take()?.reply(nil, error: "busy"), .failure(.busy))
        XCTAssertEqual(admission.take()?.reply(Data([1, 2]), error: nil, maximumBytes: 1), .failure(.invalidPayload))
    }

    func testLedgerCompatibilityAndBounds() throws {
        let encoded = digest.base64EncodedString()
        let row = "{\"size\":10,\"format\":\"obj\",\"digest\":\"\(encoded)\"}"
        let rows = [row, row.replacingOccurrences(of: "10,", with: "11,"), row.replacingOccurrences(of: "obj", with: "exe"), row.replacingOccurrences(of: encoded, with: "AQ==")]
        var data = Data(("[" + rows.joined(separator: ",") + "]").utf8)
        func load(_ bytes: Data) -> ModelQuarantine {
            ModelQuarantine(data: bytes, maximumSize: 10, formats: ["obj"])
        }
        XCTAssertFalse(load(data.dropLast()).contains(size: 10, format: "obj") { digest })
        data.append(Data(repeating: 32, count: 65536 - data.count))
        let restored = load(data)
        XCTAssertTrue(restored.contains(size: 10, format: "obj") { digest })
        let result = try JSONSerialization.jsonObject(with: XCTUnwrap(restored.data)) as? [[String: Any]]
        XCTAssertEqual(result?.count, 1)
        data.append(32)
        XCTAssertFalse(load(data).contains(size: 10, format: "obj") { digest })
    }

    func testDigestOnlyReadForMatchingSizeAndFormat() {
        var state = ModelQuarantine()
        state.record(size: 12, format: "glb", digest: digest)
        var reads = 0
        func read() -> Data? { reads += 1; return Data(repeating: 0, count: 32) }
        XCTAssertFalse(state.contains(size: 11, format: "glb", digest: read))
        XCTAssertFalse(state.contains(size: 12, format: "obj", digest: read))
        XCTAssertEqual(reads, 0)
        XCTAssertFalse(state.contains(size: 12, format: "glb", digest: read))
        XCTAssertEqual(reads, 1)
    }

    func testRepeatedRecordMovesToNewestPosition() throws {
        var state = ModelQuarantine()
        for size in 1...256 { state.record(size: Int64(size), format: "obj", digest: digest) }
        state.record(size: 1, format: "obj", digest: digest)
        state.record(size: 257, format: "obj", digest: digest)
        let restored = ModelQuarantine(data: try XCTUnwrap(state.data), maximumSize: 257, formats: ["obj"])
        XCTAssertTrue(restored.contains(size: 1, format: "obj") { digest })
        XCTAssertFalse(restored.contains(size: 2, format: "obj") { digest })
        XCTAssertTrue(restored.contains(size: 257, format: "obj") { digest })
    }

    func testRestartWindowSlidesAtExactlySixtySeconds() {
        var state = ModelQuarantine()
        for i in 0..<8 {
            XCTAssertTrue(state.allowsConnection(now: Double(i)))
            state.recordFailure(now: Double(i))
        }
        XCTAssertFalse(state.allowsConnection(now: 59.99))
        XCTAssertTrue(state.allowsConnection(now: 60))
        state.recordFailure(now: 60)
        XCTAssertFalse(state.allowsConnection(now: 60))
        XCTAssertTrue(state.allowsConnection(now: 61))
    }
}
