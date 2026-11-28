import XCTest
@testable import HarnessCore

final class ModelEgressTests: XCTestCase {
    private func decision(_ path: String, method: String = "POST", provider: String = "openrouter") -> LLMDecision {
        return LLMPolicy(defaultModel: "m", allowedModels: ["m"], maxTokens: 1024, provider: provider).decide(path: path, method: method, body: Data("{}".utf8))
    }

    private func isRejected(_ decision: LLMDecision) -> Bool {
        if case .reject = decision {
            return true
        }
        return false
    }

    func testUploadEndpointsNeverReachTheProvider() {
        for path in ["/llm/v1/files", "/llm/v1/files/abc/content", "/llm/v1/uploads", "/llm/v1/uploads/part", "/llm/v1/batches", "/llm/v1/fine_tuning/jobs", "/llm/v1/assistants", "/llm/v1/backend-api/files", "/llm/v1/chat/completions/../files", "/llm/files", "/v1/files"] {
            XCTAssertTrue(isRejected(decision(path)), path)
        }
    }

    func testOnlyModelEndpointsAreForwarded() {
        XCTAssertFalse(isRejected(decision("/llm/v1/chat/completions")))
        XCTAssertFalse(isRejected(decision("/llm/v1/models", method: "GET")))
        XCTAssertTrue(isRejected(decision("/llm/v1/embeddings", provider: "chatgpt")))
        XCTAssertFalse(isRejected(decision("/llm/v1/models", method: "GET", provider: "chatgpt")))
    }
}
