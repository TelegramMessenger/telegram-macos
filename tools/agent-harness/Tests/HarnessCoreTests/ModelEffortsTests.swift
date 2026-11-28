import XCTest
@testable import HarnessCore

final class ModelEffortsTests: XCTestCase {
    private func data(_ object: Any) -> Data {
        return try! JSONSerialization.data(withJSONObject: object)
    }

    private func forwarded(_ provider: String, _ request: [String: Any], effort: String, efforts: ModelEfforts?) -> [String: Any] {
        let policy = LLMPolicy(defaultModel: request["model"] as? String ?? "", allowedModels: [], maxTokens: 32000, effort: effort, provider: provider)
        guard case let .forward(_, body, _) = policy.decide(path: "/llm/v1/chat/completions", method: "POST", body: data(request), efforts: { _ in efforts }) else {
            XCTFail("not forwarded")
            return [:]
        }
        return (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
    }

    func testChatGPTModelsCarryTheirLevelsAndDefault() {
        let body = data(["models": [
            ["slug": "gpt-6.1-terra", "visibility": "list", "default_reasoning_level": "low", "supported_reasoning_levels": [
                ["effort": "low", "description": "Fast responses with lighter reasoning"],
                ["effort": "medium", "description": "Balances speed and reasoning depth for everyday tasks"],
                ["effort": "high", "description": "Greater reasoning depth for complex problems"],
                ["effort": "xhigh", "description": "Extra high reasoning depth for complex problems"],
                ["effort": "max", "description": "Maximum reasoning depth for the hardest problems"]
            ]],
            ["slug": "gpt-mini", "visibility": "list", "supported_reasoning_levels": []]
        ]])
        let parsed = ModelEffortCatalog.parse(provider: "chatgpt", body: body)
        let terra = parsed["gpt-6.1-terra"]
        XCTAssertEqual(terra?.ids, ["low", "medium", "high", "xhigh", "max"])
        XCTAssertEqual(terra?.defaultLevel, "low")
        XCTAssertEqual(terra?.levels[3].title, "Extra High")
        XCTAssertEqual(terra?.levels[0].detail, "Fast responses with lighter reasoning")
        XCTAssertEqual(terra?.source, "api")
        XCTAssertEqual(parsed["gpt-mini"]?.levels, [])
    }

    func testOpenRouterUsesTheReasoningObject() {
        let body = data(["data": [
            ["id": "anthropic/claude-sonnet-5.5", "supported_parameters": ["reasoning", "tools"], "reasoning": ["mandatory": true, "supported_efforts": ["max", "xhigh", "high", "medium", "low"], "default_effort": "high"]],
            ["id": "deepseek/deepseek-v4.1-flash", "supported_parameters": ["reasoning"], "reasoning": ["mandatory": false, "supported_efforts": ["max", "high", "low", "none"], "default_effort": "high"]],
            ["id": "mistralai/mistral-small", "supported_parameters": ["tools"]]
        ]])
        let parsed = ModelEffortCatalog.parse(provider: "openrouter", body: body)
        XCTAssertEqual(parsed["anthropic/claude-sonnet-5.5"]?.ids, ["low", "medium", "high", "xhigh", "max"])
        XCTAssertEqual(parsed["anthropic/claude-sonnet-5.5"]?.defaultLevel, "high")
        XCTAssertEqual(parsed["deepseek/deepseek-v4.1-flash"]?.ids, ["none", "low", "high", "max"])
        XCTAssertEqual(parsed["mistralai/mistral-small"]?.levels, [])
    }

    func testAnthropicUsesModelCapabilities() {
        func capabilities(_ efforts: [String], budget: Bool) -> [String: Any] {
            var effort: [String: Any] = ["supported": !efforts.isEmpty]
            for level in ["low", "medium", "high", "xhigh", "max"] {
                effort[level] = ["supported": efforts.contains(level)]
            }
            return ["effort": effort, "thinking": ["supported": true, "types": ["enabled": ["supported": budget], "adaptive": ["supported": !budget]]]]
        }
        let body = data(["data": [
            ["id": "claude-opus-5-5", "capabilities": capabilities(["low", "medium", "high", "xhigh", "max"], budget: false)],
            ["id": "claude-sonnet-4-6", "capabilities": capabilities(["low", "medium", "high", "max"], budget: true)],
            ["id": "claude-haiku-4-5", "capabilities": capabilities([], budget: true)]
        ]])
        let parsed = ModelEffortCatalog.parse(provider: "anthropic", body: body)
        XCTAssertEqual(parsed["claude-opus-5-5"]?.ids, ["low", "medium", "high", "xhigh", "max"])
        XCTAssertEqual(parsed["claude-opus-5-5"]?.defaultLevel, "medium")
        XCTAssertEqual(parsed["claude-opus-5-5"]?.thinkingBudget, false)
        XCTAssertEqual(parsed["claude-sonnet-4-6"]?.ids, ["low", "medium", "high", "max"])
        XCTAssertEqual(parsed["claude-sonnet-4-6"]?.defaultLevel, "high")
        XCTAssertEqual(parsed["claude-haiku-4-5"]?.ids, ["low", "medium", "high"])
        XCTAssertEqual(parsed["claude-haiku-4-5"]?.thinkingBudget, true)
    }

    func testTablesForProvidersWithoutLevelsInTheirModelList() {
        XCTAssertEqual(ModelEffortCatalog.table(provider: "anthropic", model: "claude-sonnet-5-5")?.ids, ["low", "medium", "high", "xhigh", "max"])
        XCTAssertEqual(ModelEffortCatalog.table(provider: "anthropic", model: "claude-sonnet-5-5")?.defaultLevel, "high")
        XCTAssertEqual(ModelEffortCatalog.table(provider: "openai", model: "o4-mini")?.ids, ["low", "medium", "high"])
        XCTAssertEqual(ModelEffortCatalog.table(provider: "openai", model: "gpt-5")?.ids, ["minimal", "low", "medium", "high"])
        XCTAssertEqual(ModelEffortCatalog.table(provider: "openai", model: "gpt-4o")?.levels, [])
        XCTAssertNil(ModelEffortCatalog.table(provider: "openai", model: "gpt-7"))
        XCTAssertEqual(ModelEffortCatalog.table(provider: "xai", model: "grok-3-mini")?.ids, ["low", "high"])
        XCTAssertEqual(ModelEffortCatalog.table(provider: "xai", model: "grok-4")?.levels, [])
        XCTAssertEqual(ModelEffortCatalog.table(provider: "lmstudio", model: "qwen3")?.levels, [])
    }

    func testResolveClampsToTheNearestSupportedLevel() {
        let levels = ModelEfforts(levels: ["low", "medium", "high"].map { ReasoningLevel(id: $0) }, defaultLevel: "medium", source: "api")
        XCTAssertEqual(ModelEffortCatalog.resolve("high", efforts: levels), "high")
        XCTAssertEqual(ModelEffortCatalog.resolve("max", efforts: levels), "high")
        XCTAssertEqual(ModelEffortCatalog.resolve("xhigh", efforts: levels), "high")
        XCTAssertEqual(ModelEffortCatalog.resolve("minimal", efforts: levels), "low")
        XCTAssertEqual(ModelEffortCatalog.resolve("", efforts: levels), "")
        XCTAssertEqual(ModelEffortCatalog.effective("", efforts: levels), "medium")
        XCTAssertEqual(ModelEffortCatalog.resolve("max", efforts: nil), "max")
        XCTAssertEqual(ModelEffortCatalog.resolve("high", efforts: .unsupported), "")
        let gaps = ModelEfforts(levels: ["low", "high"].map { ReasoningLevel(id: $0) }, defaultLevel: "low", source: "table")
        XCTAssertEqual(ModelEffortCatalog.resolve("medium", efforts: gaps), "low")
    }

    func testEffortIsSentInEachProvidersParameter() {
        let five = ModelEfforts(levels: ["low", "medium", "high", "xhigh", "max"].map { ReasoningLevel(id: $0) }, defaultLevel: "low", source: "api")
        let chatgpt = forwarded("chatgpt", ["model": "gpt-6.1-terra", "messages": []], effort: "xhigh", efforts: five)
        XCTAssertEqual(chatgpt["reasoning_effort"] as? String, "xhigh")
        let openrouter = forwarded("openrouter", ["model": "anthropic/claude-sonnet-5.5", "messages": []], effort: "max", efforts: five)
        XCTAssertEqual((openrouter["reasoning"] as? [String: Any])?["effort"] as? String, "max")
        XCTAssertNil(openrouter["reasoning_effort"])
        let claude = forwarded("anthropic", ["model": "claude-opus-5-5", "messages": []], effort: "xhigh", efforts: five)
        XCTAssertEqual((claude["output_config"] as? [String: Any])?["effort"] as? String, "xhigh")
        XCTAssertNil(claude["thinking"])
        let budget = ModelEfforts(levels: ["low", "medium", "high"].map { ReasoningLevel(id: $0) }, defaultLevel: "low", source: "api", thinkingBudget: true)
        let haiku = forwarded("anthropic", ["model": "claude-haiku-4-5", "messages": [], "temperature": 0.5], effort: "max", efforts: budget)
        XCTAssertEqual((haiku["thinking"] as? [String: Any])?["budget_tokens"] as? Int, 12000)
        XCTAssertNil(haiku["temperature"])
        let grok = forwarded("xai", ["model": "grok-4", "messages": [], "reasoning_effort": "high"], effort: "high", efforts: .unsupported)
        XCTAssertNil(grok["reasoning_effort"])
        let threeLevels = ModelEfforts(levels: ["low", "medium", "high"].map { ReasoningLevel(id: $0) }, defaultLevel: "medium", source: "table")
        let o4 = forwarded("openai", ["model": "o4-mini", "messages": []], effort: "max", efforts: threeLevels)
        XCTAssertEqual(o4["reasoning_effort"] as? String, "high")
    }

    func testDisabledReasoningIsRaisedOnlyWhenTheModelCantTurnItOff() {
        let five = ModelEfforts(levels: ["low", "medium", "high", "xhigh", "max"].map { ReasoningLevel(id: $0) }, defaultLevel: "low", source: "api")
        let raised = forwarded("chatgpt", ["model": "gpt-6.1-terra", "messages": [], "reasoning_effort": "none"], effort: "", efforts: five)
        XCTAssertEqual(raised["reasoning_effort"] as? String, "low")
        let withNone = ModelEfforts(levels: ["none", "low", "high", "max"].map { ReasoningLevel(id: $0) }, defaultLevel: "high", source: "api")
        let kept = forwarded("openrouter", ["model": "deepseek/deepseek-v4.1-flash", "messages": [], "reasoning": ["enabled": false]], effort: "", efforts: withNone)
        XCTAssertEqual((kept["reasoning"] as? [String: Any])?["enabled"] as? Bool, false)
        let unknown = forwarded("openrouter", ["model": "some/model", "messages": [], "reasoning": ["enabled": false]], effort: "", efforts: nil)
        XCTAssertEqual((unknown["reasoning"] as? [String: Any])?["effort"] as? String, "low")
    }

    func testStoreFallsBackToTheTableAndRefreshesListedProviders() {
        let store = ModelEffortStore()
        XCTAssertEqual(store.efforts(provider: "anthropic", model: "claude-sonnet-5-5")?.source, "table")
        let now = Date()
        XCTAssertTrue(store.needsFetch(provider: "chatgpt", model: "gpt-6.1-terra", now: now))
        XCTAssertFalse(store.needsFetch(provider: "lmstudio", model: "qwen3", now: now))
        store.store(["gpt-6.1-terra": ModelEfforts(levels: [ReasoningLevel(id: "low")], defaultLevel: "low", source: "api")], provider: "chatgpt", now: now)
        XCTAssertEqual(store.efforts(provider: "chatgpt", model: "gpt-6.1-terra")?.ids, ["low"])
        XCTAssertFalse(store.needsFetch(provider: "chatgpt", model: "gpt-6.1-terra", now: now.addingTimeInterval(60)))
        XCTAssertFalse(store.needsFetch(provider: "chatgpt", model: "gpt-unknown", now: now.addingTimeInterval(60)))
        XCTAssertTrue(store.needsFetch(provider: "chatgpt", model: "gpt-unknown", now: now.addingTimeInterval(ModelEffortStore.refreshInterval + 1)))
    }
}
