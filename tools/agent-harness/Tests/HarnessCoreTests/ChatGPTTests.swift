import XCTest
import Security
@testable import HarnessCore

final class MemoryChatGPTStore: ChatGPTCredentialStore {
    var value: ChatGPTCredentials?

    init(_ value: ChatGPTCredentials? = nil) {
        self.value = value
    }

    func load() -> ChatGPTCredentials? { value }
    func save(_ credentials: ChatGPTCredentials) throws { value = credentials }
}

final class ResponsesBridgeTests: XCTestCase {
    func testChatRequestBecomesResponsesRequest() throws {
        let chat: [String: Any] = [
            "model": "gpt-6.1-sol",
            "stream": true,
            "max_tokens": 4000,
            "temperature": 0.3,
            "reasoning_effort": "high",
            "messages": [
                ["role": "system", "content": "You are the agent."],
                ["role": "user", "content": [["type": "text", "text": "What is this?"], ["type": "image_url", "image_url": ["url": "data:image/png;base64,AAAA"]]]],
                ["role": "assistant", "content": NSNull(), "tool_calls": [["id": "call_1", "type": "function", "function": ["name": "mcp_telegram_read_messages", "arguments": "{\"chat\":\"me\"}"]]]],
                ["role": "tool", "tool_call_id": "call_1", "content": "{\"messages\":[]}"],
                ["role": "assistant", "content": "No messages."]
            ],
            "tools": [["type": "function", "function": ["name": "mcp_telegram_read_messages", "description": "Read messages", "parameters": ["type": "object", "properties": ["chat": ["type": "string"]]]]]],
            "tool_choice": "auto"
        ]
        let request = ResponsesBridge.request(fromChat: chat)
        XCTAssertEqual(request["model"] as? String, "gpt-6.1-sol")
        XCTAssertEqual(request["store"] as? Bool, false)
        XCTAssertEqual(request["stream"] as? Bool, true)
        XCTAssertEqual(request["instructions"] as? String, "You are the agent.")
        for dropped in ["max_tokens", "temperature", "messages", "max_output_tokens", "reasoning_effort"] {
            XCTAssertNil(request[dropped], dropped)
        }
        XCTAssertEqual((request["reasoning"] as? [String: Any])?["effort"] as? String, "high")
        let input = try XCTUnwrap(request["input"] as? [[String: Any]])
        XCTAssertEqual(input.count, 4)
        XCTAssertEqual(input[0]["role"] as? String, "user")
        let content = try XCTUnwrap(input[0]["content"] as? [[String: Any]])
        XCTAssertEqual(content.map { $0["type"] as? String }, ["input_text", "input_image"])
        XCTAssertEqual(content[1]["image_url"] as? String, "data:image/png;base64,AAAA")
        XCTAssertEqual(input[1]["type"] as? String, "function_call")
        XCTAssertEqual(input[1]["call_id"] as? String, "call_1")
        XCTAssertEqual(input[1]["namespace"] as? String, ResponsesBridge.toolNamespace)
        XCTAssertEqual(input[2]["type"] as? String, "function_call_output")
        XCTAssertEqual(input[2]["output"] as? String, "{\"messages\":[]}")
        XCTAssertEqual(((input[3]["content"] as? [[String: Any]])?.first)?["type"] as? String, "output_text")
        let tools = try XCTUnwrap(request["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.count, 1)
        XCTAssertEqual(tools[0]["type"] as? String, "namespace")
        let functions = try XCTUnwrap(tools[0]["tools"] as? [[String: Any]])
        XCTAssertEqual(functions.first?["name"] as? String, "mcp_telegram_read_messages")
        XCTAssertEqual(functions.first?["type"] as? String, "function")
        XCTAssertEqual(request["tool_choice"] as? String, "auto")
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: request))
    }

    func testJSONResponseFormatMovesToText() {
        let request = ResponsesBridge.request(fromChat: ["model": "m", "messages": [["role": "user", "content": "hi"]], "response_format": ["type": "json_schema", "json_schema": ["name": "card", "schema": ["type": "object"]]]])
        let format = (request["text"] as? [String: Any])?["format"] as? [String: Any]
        XCTAssertEqual(format?["type"] as? String, "json_schema")
        XCTAssertEqual(format?["name"] as? String, "card")
        XCTAssertNil(request["tools"])
    }

    func testModelListsFromBothShapes() {
        let plan = Data("{\"models\":[{\"slug\":\"gpt-6.1-sol\",\"display_name\":\"Sol\",\"visibility\":\"list\"},{\"slug\":\"internal\",\"visibility\":\"hide\"}]}".utf8)
        XCTAssertEqual(ResponsesBridge.modelIds(fromResponse: plan), ["gpt-6.1-sol"])
        XCTAssertEqual(ResponsesBridge.modelIds(fromResponse: Data("{\"data\":[{\"id\":\"a\"}]}".utf8)), ["a"])
        let converted = (try? JSONSerialization.jsonObject(with: ResponsesBridge.models(fromResponse: plan))) as? [String: Any]
        XCTAssertEqual((converted?["data"] as? [[String: Any]])?.first?["id"] as? String, "gpt-6.1-sol")
    }

    static func event(_ object: [String: Any]) -> Data {
        var data = Data("event: \(object["type"] as? String ?? "")\n".utf8)
        data.append(Data("data: ".utf8))
        data.append(try! JSONSerialization.data(withJSONObject: object))
        data.append(Data("\n\n".utf8))
        return data
    }

    static var toolCallStream: Data {
        var data = Data()
        data += event(["type": "response.created", "response": ["id": "resp_1"]])
        data += event(["type": "response.output_text.delta", "item_id": "msg_1", "delta": "Let me "])
        data += event(["type": "response.output_text.delta", "item_id": "msg_1", "delta": "check."])
        data += event(["type": "response.output_item.added", "item": ["type": "function_call", "id": "fc_1", "call_id": "call_9", "name": "read", "namespace": "harness", "arguments": ""]])
        data += event(["type": "response.function_call_arguments.delta", "item_id": "fc_1", "delta": "{\"chat\":"])
        data += event(["type": "response.function_call_arguments.delta", "item_id": "fc_1", "delta": "\"me\"}"])
        data += event(["type": "response.output_item.done", "item": ["type": "function_call", "id": "fc_1", "call_id": "call_9", "name": "read", "arguments": "{\"chat\":\"me\"}"]])
        data += event(["type": "response.completed", "response": ["id": "resp_1", "status": "completed", "usage": ["input_tokens": 10, "output_tokens": 5, "total_tokens": 15]]])
        return data
    }

    static func chunks(_ emissions: [ResponsesStreamTranslator.Emission]) -> [[String: Any]] {
        var text = ""
        for case let .chunk(data) in emissions {
            text += String(decoding: data, as: UTF8.self)
        }
        return text.components(separatedBy: "\n\n").compactMap { block in
            guard block.hasPrefix("data: "), block != "data: [DONE]" else { return nil }
            return (try? JSONSerialization.jsonObject(with: Data(block.dropFirst(6).utf8))) as? [String: Any]
        }
    }

    func testPromptCacheKeyIsSharedBySameInstructionsAndCachedTokensAreRead() {
        let system: [String: Any] = ["role": "system", "content": "You are the agent."]
        let first: [String: Any] = ["role": "user", "content": "summarize my chat"]
        let turn1 = ResponsesBridge.request(fromChat: ["model": "m", "messages": [system, first]])
        let turn2 = ResponsesBridge.request(fromChat: ["model": "m", "messages": [system, first, ["role": "assistant", "content": "Done."], ["role": "user", "content": "and translate it"]]])
        let other = ResponsesBridge.request(fromChat: ["model": "m", "messages": [system, ["role": "user", "content": "hello"]]])
        let key = turn1["prompt_cache_key"] as? String
        XCTAssertNotNil(key)
        XCTAssertEqual(key, turn2["prompt_cache_key"] as? String, "later turns of a conversation reuse the cached prefix")
        XCTAssertEqual(key, other["prompt_cache_key"] as? String, "a new conversation reuses the cached instructions")
        XCTAssertNotEqual(key, ResponsesBridge.request(fromChat: ["model": "m", "messages": [["role": "system", "content": "You are another agent."], first]])["prompt_cache_key"] as? String)
        XCTAssertNotEqual(key, ResponsesBridge.request(fromChat: ["model": "m2", "messages": [system, first]])["prompt_cache_key"] as? String)
        XCTAssertEqual(ResponsesBridge.request(fromChat: ["model": "m", "prompt_cache_key": "given", "messages": [first]])["prompt_cache_key"] as? String, "given")

        let translator = ResponsesStreamTranslator(streaming: true, model: "m")
        translator.head(status: 200)
        var data = Data()
        data += Self.event(["type": "response.output_text.delta", "item_id": "msg_1", "delta": "Hi"])
        data += Self.event(["type": "response.completed", "response": ["id": "r", "status": "completed", "usage": ["input_tokens": 12000, "output_tokens": 5, "total_tokens": 12005, "input_tokens_details": ["cached_tokens": 11000], "output_tokens_details": ["reasoning_tokens": 3]]]])
        _ = translator.feed(data)
        _ = translator.finish(transportError: nil)
        XCTAssertEqual(translator.promptTokens, 12000)
        XCTAssertEqual(translator.cachedTokens, 11000)
        XCTAssertEqual(ProxyServer.timing(UpstreamFetcher.Result(status: 200, bytes: 1, error: nil, firstByte: 0.8), translator), " (first byte 0.8s, first output 0.0s, cached 11000/12000 tokens, out 5 tokens, 3 reasoning)", "first output is when the model's first text or tool call arrived, not the backend's acknowledgement")
    }

