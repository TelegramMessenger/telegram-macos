import Foundation
import ModelPreviewPolicy
import Testing

struct ModelPreviewPolicyTests {
    private let digest = Data(repeating: 42, count: 32)

    @Test func reservationAndFinishAreSingleUse() throws {
        let admission = ModelPreviewAdmission(maximumRequests: 2, maximumReplyBytes: 5)
        let first = try #require(admission.take())
        let second = try #require(admission.take())
        #expect(admission.take() == nil)
        #expect(!first.reserve(-1))
        #expect(!first.reserve(0))
        #expect(first.reserve(4))
        #expect(!first.reserve(1))
        #expect(!second.reserve(2))
        first.finish()
        first.finish()
        #expect(!first.reserve(1))
        #expect(second.reserve(5))
        let third = try #require(admission.take())
        #expect(admission.take() == nil)
        #expect(!third.reserve(1))
        second.finish()
        #expect(third.reserve(5))
    }

    @Test func abandonedTicketReturnsBothBudgets() {
        let admission = ModelPreviewAdmission(maximumRequests: 1, maximumReplyBytes: 4)
        for _ in 0..<10 {
            #expect(admission.take()?.reserve(4) == true)
        }
    }

    @Test func oneReplyStaysUnderItsLimit() {
        let admission = ModelPreviewAdmission()
        #expect(admission.take()?.reserve(ModelPreviewAdmission.maximumReplyBytesPerRequest + 1) == false)
        #expect(admission.take()?.reserve(ModelPreviewAdmission.maximumReplyBytesPerRequest) == true)
    }

    @Test func ledgerCompatibilityAndBounds() throws {
        let encoded = digest.base64EncodedString()
        let row = "{\"size\":10,\"format\":\"obj\",\"digest\":\"\(encoded)\"}"
        let rows = [row, row.replacingOccurrences(of: "10,", with: "11,"), row.replacingOccurrences(of: "obj", with: "exe"), row.replacingOccurrences(of: encoded, with: "AQ==")]
        var data = Data(("[" + rows.joined(separator: ",") + "]").utf8)
        func load(_ bytes: Data) -> ModelQuarantine {
            ModelQuarantine(data: bytes, maximumSize: 10, formats: ["obj"])
        }
        #expect(!load(data.dropLast()).contains(size: 10, format: "obj") { digest })
        data.append(Data(repeating: 32, count: 65536 - data.count))
        let restored = load(data)
        #expect(restored.contains(size: 10, format: "obj") { digest })
        let result = try JSONSerialization.jsonObject(with: #require(restored.data)) as? [[String: Any]]
        #expect(result?.count == 1)
        #expect(!load(data + Data([32])).contains(size: 10, format: "obj") { digest })
    }

    @Test func digestOnlyReadForMatchingSizeAndFormat() {
        var state = ModelQuarantine()
        state.record(size: 12, format: "glb", digest: digest)
        var reads = 0
        func read() -> Data? { reads += 1; return Data(repeating: 0, count: 32) }
        #expect(!state.contains(size: 11, format: "glb", digest: read))
        #expect(!state.contains(size: 12, format: "obj", digest: read))
        #expect(reads == 0)
        #expect(!state.contains(size: 12, format: "glb", digest: read))
        #expect(reads == 1)
    }

    @Test func repeatedRecordMovesToNewestPosition() throws {
        var state = ModelQuarantine()
        for size in 1...256 { state.record(size: Int64(size), format: "obj", digest: digest) }
        state.record(size: 1, format: "obj", digest: digest)
        state.record(size: 257, format: "obj", digest: digest)
        let restored = ModelQuarantine(data: try #require(state.data), maximumSize: 257, formats: ["obj"])
        #expect(restored.contains(size: 1, format: "obj") { digest })
        #expect(!restored.contains(size: 2, format: "obj") { digest })
        #expect(restored.contains(size: 257, format: "obj") { digest })
    }

    @Test func restartWindowSlidesAtExactlySixtySeconds() {
        var state = ModelQuarantine()
        for i in 0..<8 {
            #expect(state.allowsConnection(now: Double(i)))
            state.recordFailure(now: Double(i))
        }
        #expect(!state.allowsConnection(now: 59.99))
        #expect(state.allowsConnection(now: 60))
        state.recordFailure(now: 60)
        #expect(!state.allowsConnection(now: 60))
        #expect(state.allowsConnection(now: 61))
    }
}
