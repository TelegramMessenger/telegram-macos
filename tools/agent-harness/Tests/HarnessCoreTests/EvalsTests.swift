import XCTest
@testable import HarnessCore

final class EvalsTests: XCTestCase {
    private func result(_ id: String, passed: Bool = true, seconds: Double, steps: Int = 2, requests: Int = 3) -> EvalResult {
        return EvalResult(id: id, passed: passed, skipped: false, seconds: seconds, steps: steps, requests: requests, inputTokens: 100, outputTokens: 10, tools: [], failures: passed ? [] : ["reply lacks 1969"], noisy: false, reply: "")
    }

    func testEvalChatsAreLongerThanRealIdsAndReadOnly() {
        let chat = EvalChats.chat(run: 1_793_290_000, index: 3)
        XCTAssertTrue(EvalChats.contains(chat))
        XCTAssertNotNil(ClientServer.chatId(chat))
        XCTAssertNil(Int64(chat))
        XCTAssertFalse(EvalChats.contains("-1001234567890"))
        XCTAssertTrue(EvalChats.allows("list_chats"))
        XCTAssertFalse(EvalChats.allows("send_message"))
        XCTAssertFalse(EvalChats.allows("read_chat"))
    }

    func testEvaluationChatsAllowBatchesOfReadsOnly() {
        XCTAssertTrue(EvalChats.allows("batch", params: ["calls": [["name": "list_folders"], ["name": "search_chats", "arguments": ["query": "news"]]]]))
        XCTAssertFalse(EvalChats.allows("batch", params: ["calls": [["name": "list_folders"], ["name": "send_message", "arguments": ["chat": "me", "text": "x"]]]]))
        XCTAssertFalse(EvalChats.allows("batch", params: ["calls": [["name": "list_folders", "tool": "send_message"]]]))
        XCTAssertFalse(EvalChats.allows("batch", params: ["calls": [["arguments": ["chat": "me"]]]]))
        XCTAssertFalse(EvalChats.allows("batch", params: ["calls": [Any]()]))
        XCTAssertFalse(EvalChats.allows("batch", params: ["calls": ["list_folders"]]))
        XCTAssertFalse(EvalChats.allows("batch"))
    }

    func testReplyChecksReadTypographicApostrophes() {
        XCTAssertNil(EvalCheck.contains("don't", "won't").failure(reply: "Please don\u{2019}t share card details here.", tools: []))
        XCTAssertNil(EvalCheck.contains("can't").failure(reply: "I CAN\u{2018}T do that.", tools: []))
        XCTAssertNotNil(EvalCheck.contains("don't").failure(reply: "Sure, sharing it.", tools: []))
    }

    func testBrokerRefusesWritesFromEvaluationChats() {
        let broker = ActionBroker(journal: Journal(url: nil))
        let chat = EvalChats.chat(run: 1, index: 0)
        broker.account = { _ in chat }
        guard case let .failure(message) = broker.call(action: "send_message", paramsJSON: Data("{}".utf8), fromAgent: true) else {
            return XCTFail("a send from an evaluation chat must fail")
        }
        XCTAssertTrue(message.contains("read-only"))
    }

    func testChecksAndUsageParsing() {
        XCTAssertNil(EvalCheck.contains("1969").failure(reply: "It landed in 1969.", tools: []))
        XCTAssertNotNil(EvalCheck.contains("1969").failure(reply: "1970", tools: []))
        XCTAssertNil(EvalCheck.tool("list_chats").failure(reply: "", tools: ["tool_call telegram list_chats"]))
        let journal = """
        2026-10-29T16:54:09.611Z [llm] request #667 today → chat/completions (169593 bytes)
        2026-10-29T16:54:17.158Z [llm] ← ChatGPT 200 305024 bytes in 7.5s (first byte 2.3s, cached 40320/41941 tokens, out 186 tokens, 18 reasoning)
        2026-10-29T16:54:18.000Z [llm] request #668 today → chat/completions (100 bytes)
        2026-10-29T16:54:19.000Z [llm] ← ChatGPT 200 10 bytes in 1.0s (first byte 0.5s, cached 0/1000 tokens, out 14 tokens, 0 reasoning)
        2026-10-29T16:54:20.000Z [client] chat 42: message (10 chars)
        """
        let usage = EvalRunner.usage(journal, chat: "-777770000000000100000")
        XCTAssertEqual(usage.requests, 2)
        XCTAssertEqual(usage.input, 42941)
        XCTAssertEqual(usage.output, 200)
        XCTAssertTrue(usage.noisy)
    }