    func testTheRoutingTokenIsReplayedOnlyWithinOneTurn() {
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
        XCTAssertNil(proxy.turnState(for: "c1", startsTurn: true))
        proxy.keepTurnState("route-a", for: "c1")
        XCTAssertEqual(proxy.turnState(for: "c1", startsTurn: false), "route-a", "calls after a tool result stay on the turn's route")
        proxy.keepTurnState("route-b", for: "c1")
        XCTAssertEqual(proxy.turnState(for: "c1", startsTurn: false), "route-a", "the first token of a turn is kept for the whole turn")
        XCTAssertNil(proxy.turnState(for: "c2", startsTurn: false), "another conversation has its own route")
        XCTAssertNil(proxy.turnState(for: "c1", startsTurn: true), "a new user message starts a new turn without the old token")
        XCTAssertNil(proxy.turnState(for: "c1", startsTurn: false))
        proxy.keepTurnState("", for: "c1")
        XCTAssertNil(proxy.turnState(for: "c1", startsTurn: false))
    }

    func testStreamTranslatesTextAndToolCallsEvenWhenSplit() {
        let translator = ResponsesStreamTranslator(streaming: true, model: "gpt-6.1-sol")
        translator.head(status: 200)
        var emissions: [ResponsesStreamTranslator.Emission] = []
        let stream = ResponsesBridgeTests.toolCallStream
        var offset = 0
        while offset < stream.count {
            let end = min(offset + 37, stream.count)
            emissions += translator.feed(stream.subdata(in: offset..<end))
            offset = end
        }
        emissions += translator.finish()
        XCTAssertEqual(emissions.first, .start)
        XCTAssertEqual(emissions.filter { $0 == .start }.count, 1)
        guard case let .chunk(last) = emissions.last else {
            return XCTFail("no closing chunk")
        }
        XCTAssertEqual(String(decoding: last, as: UTF8.self), "data: [DONE]\n\n")
        let chunks = ResponsesBridgeTests.chunks(emissions)
        let deltas = chunks.compactMap { (($0["choices"] as? [[String: Any]])?.first)?["delta"] as? [String: Any] }
        XCTAssertEqual(deltas.first?["role"] as? String, "assistant")
        XCTAssertEqual(deltas.compactMap { $0["content"] as? String }.joined(), "Let me check.")
        let calls = deltas.compactMap { ($0["tool_calls"] as? [[String: Any]])?.first }
        XCTAssertEqual(calls.first?["id"] as? String, "call_9")
        XCTAssertEqual((calls.first?["function"] as? [String: Any])?["name"] as? String, "read")
        XCTAssertEqual(calls.compactMap { ($0["function"] as? [String: Any])?["arguments"] as? String }.joined(), "{\"chat\":\"me\"}")
        let final = chunks.last
        XCTAssertEqual(((final?["choices"] as? [[String: Any]])?.first)?["finish_reason"] as? String, "tool_calls")
        XCTAssertEqual((final?["usage"] as? [String: Any])?["total_tokens"] as? Int, 15)
    }

    func testNonStreamingRequestGetsOneCompletion() throws {
        let translator = ResponsesStreamTranslator(streaming: false, model: "m")
        translator.head(status: 200)
        let emissions = translator.feed(ResponsesBridgeTests.toolCallStream) + translator.finish()
        XCTAssertEqual(emissions.count, 1)
        guard case let .respond(status, body) = emissions[0] else {
            return XCTFail("expected one response")
        }
        XCTAssertEqual(status, 200)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let choice = try XCTUnwrap((object["choices"] as? [[String: Any]])?.first)
        XCTAssertEqual(choice["finish_reason"] as? String, "tool_calls")
        let message = try XCTUnwrap(choice["message"] as? [String: Any])
        XCTAssertEqual(message["content"] as? String, "Let me check.")
        let call = try XCTUnwrap((message["tool_calls"] as? [[String: Any]])?.first)
        XCTAssertEqual((call["function"] as? [String: Any])?["arguments"] as? String, "{\"chat\":\"me\"}")
    }

    func testUsageLimitBeforeAnyOutputBecomesA429() throws {
        let translator = ResponsesStreamTranslator(streaming: true, model: "m")
        translator.head(status: 200)
        let failed = ResponsesBridgeTests.event(["type": "response.failed", "response": ["error": ["code": "subscription_sharing_usage_limit_exceeded", "message": "limit"]]])
        let emissions = translator.feed(failed) + translator.finish()
        XCTAssertEqual(emissions.count, 1)
        guard case let .respond(status, body) = emissions[0] else {
            return XCTFail("expected an error response")
        }
        XCTAssertEqual(status, 429)
        XCTAssertTrue(String(decoding: body, as: UTF8.self).contains("usage limit"))
    }

    func testFailureAfterOutputEndsTheStreamWithAnError() {
        let translator = ResponsesStreamTranslator(streaming: true, model: "m")
        translator.head(status: 200)
        var emissions = translator.feed(ResponsesBridgeTests.event(["type": "response.output_text.delta", "delta": "Hi"]))
        emissions += translator.feed(ResponsesBridgeTests.event(["type": "error", "code": "server_error", "message": "boom"]))
        emissions += translator.finish()
        let text = emissions.compactMap { emission -> String? in
            if case let .chunk(data) = emission { return String(decoding: data, as: UTF8.self) }
            return nil
        }.joined()
        XCTAssertTrue(text.contains("\"error\""))
        XCTAssertTrue(text.hasSuffix("data: [DONE]\n\n"))
    }

    func testStreamWithoutCompletionIsAFailure() {
        let translator = ResponsesStreamTranslator(streaming: false, model: "m")
        translator.head(status: 200)
        let emissions = translator.feed(ResponsesBridgeTests.event(["type": "response.output_text.delta", "delta": "Hi"])) + translator.finish(transportError: "reset")
        guard case let .respond(status, _) = emissions.last else {
            return XCTFail("expected an error")
        }
        XCTAssertEqual(status, 502)
    }

    func testUpstreamErrorStatusKeepsStatusWithFriendlyMessage() {
        let translator = ResponsesStreamTranslator(streaming: true, model: "m")
        translator.head(status: 403)
        XCTAssertTrue(translator.feed(Data("{\"error\":{\"code\":\"subscription_sharing_user_not_eligible\",\"message\":\"no\"}}".utf8)).isEmpty)
        guard case let .respond(status, body) = translator.finish().first else {
            return XCTFail("expected an error")
        }
        XCTAssertEqual(status, 403)
        XCTAssertTrue(String(decoding: body, as: UTF8.self).contains("Plus or Pro"))
    }
}

final class ChatGPTAccountTests: XCTestCase {
    var requests: [URLRequest] = []

    func form(_ request: URLRequest) -> [String: String] {
        return ChatGPTLoopback.parse(query: String(decoding: request.httpBody ?? Data(), as: UTF8.self))
    }

    func signedIn(expiresIn: TimeInterval) -> ChatGPTCredentials {
        return ChatGPTCredentials(clientId: "oaiapp_1", hostId: "urn:uuid:host", email: "a@b.c", accessToken: "old-access", refreshToken: "old-refresh", expiresAt: Date().addingTimeInterval(expiresIn), scopes: ["openid", ChatGPTAccount.planScope])
    }

