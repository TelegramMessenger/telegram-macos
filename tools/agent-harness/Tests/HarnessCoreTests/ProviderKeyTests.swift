import XCTest
@testable import HarnessCore

final class ProviderKeyTests: XCTestCase {
    private let ollamaModels = Data(#"{"object":"list","data":[{"id":"gpt-oss:120b"},{"id":"glm-5.3"},{"id":"kimi-k3"}]}"#.utf8)

    private func ollamaCloud() throws -> LLMProvider {
        return try XCTUnwrap(LLMProviders.provider(id: "ollama-cloud"))
    }

    func testOllamaCloudChecksTheKeyWithAChatBecauseItsModelListIsPublic() throws {
        var requests: [URLRequest] = []
        let validator = LLMKeyValidator(fetch: { request in
            requests.append(request)
            if request.url?.path == "/v1/models" {
                return (200, self.ollamaModels)
            }
            return (401, Data(#"{"error":{"message":"Unauthorized"}}"#.utf8))
        })
        guard case .rejected = validator.validate(provider: try ollamaCloud(), key: "not-a-real-key-0123") else {
            return XCTFail("a key the chat endpoint refuses is rejected although the model list answered")
        }
        XCTAssertEqual(requests.map { $0.url?.absoluteString }, ["https://ollama.com/v1/models", "https://ollama.com/v1/chat/completions"])
        let probe = try XCTUnwrap(requests.last)
        XCTAssertEqual(probe.httpMethod, "POST")
        XCTAssertEqual(probe.value(forHTTPHeaderField: "Authorization"), "Bearer not-a-real-key-0123")
        let body = try XCTUnwrap(probe.httpBody.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        XCTAssertEqual(body["model"] as? String, "glm-5.3")
        XCTAssertEqual(body["max_tokens"] as? Int, 1)
    }

    func testOllamaCloudAcceptsAWorkingKeyAndPicksTheAgentModel() throws {
        for status in [200, 429] {
            let validator = LLMKeyValidator(fetch: { request in
                return request.url?.path == "/v1/models" ? (200, self.ollamaModels) : (status, Data("{}".utf8))
            })
            XCTAssertEqual(validator.validate(provider: try ollamaCloud(), key: "good-key-0123456789"), .valid(model: "glm-5.3"), "status \(status)")
        }
    }

    func testOllamaCloudFallsBackToAListedModel() throws {
        let validator = LLMKeyValidator(fetch: { request in
            return request.url?.path == "/v1/models" ? (200, Data(#"{"data":[{"id":"kimi-k3"},{"id":"gemma4:31b"}]}"#.utf8)) : (200, Data("{}".utf8))
        })
        XCTAssertEqual(validator.validate(provider: try ollamaCloud(), key: "good-key-0123456789"), .valid(model: "kimi-k3"))
    }

    func testProvidersWithPrivateModelListsCheckTheKeyOnce() throws {
        var count = 0
        let validator = LLMKeyValidator(fetch: { _ in
            count += 1
            return (200, Data(#"{"data":[{"id":"grok-4"}]}"#.utf8))
        })
        XCTAssertEqual(validator.validate(provider: try XCTUnwrap(LLMProviders.provider(id: "xai")), key: "xai-0123456789"), .valid(model: "grok-4"))
        XCTAssertEqual(count, 1)
    }
}