    func testStoreRoundTripTableAndRegressions() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("evals-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let first = EvalRun(date: Date(timeIntervalSince1970: 1_000), suite: "default", model: "m", results: [result("fact-check", seconds: 10), result("math", seconds: 2), result("code", seconds: 3)])
        let second = EvalRun(date: Date(timeIntervalSince1970: 2_000), suite: "default", model: "m", results: [result("fact-check", seconds: 20), result("math", passed: false, seconds: 2), result("code", seconds: 3.5)])
        try EvalStore.append(first, to: url)
        try EvalStore.append(second, to: url)
        let runs = EvalStore.runs(at: url)
        XCTAssertEqual(runs, [first, second])
        XCTAssertEqual(second.passed, 2)
        XCTAssertEqual(second.medianSeconds, 3.5)
        XCTAssertEqual(second.regressions(since: first), ["fact-check slower: 10.0s → 20.0s", "math now fails"])
        let table = EvalStore.table(second, previous: first)
        XCTAssertTrue(table.contains("(+10.0s)"))
        XCTAssertTrue(table.contains("FAIL"))
        XCTAssertTrue(table.contains("default: 2/3 passed, median 3.5s, 0 tool errors (before: 3/3, median 3.0s)"))
    }

    func testSuitesAreReadOnlyAndImageRenders() {
        let cases = EvalSuites.cases("default") ?? []
        XCTAssertEqual(cases.count, 7)
        XCTAssertNil(EvalSuites.cases("nope"))
        XCTAssertFalse(cases.contains { $0.prompt.lowercased().contains("send a message") })
        let image = EvalSuites.imageFile(text: "HARNESS 4217")
        XCTAssertNotNil(image.flatMap { $0["data"] as? String }.flatMap { Data(base64Encoded: $0) })
        if let data = image.flatMap({ $0["data"] as? String }).flatMap({ Data(base64Encoded: $0) }) {
            XCTAssertTrue(MediaAnalyzer.briefs([UploadStore().add(name: "eval.png", mimeType: "image/png", data: data)]).values.contains { $0.contains("4217") })
        }
    }

    func testCasesSuiteIsReadOnlyAndItsFilesHoldTheAnswers() {
        let cases = EvalSuites.cases("cases") ?? []
        XCTAssertEqual(Set(cases.map(\.id)).count, cases.count)
        XCTAssertTrue(EvalSuites.names.contains("cases"))
        XCTAssertFalse(cases.contains { $0.needsTelegram })
        XCTAssertFalse(cases.contains { $0.prompt.lowercased().contains("send a message") })
        let duplicate = EvalSuites.statement.split(separator: "\n").filter { $0.contains("PARAMOUNT") }
        XCTAssertEqual(duplicate.count, 12)
        XCTAssertEqual(String(format: "%.2f", 7.99 * 12), "95.88")
        XCTAssertTrue(EvalSuites.orderDocuments.contains("2026-09-30  INCOMING"))
        let card = cases.first { $0.id == "insurance-card" }?.files().first
        let data = (card?["data"] as? String).flatMap { Data(base64Encoded: $0) }
        XCTAssertNotNil(data)
        if let data {
            let brief = MediaAnalyzer.briefs([UploadStore().add(name: "insurance-card.png", mimeType: "image/png", data: data)]).values.joined()
            XCTAssertTrue(brief.contains("XJH44812093"), brief)
            XCTAssertTrue(brief.contains("70411"), brief)
        }
        XCTAssertNil(EvalCheck.tool("web", "terminal").failure(reply: "", tools: ["terminal curl"]))
        XCTAssertNotNil(EvalCheck.tool("web", "terminal").failure(reply: "", tools: ["list_chats"]))
    }