    func testAStatusCheckDoesNotWaitForASlowRenewal() throws {
        let store = MemoryChatGPTStore(signedIn(expiresIn: 60))
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let account = ChatGPTAccount(store: store, fetch: { _ in
            entered.signal()
            release.wait()
            return (200, Data("{\"access_token\":\"new-access\",\"refresh_token\":\"new-refresh\",\"expires_in\":3600}".utf8))
        })
        let renewed = expectation(description: "renewed")
        DispatchQueue.global().async {
            XCTAssertEqual(try? account.accessToken().get(), "new-access")
            renewed.fulfill()
        }
        XCTAssertEqual(entered.wait(timeout: .now() + 5), .success)
        let started = Date()
        XCTAssertTrue(account.isSignedIn)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5, "the window's status check doesn't wait on the network")
        release.signal()
        wait(for: [renewed], timeout: 5)
        XCTAssertEqual(store.value?.refreshToken, "new-refresh")
    }

    func testSigningOutDuringARenewalIsNotUndoneByIt() throws {
        let store = MemoryChatGPTStore(signedIn(expiresIn: 60))
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let account = ChatGPTAccount(store: store, fetch: { _ in
            entered.signal()
            release.wait()
            return (200, Data("{\"access_token\":\"new-access\",\"refresh_token\":\"new-refresh\",\"expires_in\":3600}".utf8))
        })
        let renewed = expectation(description: "renewed")
        DispatchQueue.global().async {
            _ = account.accessToken()
            renewed.fulfill()
        }
        XCTAssertEqual(entered.wait(timeout: .now() + 5), .success)
        account.signOut()
        release.signal()
        wait(for: [renewed], timeout: 5)
        XCTAssertFalse(account.isSignedIn, "the renewal that was under way doesn't sign the user back in")
        XCTAssertNotEqual(store.value?.refreshToken, "new-refresh")
    }

    func testAFailedRenewalIsNotRetriedOnEveryCallWhileTheTokenStillWorks() throws {
        var clock = Date()
        var calls = 0
        let account = ChatGPTAccount(store: MemoryChatGPTStore(signedIn(expiresIn: 200)), fetch: { _ in
            calls += 1
            return nil
        }, now: { clock })
        guard case .failure = account.accessToken() else {
            return XCTFail("the first renewal fails")
        }
        XCTAssertEqual(try account.accessToken().get(), "old-access", "the token still works for a few minutes")
        XCTAssertEqual(calls, 1, "no second network wait right after a failure")
        clock = clock.addingTimeInterval(ChatGPTAccount.renewalBackoff + 1)
        _ = account.accessToken()
        XCTAssertEqual(calls, 2, "it tries again after the pause")
        clock = clock.addingTimeInterval(400)
        _ = account.accessToken()
        XCTAssertEqual(calls, 3, "an expired token is always renewed")
    }

    func testAFailedRenewalWithNoUsableTokenWaitsBeforeTheNextTry() throws {
        var clock = Date()
        var calls = 0
        let account = ChatGPTAccount(store: MemoryChatGPTStore(signedIn(expiresIn: -10)), fetch: { _ in
            calls += 1
            return nil
        }, now: { clock })
        guard case .failure = account.accessToken() else {
            return XCTFail("the first renewal fails")
        }
        guard case let .failure(error) = account.accessToken() else {
            return XCTFail("there is no token to fall back on")
        }
        XCTAssertTrue(error.retryable)
        XCTAssertEqual(calls, 1, "every model call right after a failed renewal doesn't hit the token endpoint again")
        clock = clock.addingTimeInterval(ChatGPTAccount.renewalBackoff + 1)
        _ = account.accessToken()
        XCTAssertEqual(calls, 2, "it tries again after the pause")
    }

    func testTheFetchWaitsAsLongAsTheRequestItself() {
        XCTAssertEqual(LLMKeyValidator.fetchWait(URLRequest(url: URL(string: "https://a.b")!, timeoutInterval: 30)), 35, "a late answer carrying a new refresh token isn't thrown away")
        XCTAssertEqual(LLMKeyValidator.fetchWait(URLRequest(url: URL(string: "https://a.b")!, timeoutInterval: 2)), 7)
        XCTAssertEqual(LLMKeyValidator.fetchWait(URLRequest(url: URL(string: "https://a.b")!, timeoutInterval: 600)), 65)
    }

    func testFreshTokenIsUsedWithoutNetwork() {
        let account = ChatGPTAccount(store: MemoryChatGPTStore(signedIn(expiresIn: 3000))) { _ in
            XCTFail("no request expected")
            return nil
        }
        XCTAssertEqual(try account.accessToken().get(), "old-access")
    }

    func testExpiringTokenRefreshesAndKeepsRotatedRefreshToken() throws {
        let store = MemoryChatGPTStore(signedIn(expiresIn: 60))
        let account = ChatGPTAccount(store: store) { request in
            self.requests.append(request)
            return (200, Data("{\"access_token\":\"new-access\",\"refresh_token\":\"new-refresh\",\"expires_in\":3600,\"scope\":\"openid chatgpt.tokens.use.direct\"}".utf8))
        }
        XCTAssertEqual(try account.accessToken().get(), "new-access")
        let fields = form(try XCTUnwrap(requests.first))
        XCTAssertEqual(requests.first?.url?.absoluteString, ChatGPTAccount.tokenURL)
        XCTAssertEqual(fields["grant_type"], "refresh_token")
        XCTAssertEqual(fields["client_id"], "oaiapp_1")
        XCTAssertEqual(fields["refresh_token"], "old-refresh")
        XCTAssertEqual(fields["resource"], ChatGPTAccount.resource)
        XCTAssertNil(fields["scope"])
        XCTAssertEqual(store.value?.refreshToken, "new-refresh")
        XCTAssertGreaterThan(store.value?.expiresAt ?? .distantPast, Date().addingTimeInterval(3000))
        XCTAssertEqual(try account.accessToken().get(), "new-access")
        XCTAssertEqual(requests.count, 1)
    }

    func testTheSignInIsRenewedAheadOfTimeSoAModelCallNeverWaitsForIt() throws {
        let store = MemoryChatGPTStore(signedIn(expiresIn: 600))
        let account = ChatGPTAccount(store: store) { request in
            self.requests.append(request)
            return (200, Data("{\"access_token\":\"new-access\",\"refresh_token\":\"new-refresh\",\"expires_in\":3600}".utf8))
        }
        XCTAssertEqual(try account.accessToken().get(), "old-access", "ten minutes left is still fine for a call")
        XCTAssertTrue(requests.isEmpty)
        account.renewIfExpiring()
        XCTAssertEqual(requests.count, 1, "but the background renewal takes it now")
        XCTAssertEqual(try account.accessToken().get(), "new-access")
        account.renewIfExpiring()
        XCTAssertEqual(requests.count, 1, "a fresh token isn't renewed again")
        let signedOut = ChatGPTAccount(store: MemoryChatGPTStore(signedIn(expiresIn: 60).signedOut)) { _ in
            XCTFail("no request when signed out")
            return nil
        }
        signedOut.renewIfExpiring()
    }

    func testARenewalThatCanPassLaterIsMarkedRetryableAndAnEndedSignInIsNot() {
        let offline = ChatGPTAccount(store: MemoryChatGPTStore(signedIn(expiresIn: 60))) { _ in nil }
        guard case let .failure(unreachable) = offline.accessToken() else { return XCTFail("offline renewal fails") }
        XCTAssertTrue(unreachable.retryable, "the proxy answers 503 so the agent retries the call")
        let busy = ChatGPTAccount(store: MemoryChatGPTStore(signedIn(expiresIn: 60))) { _ in (503, Data("{}".utf8)) }
        guard case let .failure(serverBusy) = busy.accessToken() else { return XCTFail("a 503 renewal fails") }
        XCTAssertTrue(serverBusy.retryable)
        let ended = ChatGPTAccount(store: MemoryChatGPTStore(signedIn(expiresIn: 60))) { _ in (400, Data("{\"error\":\"refresh_token_reused\"}".utf8)) }
        guard case let .failure(signedOut) = ended.accessToken() else { return XCTFail("a reused token fails") }
        XCTAssertFalse(signedOut.retryable, "an ended sign-in needs the user")
    }

    func testARenewedSignInSurvivesAKeychainThatRefusesTheWriteForAWhile() throws {
        var stored: String?
        var refuse = true
        let store = KeychainChatGPTStore(read: { stored }, write: { text in
            if refuse {
                throw HarnessFailure("keychain locked")
            }
            stored = text
        })
        let renewed = signedIn(expiresIn: 3600)
        XCTAssertThrowsError(try store.save(renewed))
        XCTAssertEqual(store.load()?.refreshToken, renewed.refreshToken, "the rotated refresh token stays in memory, not lost")
        XCTAssertNil(stored)
        refuse = false
        XCTAssertEqual(store.load()?.refreshToken, renewed.refreshToken)
        XCTAssertNotNil(stored, "the next read writes it once the keychain takes it")
    }

    func testARefusedTokenDoesNotSignOutWhenTheKeychainHoldsANewerOne() throws {
        var stored: String?
        let store = KeychainChatGPTStore(read: { stored }, write: { stored = $0 })
        try store.save(signedIn(expiresIn: -10))
        XCTAssertEqual(store.load()?.refreshToken, "old-refresh")
        var newer = signedIn(expiresIn: -10)
        newer.refreshToken = "newer-refresh"
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        stored = String(decoding: try encoder.encode(newer), as: UTF8.self)
        var sent: [String] = []
        var ended = 0
        let account = ChatGPTAccount(store: store) { request in
            let token = self.form(request)["refresh_token"] ?? ""
            sent.append(token)
            if token == "old-refresh" {
                return (400, Data("{\"error\":\"refresh_token_reused\"}".utf8))
            }
            return (200, Data("{\"access_token\":\"fresh-access\",\"refresh_token\":\"newest-refresh\",\"expires_in\":3600}".utf8))
        }
        account.onSignInEnded = { ended += 1 }
        XCTAssertEqual(try account.accessToken().get(), "fresh-access", "the cached copy was stale; the newer token in the Keychain is used instead of signing out")
        XCTAssertEqual(sent, ["old-refresh", "newer-refresh"])
        XCTAssertEqual(store.load()?.refreshToken, "newest-refresh")
        XCTAssertTrue(account.isSignedIn)
        XCTAssertEqual(ended, 0)
    }

    func testARefusedTokenSignsOutOnceWhenTheNewerOneIsRefusedToo() throws {
        var stored: String?
        let store = KeychainChatGPTStore(read: { stored }, write: { stored = $0 })
        try store.save(signedIn(expiresIn: -10))
        _ = store.load()
        var newer = signedIn(expiresIn: -10)
        newer.refreshToken = "newer-refresh"
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        stored = String(decoding: try encoder.encode(newer), as: UTF8.self)
        var calls = 0
        var ended = 0
        let account = ChatGPTAccount(store: store) { _ in
            calls += 1
            return (400, Data("{\"error\":\"invalid_grant\"}".utf8))
        }
        account.onSignInEnded = { ended += 1 }
        XCTAssertThrowsError(try account.accessToken().get())
        XCTAssertEqual(calls, 2, "the newer token is tried once, not in a loop")
        XCTAssertEqual(ended, 1)
        XCTAssertFalse(account.isSignedIn)
        XCTAssertEqual(store.load()?.email, "a@b.c", "the account is still known, so the app can say who to sign in as")
    }

    func testTheSpareKeychainSlotTakesAWriteThePrimaryRefusesAndTheNewestSlotIsRead() throws {
        func text(_ token: String, _ stamp: Double) -> String {
            return "{\"refreshToken\":\"\(token)\",\"savedAt\":\(stamp)}"
        }
        let spare = KeychainChatGPTStore.spareAccount
        var items: [String: String] = ["chatgpt": text("old", 1)]
        var refused: Set<String> = ["chatgpt"]
        var stuck: Set<String> = []
        var unreadable: Set<String> = []
        let slots = KeychainChatGPTStore.slots(get: { account in
            if unreadable.contains(account) {
                throw HarnessFailure("not allowed")
            }
            return items[account]
        }, set: { account, text in
            if refused.contains(account) {
                throw HarnessFailure("not allowed")
            }
            items[account] = text
        }, remove: { account in
            if stuck.contains(account) {
                throw HarnessFailure("not allowed")
            }
            items[account] = nil
        })
        try slots.write(text("rotated", 2))
        XCTAssertEqual(items["chatgpt"], text("old", 1), "an item made by an earlier build can refuse this build's write")
        XCTAssertEqual(items[spare], text("rotated", 2))
        XCTAssertEqual(try slots.read(), text("rotated", 2), "a restart reads the rotated token, not the one ChatGPT already retired")
        refused = []
        try slots.write(text("next", 3))
        XCTAssertEqual(items["chatgpt"], text("next", 3))
        XCTAssertNil(items[spare], "the spare is dropped once the main item takes writes again")
        items[spare] = text("stale", 2)
        stuck = [spare]
        refused = [spare]
        try slots.write(text("last", 4))
        XCTAssertEqual(items[spare], text("stale", 2), "this spare can be neither removed nor rewritten")
        XCTAssertEqual(try slots.read(), text("last", 4), "the newer of the two is read, so a stuck spare never shadows a newer token")
        unreadable = [spare]
        XCTAssertEqual(try slots.read(), text("last", 4), "a spare that can't be read doesn't hide the main item")
        unreadable = ["chatgpt"]
        XCTAssertEqual(try slots.read(), text("stale", 2), "with the main item unreadable the spare is all there is")
        unreadable = ["chatgpt", spare]
        XCTAssertThrowsError(try slots.read(), "nothing readable is an error, not a signed-out account")
        unreadable = []
        items = ["chatgpt": "{\"refreshToken\":\"unstamped\"}", spare: text("kept", 2)]
        XCTAssertEqual(try slots.read(), text("kept", 2), "an item an earlier build wrote carries no stamp and counts as older")
        refused = ["chatgpt", spare]
        XCTAssertThrowsError(try slots.write(text("lost", 5)))
    }

    func testEverySaveIsStampedLaterThanTheLastSoTheNewestSlotCanBeTold() throws {
        var stored: String?
        let store = KeychainChatGPTStore(read: { stored }, write: { stored = $0 })
        try store.save(signedIn(expiresIn: 60))
        let first = KeychainChatGPTStore.stamp(stored ?? "")
        XCTAssertGreaterThan(first, 0)
        let saved = signedIn(expiresIn: 120)
        try store.save(saved)
        XCTAssertGreaterThan(KeychainChatGPTStore.stamp(stored ?? ""), first, "also when the clock didn't move between two saves")
        let loaded = try XCTUnwrap(store.fresh())
        XCTAssertEqual(loaded.signedOut, saved.signedOut, "the stamp is not part of the sign-in")
        XCTAssertEqual(loaded.refreshToken, saved.refreshToken)
        XCTAssertEqual(loaded.scopes, saved.scopes)
        XCTAssertEqual(loaded.expiresAt?.timeIntervalSince1970 ?? 0, saved.expiresAt?.timeIntervalSince1970 ?? 1, accuracy: 0.001)
        stored = stored?.replacingOccurrences(of: "\"savedAt\":", with: "\"savedAt\":9")
        let future = KeychainChatGPTStore.stamp(stored ?? "")
        XCTAssertEqual(store.fresh()?.refreshToken, "old-refresh")
        try store.save(signedIn(expiresIn: 180))
        XCTAssertGreaterThan(KeychainChatGPTStore.stamp(stored ?? ""), future, "a stamp from a clock that ran ahead is still passed")
    }

    func testAKeychainThatCantBeReadForAMomentDoesNotLookSignedOut() throws {
        var stored: String?
        var broken = false
        let store = KeychainChatGPTStore(read: {
            if broken {
                throw HarnessFailure("keychain locked")
            }
            return stored
        }, write: { stored = $0 })
        try store.save(signedIn(expiresIn: 3600))
        broken = true
        XCTAssertEqual(store.fresh()?.refreshToken, "old-refresh", "the last sign-in that was read is kept while the Keychain can't be read")
        let account = ChatGPTAccount(store: store) { _ in nil }
        XCTAssertTrue(account.isSignedIn)
        broken = false
        stored = nil
        XCTAssertNil(store.fresh(), "an item that is really gone is gone")
    }

    func testQuittingWaitsForARenewalAndFlushesAnUnsavedOne() throws {
        var stored: String?
        var refuse = true
        let store = KeychainChatGPTStore(read: { stored }, write: { text in
            if refuse {
                throw HarnessFailure("keychain locked")
            }
            stored = text
        })
        XCTAssertThrowsError(try store.save(signedIn(expiresIn: 60)))
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let account = ChatGPTAccount(store: store, fetch: { _ in
            entered.signal()
            release.wait()
            return (200, Data("{\"access_token\":\"new-access\",\"refresh_token\":\"new-refresh\",\"expires_in\":3600}".utf8))
        })
        let renewed = expectation(description: "renewed")
        DispatchQueue.global().async {
            _ = account.accessToken()
            renewed.fulfill()
        }
        XCTAssertEqual(entered.wait(timeout: .now() + 5), .success)
        let started = Date()
        account.close(within: 0.2)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2, "quitting gives up on a renewal that doesn't come back")
        XCTAssertNil(stored)
        refuse = false
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { release.signal() }
        account.close(within: 5)
        XCTAssertTrue(stored?.contains("new-refresh") ?? false, "the rotated token is in the Keychain when the wait returns, before the app exits")
        wait(for: [renewed], timeout: 5)
    }

    func testQuittingWritesASignInThatWasStillOnlyInMemory() throws {
        var stored: String?
        var refuse = true
        let store = KeychainChatGPTStore(read: { stored }, write: { text in
            if refuse {
                throw HarnessFailure("keychain locked")
            }
            stored = text
        })
        XCTAssertThrowsError(try store.save(signedIn(expiresIn: 3600)))
        let account = ChatGPTAccount(store: store) { _ in nil }
        refuse = false
        XCTAssertNil(stored)
        account.close(within: 1)
        XCTAssertTrue(stored?.contains("old-refresh") ?? false)
    }

    func testNoRenewalStartsOnceQuittingBegan() throws {
        var calls = 0
        let fetch: ChatGPTAccount.Fetch = { _ in
            calls += 1
            return (200, Data("{\"access_token\":\"new-access\",\"refresh_token\":\"new-refresh\",\"expires_in\":3600}".utf8))
        }
        let valid = ChatGPTAccount(store: MemoryChatGPTStore(signedIn(expiresIn: 60)), fetch: fetch)
        valid.close(within: 1)
        XCTAssertEqual(try valid.accessToken().get(), "old-access", "a token that still works is handed out; a renewal the exit would cut off could lose the rotated token")
        let expired = ChatGPTAccount(store: MemoryChatGPTStore(signedIn(expiresIn: -10)), fetch: fetch)
        expired.close(within: 1)
        guard case let .failure(error) = expired.accessToken() else { return XCTFail("nothing to hand out") }
        XCTAssertTrue(error.retryable)
        XCTAssertEqual(calls, 0)
    }

    func testARefusalWrittenAsAnObjectEndsTheSignInToo() {
        for body in ["{\"error\":{\"code\":\"refresh_token_reused\",\"message\":\"used\"}}", "{\"code\":\"refresh_token_expired\"}"] {
            let store = MemoryChatGPTStore(signedIn(expiresIn: -10))
            var ended = 0
            let account = ChatGPTAccount(store: store) { _ in (401, Data(body.utf8)) }
            account.onSignInEnded = { ended += 1 }
            guard case let .failure(error) = account.accessToken() else { return XCTFail("a refused renewal fails") }
            XCTAssertFalse(error.retryable, body)
            XCTAssertEqual(ended, 1, body)
            XCTAssertFalse(account.isSignedIn, body)
        }
        XCTAssertEqual(ChatGPTAccount.errorCode(["error": "invalid_grant"]), "invalid_grant")
        XCTAssertEqual(ChatGPTAccount.errorCode(["error": ["message": "no code"]]), "")
    }

    func testASignInThatChangesTwiceDuringOneRenewalIsNotSignedOut() throws {
        var stored: String?
        let store = KeychainChatGPTStore(read: { stored }, write: { stored = $0 })
        try store.save(signedIn(expiresIn: -10))
        _ = store.load()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        func put(_ token: String) throws {
            var next = signedIn(expiresIn: -10)
            next.refreshToken = token
            stored = String(decoding: try encoder.encode(next), as: UTF8.self)
        }
        try put("second-refresh")
        var sent: [String] = []
        var ended = 0
        let account = ChatGPTAccount(store: store) { request in
            let token = self.form(request)["refresh_token"] ?? ""
            sent.append(token)
            if token == "second-refresh" {
                try? put("third-refresh")
            }
            return (400, Data("{\"error\":\"refresh_token_reused\"}".utf8))
        }
        account.onSignInEnded = { ended += 1 }
        guard case let .failure(error) = account.accessToken() else { return XCTFail("both tokens were refused") }
        XCTAssertEqual(sent, ["old-refresh", "second-refresh"])
        XCTAssertTrue(error.retryable, "the third sign-in is tried by the next call")
        XCTAssertEqual(ended, 0)
        XCTAssertEqual(store.fresh()?.refreshToken, "third-refresh", "a sign-in nobody refused is never marked signed out")
    }

    func testTheEndOfASignInIsToldAfterTheRenewalLetGoSoTheListenerCanAskAgain() {
        let account = ChatGPTAccount(store: MemoryChatGPTStore(signedIn(expiresIn: -10))) { _ in (400, Data("{\"error\":\"invalid_grant\"}".utf8)) }
        let asked = expectation(description: "asked again")
        account.onSignInEnded = {
            _ = account.accessToken()
            account.close(within: 1)
            asked.fulfill()
        }
        DispatchQueue.global().async {
            _ = account.accessToken()
        }
        wait(for: [asked], timeout: 5)
    }

    func testRevokedRefreshSignsOutButKeepsRegistration() {
        let store = MemoryChatGPTStore(signedIn(expiresIn: -10))
        let account = ChatGPTAccount(store: store) { _ in (400, Data("{\"error\":\"refresh_token_reused\"}".utf8)) }
        XCTAssertThrowsError(try account.accessToken().get())
        XCTAssertFalse(store.value?.isSignedIn ?? true)
        XCTAssertEqual(store.value?.clientId, "oaiapp_1")
        XCTAssertEqual(store.value?.hostId, "urn:uuid:host")
    }

    func testTemporaryRefreshFailureKeepsSignIn() {
        let store = MemoryChatGPTStore(signedIn(expiresIn: -10))
        let account = ChatGPTAccount(store: store) { _ in (503, Data("{}".utf8)) }
        XCTAssertThrowsError(try account.accessToken().get())
        XCTAssertTrue(store.value?.isSignedIn ?? false)
    }

    func testFirstSignInRegistersAndReauthorizationReusesClient() throws {
        let fresh = ChatGPTAccount(store: MemoryChatGPTStore()) { _ in nil }
        let first = fresh.beginSignIn(redirectURI: "http://127.0.0.1:1455/auth/callback")
        let query = ChatGPTLoopback.parse(query: first.url.query ?? "")
        XCTAssertEqual(first.url.absoluteString.components(separatedBy: "?").first, ChatGPTAccount.authorizeURL)
        XCTAssertEqual(query["client_id"], ChatGPTAccount.registrationClient)
        XCTAssertEqual(query["agent_name_hint"], ChatGPTAccount.appName)
        XCTAssertEqual(query["scope"], ChatGPTAccount.scope)
        XCTAssertEqual(query["code_challenge_method"], "S256")
        XCTAssertEqual(query["resource"], ChatGPTAccount.resource)
        XCTAssertEqual(query["redirect_uri"], "http://127.0.0.1:1455/auth/callback")
        XCTAssertTrue(query["ext_agent_host_id"]?.hasPrefix("urn:uuid:") ?? false)
        XCTAssertNotEqual(query["code_challenge"], first.verifier)
        let again = ChatGPTAccount(store: MemoryChatGPTStore(signedIn(expiresIn: 0).signedOut)) { _ in nil }.beginSignIn(redirectURI: "http://127.0.0.1:9/auth/callback")
        let second = ChatGPTLoopback.parse(query: again.url.query ?? "")
        XCTAssertEqual(second["client_id"], "oaiapp_1")
        XCTAssertNil(second["agent_name_hint"])
        XCTAssertEqual(second["ext_agent_host_id"], "urn:uuid:host")
        XCTAssertEqual(second["login_hint"], "a@b.c")
    }

    func testSignInVerifiesTheIdTokenAndSavesPlanScope() throws {
        let key = try TestRSAKey()
        let store = MemoryChatGPTStore()
        var nonce = ""
        let account = ChatGPTAccount(store: store) { request in
            self.requests.append(request)
            if request.url?.absoluteString == ChatGPTAccount.jwksURL {
                return (200, key.jwks)
            }
            let token = key.sign(["iss": ChatGPTAccount.issuer, "aud": "oaiapp_new", "sub": "user-1", "email": "me@example.com", "nonce": nonce, "exp": Int(Date().timeIntervalSince1970) + 600])
            return (200, try! JSONSerialization.data(withJSONObject: ["access_token": "access", "refresh_token": "refresh", "id_token": token, "expires_in": 3600, "scope": "openid email offline_access resource.invoke chatgpt.tokens.use.direct"]))
        }
        let authorization = account.beginSignIn(redirectURI: "http://127.0.0.1:1455/auth/callback")
        nonce = authorization.nonce
        XCTAssertThrowsError(try account.completeSignIn(authorization, callback: ["state": "other", "code": "c", "client_id": "oaiapp_new"]).get())
        XCTAssertThrowsError(try account.completeSignIn(authorization, callback: ["state": authorization.state, "error": "access_denied"]).get())
        let credentials = try account.completeSignIn(authorization, callback: ["state": authorization.state, "code": "the-code", "client_id": "oaiapp_new"]).get()
        XCTAssertEqual(credentials.clientId, "oaiapp_new")
        XCTAssertEqual(credentials.email, "me@example.com")
        XCTAssertTrue(credentials.canUsePlan)
        XCTAssertEqual(store.value, credentials)
        let exchange = form(try XCTUnwrap(requests.first { $0.url?.absoluteString == ChatGPTAccount.tokenURL }))
        XCTAssertEqual(exchange["grant_type"], "authorization_code")
        XCTAssertEqual(exchange["code"], "the-code")
        XCTAssertEqual(exchange["code_verifier"], authorization.verifier)
        XCTAssertEqual(exchange["client_id"], "oaiapp_new")
        XCTAssertTrue(account.isSignedIn)
    }

    func testIdTokenWithWrongNonceOrSignatureIsRejected() throws {
        let key = try TestRSAKey()
        let other = try TestRSAKey()
        let account = ChatGPTAccount(store: MemoryChatGPTStore()) { _ in (200, key.jwks) }
        let claims: [String: Any] = ["iss": ChatGPTAccount.issuer, "aud": "c", "sub": "s", "nonce": "n", "exp": Int(Date().timeIntervalSince1970) + 600]
        XCTAssertNoThrow(try account.verifyIdToken(key.sign(claims), clientId: "c", nonce: "n").get())
        XCTAssertThrowsError(try account.verifyIdToken(key.sign(claims), clientId: "c", nonce: "x").get())
        XCTAssertThrowsError(try account.verifyIdToken(key.sign(claims), clientId: "d", nonce: "n").get())
        XCTAssertThrowsError(try account.verifyIdToken(other.sign(claims, kid: key.kid), clientId: "c", nonce: "n").get())
    }

    func testLoopbackReceivesTheBrowserCallback() throws {
        let loopback = try ChatGPTLoopback()
        XCTAssertTrue(loopback.redirectURI.hasPrefix("http://127.0.0.1:"))
        XCTAssertTrue(loopback.redirectURI.hasSuffix("/auth/callback"))
        let url = URL(string: loopback.redirectURI + "?code=abc&state=xyz")!
        let page = expectation(description: "page")
        var html = ""
        URLSession.shared.dataTask(with: url) { data, _, _ in
            html = String(decoding: data ?? Data(), as: UTF8.self)
            page.fulfill()
        }.resume()
        let query = loopback.waitForCallback(timeout: 10)
        XCTAssertEqual(query?["code"], "abc")
        XCTAssertEqual(query?["state"], "xyz")
        wait(for: [page], timeout: 10)
        XCTAssertTrue(html.contains("Signed in"))
    }
}