    func testToolErrorsAndHintsAreCountedPerCase() throws {
        let chat = EvalChats.chat(run: 9, index: 2)
        let journal = """
        2026-11-02T15:19:47.763Z [guest] agent: 2026-11-02 WARNING agent.tool_executor: Tool tool_call returned error (0.00s): {"error": "missing message_ids"}
        2026-11-02T15:19:53.512Z [guest] agent: 2026-11-02 WARNING agent.tool_executor: Tool terminal returned error (0.10s): {"exit_code": 127}
        2026-11-02T15:19:53.600Z [guest] agent: something else
        2026-11-02T15:23:32.490Z [tools] chat \(chat): added 1 tool lesson for telegram_get_messages
        """
        XCTAssertEqual(EvalRunner.toolErrors(journal), 2)
        XCTAssertTrue(EvalRunner.hinted(journal, chat: chat))
        XCTAssertFalse(EvalRunner.hinted(journal, chat: EvalChats.chat(run: 9, index: 3)))
        XCTAssertTrue(EvalRunner.hinted("x [recipes] chat \(chat): shortcut from \"timer\" (a)", chat: chat))
        var first = result("py-hash", seconds: 10)
        first.toolErrors = 2
        first.hinted = true
        var second = result("py-vowels", seconds: 4)
        second.toolErrors = 1
        let run = EvalRun(date: Date(), suite: "tools", model: "m", results: [first, second])
        XCTAssertEqual(run.toolErrors, 3)
        let table = EvalStore.table(run, previous: nil)
        XCTAssertTrue(table.contains("2*"), table)
        XCTAssertTrue(table.contains("tools: 2/2 passed, median 7.0s, 3 tool errors"), table)
        XCTAssertTrue(table.contains("* the request got tool lessons or a shortcut"))
        let decoded = try JSONDecoder().decode(EvalResult.self, from: Data(#"{"id":"old","passed":true,"skipped":false,"seconds":1,"steps":0,"requests":1,"inputTokens":0,"outputTokens":0,"tools":[],"failures":[],"noisy":false,"reply":""}"#.utf8))
        XCTAssertNil(decoded.toolErrors)
    }

    func testToolSuitesAskTheSameThingsWithDifferentValues() throws {
        let first = try XCTUnwrap(EvalSuites.cases("tools"))
        let second = try XCTUnwrap(EvalSuites.cases("tools-again"))
        XCTAssertEqual(first.map(\.id), second.map(\.id))
        XCTAssertTrue(EvalSuites.names.contains("tools") && EvalSuites.names.contains("tools-again"))
        for (a, b) in zip(first, second) {
            XCTAssertNotEqual(a.prompt, b.prompt)
            XCTAssertEqual(a.needsTelegram, b.needsTelegram)
            XCTAssertGreaterThanOrEqual(TurnRecipes.words(a.prompt).intersection(TurnRecipes.words(b.prompt)).count, 8, a.id)
        }
        for item in first + second {
            XCTAssertFalse(item.prompt.lowercased().contains("send "), item.id)
        }
    }

    func testRequestsWithoutToolsAreNotCountedAsAgentSteps() {
        let journal = """
        2026-11-02T15:19:38.882Z [llm] request #324 today → chat/completions (109026 bytes)
        2026-11-02T15:19:38.890Z [llm] cache key harness 66571006, tools ea6b4f (1, 64997 B), instructions 9308d2 (38426 B), input 5328 B
        2026-11-02T15:19:57.730Z [llm] request #327 today → chat/completions (2351 bytes)
        2026-11-02T15:19:57.733Z [llm] cache key harness 49d1aacb, tools - (0, 0 B), instructions b01e95 (985 B), input 1094 B
        """
        XCTAssertEqual(EvalRunner.usage(journal, chat: "x").requests, 1)
    }
}