final class ChatGPTProxyTests: XCTestCase {
    override func setUp() {
        StubProtocol.requests = []
        StubProtocol.bodies = []
        StubProtocol.silentRequests = 0
        UpstreamFetcher.protocolClasses = [StubProtocol.self]
    }

    override func tearDown() {
        UpstreamFetcher.protocolClasses = nil
        StubProtocol.silentRequests = 0
        StubProtocol.stallAfter = nil
        ProxyServer.chatGPTFirstByteTimeout = 45
        ProxyServer.chatGPTIdleTimeout = 240
    }

    func makeProxy(signedIn: Bool = true) -> ProxyServer {
        var config = HarnessConfig.default
        config.use(LLMProviders.provider(id: "chatgpt")!, model: "gpt-6.1-sol")
        let proxy = ProxyServer(config: config, llmKey: "chatgpt", agentAPIKey: "agent-key-0123456789", journal: Journal(url: nil), usageURL: nil)
        let credentials = ChatGPTCredentials(clientId: "oaiapp_1", accessToken: "plan-access", refreshToken: "r", expiresAt: Date().addingTimeInterval(3600), scopes: [ChatGPTAccount.planScope])
        proxy.chatGPT = ChatGPTAccount(store: MemoryChatGPTStore(signedIn ? credentials : credentials.signedOut)) { _ in nil }
        return proxy
    }

    func testChatCompletionGoesToResponsesWithPlanToken() throws {
        StubProtocol.respond = { _ in (200, ["Content-Type": "text/event-stream"], ResponsesBridgeTests.toolCallStream) }
        let body = "{\"model\":\"gpt-6.1-sol\",\"stream\":true,\"max_tokens\":9000,\"messages\":[{\"role\":\"system\",\"content\":\"be brief\"},{\"role\":\"user\",\"content\":\"hi\"}]}"
        let result = exchange("POST /llm/v1/chat/completions HTTP/1.1\r\nAuthorization: Bearer vm-placeholder\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: makeProxy().serve)
        XCTAssertTrue(result.head.hasPrefix("HTTP/1.1 200"), result.head)
        XCTAssertTrue(result.head.contains("text/event-stream"))
        XCTAssertTrue(result.body.contains("chat.completion.chunk"))
        XCTAssertTrue(result.body.hasSuffix("data: [DONE]\n\n"))
        let upstream = try XCTUnwrap(StubProtocol.requests.first)
        XCTAssertEqual(upstream.url?.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertEqual(upstream.value(forHTTPHeaderField: "Authorization"), "Bearer plan-access")
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: StubProtocol.bodies[0]) as? [String: Any])
        XCTAssertEqual(sent["store"] as? Bool, false)
        XCTAssertEqual(sent["instructions"] as? String, "be brief")
        XCTAssertNil(sent["max_tokens"])
        XCTAssertNil(sent["messages"])
        let key = try XCTUnwrap(sent["prompt_cache_key"] as? String)
        XCTAssertEqual(upstream.value(forHTTPHeaderField: "session_id"), key, "the session header keeps a conversation on the server that holds its cached prefix")
        XCTAssertEqual(upstream.value(forHTTPHeaderField: "conversation_id"), key)
    }

    func testChatGPTsRetryAfterReachesTheAgent() {
        StubProtocol.respond = { _ in (429, ["Content-Type": "application/json", "Retry-After": "7"], Data("{\"error\":{\"message\":\"Rate limit reached\",\"type\":\"rate_limit_exceeded\"}}".utf8)) }
        let body = "{\"model\":\"gpt-6.1-sol\",\"stream\":true,\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}]}"
        let result = exchange("POST /llm/v1/chat/completions HTTP/1.1\r\nAuthorization: Bearer vm-placeholder\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: makeProxy().serve)
        XCTAssertTrue(result.head.hasPrefix("HTTP/1.1 429"), result.head)
        XCTAssertTrue(result.head.contains("Retry-After: 7"), "the agent's client waits as long as ChatGPT asked: \(result.head)")
    }

    func testSilentChatGPTIsRetriedThenFailsInsteadOfHanging() {
        ProxyServer.chatGPTFirstByteTimeout = 0.5
        StubProtocol.respond = { _ in (200, ["Content-Type": "text/event-stream"], ResponsesBridgeTests.toolCallStream) }
        let body = "{\"model\":\"gpt-6.1-sol\",\"stream\":true,\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}]}"
        let raw = "POST /llm/v1/chat/completions HTTP/1.1\r\nAuthorization: Bearer vm-placeholder\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
        StubProtocol.silentRequests = 1
        let recovered = exchange(raw, serve: makeProxy().serve)
        XCTAssertTrue(recovered.head.hasPrefix("HTTP/1.1 200"), recovered.head)
        XCTAssertTrue(recovered.body.contains("chat.completion.chunk"))
        XCTAssertTrue(recovered.body.hasSuffix("data: [DONE]\n\n"))
        XCTAssertEqual(StubProtocol.requests.count, 2)
        StubProtocol.requests = []
        StubProtocol.silentRequests = 10
        let started = Date()
        let failed = exchange(raw, serve: makeProxy().serve)
        XCTAssertTrue(failed.head.hasPrefix("HTTP/1.1 504"), failed.head)
        XCTAssertTrue(failed.head.contains("x-should-retry: false"), "the SDK must not stack its own retries on the harness's")
        XCTAssertTrue(failed.body.contains("not answering"))
        XCTAssertEqual(StubProtocol.requests.count, ProxyServer.chatGPTAttempts)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testARepeatRightAfterGivingUpIsAnsweredWithoutWaitingAgain() {
        ProxyServer.chatGPTFirstByteTimeout = 0.3
        StubProtocol.respond = { _ in (200, ["Content-Type": "text/event-stream"], ResponsesBridgeTests.toolCallStream) }
        StubProtocol.silentRequests = 100
        let proxy = makeProxy()
        func request(_ body: String) -> String {
            return "POST /llm/v1/chat/completions HTTP/1.1\r\nAuthorization: Bearer vm-placeholder\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
        }
        let streamed = exchange(request("{\"model\":\"gpt-6.1-sol\",\"stream\":true,\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}]}"), serve: proxy.serve)
        XCTAssertTrue(streamed.head.hasPrefix("HTTP/1.1 504"), streamed.head)
        XCTAssertEqual(StubProtocol.requests.count, ProxyServer.chatGPTAttempts)
        let started = Date()
        let fallback = exchange(request("{\"model\":\"gpt-6.1-sol\",\"stream\":false,\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}]}"), serve: proxy.serve)
        XCTAssertTrue(fallback.head.hasPrefix("HTTP/1.1 504"), fallback.head)
        XCTAssertTrue(fallback.head.contains("x-should-retry: false"))
        XCTAssertEqual(StubProtocol.requests.count, ProxyServer.chatGPTAttempts, "the agent's non-streaming fallback doesn't wait on ChatGPT again")
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.3)
        StubProtocol.silentRequests = 0
        StubProtocol.requests = []
        let other = exchange(request("{\"model\":\"gpt-6.1-sol\",\"stream\":true,\"messages\":[{\"role\":\"system\",\"content\":\"other chat\"},{\"role\":\"user\",\"content\":\"hi\"}]}"), serve: proxy.serve)
        XCTAssertTrue(other.head.hasPrefix("HTTP/1.1 200"), other.head)
        XCTAssertEqual(StubProtocol.requests.count, 1, "another conversation still asks ChatGPT")
    }

    func testUpstreamOverrideOnlyAcceptsLoopback() {
        XCTAssertEqual(ProxyServer.chatGPTBase(environment: [:]), ChatGPTAccount.resource)
        XCTAssertEqual(ProxyServer.chatGPTBase(environment: ["AGENT_HARNESS_CHATGPT_BASE": "http://127.0.0.1:8471/v1"]), "http://127.0.0.1:8471/v1")
        XCTAssertEqual(ProxyServer.chatGPTBase(environment: ["AGENT_HARNESS_CHATGPT_BASE": "https://evil.example/v1"]), ChatGPTAccount.resource)
        XCTAssertEqual(ProxyServer.chatGPTBase(environment: ["AGENT_HARNESS_CHATGPT_BASE": ""]), ChatGPTAccount.resource)
    }

    func testGiveUpsAreForgottenAfterTheWindow() {
        let giveUps = ChatGPTGiveUps()
        let now = Date()
        XCTAssertFalse(giveUps.justGaveUp("a", now: now))
        giveUps.record("a", now: now)
        XCTAssertTrue(giveUps.justGaveUp("a", now: now.addingTimeInterval(1)))
        XCTAssertFalse(giveUps.justGaveUp("a", now: now.addingTimeInterval(8)), "a person sending again isn't refused")
        XCTAssertFalse(giveUps.justGaveUp("b", now: now.addingTimeInterval(1)))
        XCTAssertFalse(giveUps.justGaveUp("a", now: now.addingTimeInterval(ChatGPTGiveUps.window)))
        giveUps.record("b", now: now.addingTimeInterval(ChatGPTGiveUps.window + 1))
        XCTAssertFalse(giveUps.justGaveUp("a", now: now.addingTimeInterval(ChatGPTGiveUps.window + 1)))
    }

    func testAnAnswerThatStopsMidStreamEndsWithAnErrorInsteadOfHanging() {
        ProxyServer.chatGPTFirstByteTimeout = 5
        ProxyServer.chatGPTIdleTimeout = 0.5
        var stream = Data()
        stream += ResponsesBridgeTests.event(["type": "response.output_text.delta", "item_id": "msg_1", "delta": "Half an answer"])
        let first = stream.count
        stream += ResponsesBridgeTests.event(["type": "response.completed", "response": ["id": "r", "status": "completed"]])
        StubProtocol.respond = { _ in (200, ["Content-Type": "text/event-stream"], stream) }
        StubProtocol.stallAfter = first
        let body = "{\"model\":\"gpt-6.1-sol\",\"stream\":true,\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}]}"
        let started = Date()
        let result = exchange("POST /llm/v1/chat/completions HTTP/1.1\r\nAuthorization: Bearer vm-placeholder\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: makeProxy().serve)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        XCTAssertTrue(result.body.contains("Half an answer"), result.body)
        XCTAssertTrue(result.body.contains("\"error\""), result.body)
        XCTAssertTrue(result.body.hasSuffix("data: [DONE]\n\n"))
        XCTAssertEqual(StubProtocol.requests.count, 1, "a half-sent answer isn't retried")
    }

    func testQuickCompletionStreamsTextAsItArrives() throws {
        var stream = Data()
        stream += ResponsesBridgeTests.event(["type": "response.output_text.delta", "item_id": "msg_1", "delta": "Anna asks "])
        stream += ResponsesBridgeTests.event(["type": "response.output_text.delta", "item_id": "msg_1", "delta": "about lunch."])
        stream += ResponsesBridgeTests.event(["type": "response.completed", "response": ["id": "r", "status": "completed", "usage": ["input_tokens": 10, "output_tokens": 5, "total_tokens": 15]]])
        StubProtocol.respond = { _ in (200, ["Content-Type": "text/event-stream"], stream) }
        var deltas: [String] = []
        let result = makeProxy().quickCompletion(system: "s", user: "u", maxTokens: 1500, timeout: 10, onDelta: { deltas.append($0) })
        XCTAssertEqual(try result.get(), "Anna asks about lunch.")
        XCTAssertEqual(deltas, ["Anna asks ", "about lunch."])
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: StubProtocol.bodies[0]) as? [String: Any])
        XCTAssertEqual(sent["stream"] as? Bool, true)
    }

    func testModelsAreListedInOpenAIShape() throws {
        StubProtocol.respond = { _ in (200, ["Content-Type": "application/json"], Data("{\"models\":[{\"slug\":\"gpt-6.1-sol\",\"visibility\":\"list\"}]}".utf8)) }
        let result = exchange("GET /llm/v1/models HTTP/1.1\r\n\r\n", serve: makeProxy().serve)
        XCTAssertTrue(result.head.hasPrefix("HTTP/1.1 200"))
        XCTAssertTrue(result.body.contains("\"id\":\"gpt-6.1-sol\""))
    }

    func testModelsAreAnsweredFromMemoryAfterTheFirstList() throws {
        StubProtocol.respond = { _ in (200, ["Content-Type": "application/json"], Data("{\"models\":[{\"slug\":\"gpt-6.1-sol\",\"visibility\":\"list\"}]}".utf8)) }
        let proxy = makeProxy()
        XCTAssertTrue(exchange("GET /llm/v1/models HTTP/1.1\r\n\r\n", serve: proxy.serve).body.contains("gpt-6.1-sol"))
        let again = exchange("GET /llm/v1/models HTTP/1.1\r\n\r\n", serve: proxy.serve)
        XCTAssertTrue(again.head.hasPrefix("HTTP/1.1 200"))
        XCTAssertTrue(again.body.contains("\"id\":\"gpt-6.1-sol\""))
        XCTAssertEqual(StubProtocol.requests.count, 1)
    }

    func testFailedModelListsAreNotKept() throws {
        StubProtocol.respond = { _ in (401, ["Content-Type": "application/json"], Data("{\"detail\":\"expired\"}".utf8)) }
        let proxy = makeProxy()
        XCTAssertTrue(exchange("GET /llm/v1/models HTTP/1.1\r\n\r\n", serve: proxy.serve).head.hasPrefix("HTTP/1.1 401"))
        StubProtocol.respond = { _ in (200, ["Content-Type": "application/json"], Data("{\"models\":[{\"slug\":\"gpt-6.1-sol\",\"visibility\":\"list\"}]}".utf8)) }
        XCTAssertTrue(exchange("GET /llm/v1/models HTTP/1.1\r\n\r\n", serve: proxy.serve).body.contains("gpt-6.1-sol"))
        XCTAssertEqual(StubProtocol.requests.count, 2)
    }

    func testStaleModelListIsServedAndRefreshed() {
        let list = ChatGPTModelList()
        let now = Date()
        list.store(Data("{\"models\":[{\"slug\":\"gpt-6.1-sol\",\"visibility\":\"list\"}]}".utf8), now: now)
        XCTAssertEqual(list.cached(now: now)?.stale, false)
        XCTAssertEqual(list.cached(now: now.addingTimeInterval(ChatGPTModelList.fresh + 1))?.stale, true)
        XCTAssertNil(list.cached(now: now.addingTimeInterval(ChatGPTModelList.usable + 1)))
        list.store(Data("{\"models\":[]}".utf8), now: now.addingTimeInterval(60))
        XCTAssertTrue(list.cached(now: now)?.body.count ?? 0 > 0)
        XCTAssertTrue(list.beginRefresh())
        XCTAssertFalse(list.beginRefresh())
        list.endRefresh()
        XCTAssertTrue(list.beginRefresh())
    }

    func testOtherEndpointsAndSignedOutAreRefusedLocally() {
        XCTAssertTrue(exchange("POST /llm/v1/embeddings HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}", serve: makeProxy().serve).head.hasPrefix("HTTP/1.1 403"))
        let body = "{\"model\":\"gpt-6.1-sol\",\"messages\":[]}"
        let signedOut = exchange("POST /llm/v1/chat/completions HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: makeProxy(signedIn: false).serve)
        XCTAssertTrue(signedOut.head.hasPrefix("HTTP/1.1 401"))
        XCTAssertTrue(signedOut.body.contains("/login chatgpt"))
        XCTAssertTrue(StubProtocol.requests.isEmpty)
    }

    func testEffortBecomesReasoning() throws {
        StubProtocol.respond = { _ in (200, [:], ResponsesBridgeTests.toolCallStream) }
        var config = HarnessConfig.default
        config.use(LLMProviders.provider(id: "chatgpt")!, model: "gpt-6.1-sol")
        try config.set("effort", "low")
        let proxy = ProxyServer(config: config, llmKey: "chatgpt", agentAPIKey: "agent-key-0123456789", journal: Journal(url: nil), usageURL: nil)
        proxy.chatGPT = makeProxy().chatGPT
        let body = "{\"model\":\"gpt-6.1-sol\",\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}]}"
        let result = exchange("POST /llm/v1/chat/completions HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: proxy.serve)
        XCTAssertTrue(result.head.hasPrefix("HTTP/1.1 200"))
        XCTAssertTrue(result.body.contains("\"chat.completion\""))
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: StubProtocol.bodies[0]) as? [String: Any])
        XCTAssertEqual((sent["reasoning"] as? [String: Any])?["effort"] as? String, "low")
    }

    func testUnsupportedEffortIsRaisedForThePlan() throws {
        let policy = LLMPolicy(defaultModel: "gpt-6.1-sol", allowedModels: ["gpt-6.1-sol"], maxTokens: 8000, provider: "chatgpt")
        for body in ["{\"model\":\"gpt-6.1-sol\",\"reasoning_effort\":\"none\",\"messages\":[]}", "{\"model\":\"gpt-6.1-sol\",\"reasoning\":{\"effort\":\"minimal\"},\"messages\":[]}"] {
            guard case let .forward(_, data, _) = policy.decide(path: "/llm/v1/chat/completions", method: "POST", body: Data(body.utf8)) else {
                return XCTFail("forwarded")
            }
            let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(sent["reasoning_effort"] as? String, "low", body)
            XCTAssertNil(sent["reasoning"], body)
        }
    }

    func testProviderIsAdvertisedAsSignIn() {
        let provider = LLMProviders.provider(id: "chatgpt")
        XCTAssertEqual(provider?.json["signIn"] as? Bool, true)
        XCTAssertEqual(provider?.pickModel(from: ["gpt-x", "gpt-6.1-sol"]), "gpt-6.1-sol")
        XCTAssertEqual(provider?.pickModel(from: ["new-model", "other"]), "new-model")
    }
}

struct TestRSAKey {
    let privateKey: SecKey
    let n: Data
    let e: Data
    let kid = UUID().uuidString

    init() throws {
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey([kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits as String: 2048] as CFDictionary, &error),
              let publicKey = SecKeyCopyPublicKey(key), let der = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else {
            throw HarnessFailure("no test key")
        }
        privateKey = key
        let integers = TestRSAKey.integers(Array(der))
        n = integers[0]
        e = integers[1]
    }

    static func integers(_ bytes: [UInt8]) -> [Data] {
        var index = 0
        func length() -> Int {
            let first = Int(bytes[index]); index += 1
            guard first & 0x80 != 0 else { return first }
            var value = 0
            for _ in 0..<(first & 0x7f) { value = value << 8 | Int(bytes[index]); index += 1 }
            return value
        }
        index += 1
        _ = length()
        var result: [Data] = []
        while index < bytes.count {
            index += 1
            let count = length()
            result.append(Data(bytes[index..<index + count]))
            index += count
        }
        return result
    }

    var jwks: Data {
        let jwk: [String: Any] = ["kty": "RSA", "alg": "RS256", "kid": kid, "n": ChatGPTAccount.base64URL(n), "e": ChatGPTAccount.base64URL(e)]
        return try! JSONSerialization.data(withJSONObject: ["keys": [jwk]])
    }

    func sign(_ claims: [String: Any], kid: String? = nil) -> String {
        let header = ChatGPTAccount.base64URL(try! JSONSerialization.data(withJSONObject: ["alg": "RS256", "typ": "JWT", "kid": kid ?? self.kid]))
        let payload = ChatGPTAccount.base64URL(try! JSONSerialization.data(withJSONObject: claims))
        let signature = SecKeyCreateSignature(privateKey, .rsaSignatureMessagePKCS1v15SHA256, Data((header + "." + payload).utf8) as CFData, nil)! as Data
        return header + "." + payload + "." + ChatGPTAccount.base64URL(signature)
    }
}

final class SkillNameRepairTests: XCTestCase {
    private func stream(_ name: String, _ pieces: [String], done: String) -> Data {
        var data = Data()
        data += ResponsesBridgeTests.event(["type": "response.created", "response": ["id": "resp_1"]])
        data += ResponsesBridgeTests.event(["type": "response.output_item.added", "item": ["type": "function_call", "id": "fc_1", "call_id": "call_1", "name": name]])
        for piece in pieces {
            data += ResponsesBridgeTests.event(["type": "response.function_call_arguments.delta", "item_id": "fc_1", "delta": piece])
        }
        data += ResponsesBridgeTests.event(["type": "response.output_item.done", "item": ["type": "function_call", "id": "fc_1", "call_id": "call_1", "name": name, "arguments": done]])
        data += ResponsesBridgeTests.event(["type": "response.completed", "response": ["usage": ["input_tokens": 1, "output_tokens": 1, "total_tokens": 2]]])
        return data
    }

    private func arguments(_ data: Data) -> String {
        let translator = ResponsesStreamTranslator(streaming: true, model: "m")
        translator.head(status: 200)
        let emissions = translator.feed(data) + translator.finish()
        let deltas = ResponsesBridgeTests.chunks(emissions).compactMap { (($0["choices"] as? [[String: Any]])?.first)?["delta"] as? [String: Any] }
        return deltas.compactMap { (($0["tool_calls"] as? [[String: Any]])?.first?["function"] as? [String: Any])?["arguments"] as? String }.joined()
    }

    func testGarbledSkillNamesAreCutToTheName() {
        let garbled = "{\"name\":\"missions少\"}"
        XCTAssertEqual(arguments(stream("skill_view", ["{\"name\":\"miss", "ions少\"}"], done: garbled)), "{\"name\":\"missions\"}")
        XCTAssertEqual(ResponsesStreamTranslator.repair(name: "skill_view", arguments: "{\"name\":\"telegram-chat-operations pragmatic?\"}"), "{\"name\":\"telegram-chat-operations\"}")
        XCTAssertEqual(ResponsesStreamTranslator.repair(name: "skill_view", arguments: "{\"name\":\"harness/missions\"}"), "{\"name\":\"harness/missions\"}")
        XCTAssertEqual(ResponsesStreamTranslator.repair(name: "skill_view", arguments: "{\"name\":\"少\"}"), "{\"name\":\"少\"}")
        XCTAssertEqual(ResponsesStreamTranslator.repair(name: "skill_view", arguments: "not json"), "not json")
        XCTAssertEqual(arguments(stream("read", ["{\"chat\":", "\"me 少\"}"], done: "{\"chat\":\"me 少\"}")), "{\"chat\":\"me 少\"}", "other tools stream untouched")
    }
}
