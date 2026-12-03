import XCTest
@testable import LocalAgent

final class LocalAgentModelInfoTests: LocalAgentTestCase {
    func testDisplayNames() {
        XCTAssertEqual(LocalAgentModelInfo.displayName("anthropic/claude-sonnet-5.5"), "Sonnet 5.5")
        XCTAssertEqual(LocalAgentModelInfo.displayName("claude-opus-5-5"), "Opus 5.5")
        XCTAssertEqual(LocalAgentModelInfo.displayName("claude-3-5-haiku-20241022"), "3.5 Haiku")
        XCTAssertEqual(LocalAgentModelInfo.displayName("openai/gpt-5"), "GPT 5")
        XCTAssertEqual(LocalAgentModelInfo.displayName("google/gemini-2.5-pro:free"), "Gemini 2.5 Pro")
        XCTAssertEqual(LocalAgentModelInfo.displayName("llama3.2"), "Llama3.2")
    }

    func testParsesInfo() {
        let info = LocalAgentModelInfo(["provider": "openrouter", "providerTitle": "OpenRouter", "model": "anthropic/claude-sonnet-5.5", "effort": "low", "preferred": ["a"], "providers": [["id": "openai", "title": "ChatGPT"]]])
        XCTAssertEqual(info?.effort, "low")
        XCTAssertEqual(info?.providers.first?.id, "openai")
        XCTAssertEqual(info?.providers.first?.isConnected, false)
        let connected = LocalAgentModelInfo(["provider": "openrouter", "model": "a", "providers": [["id": "openrouter", "title": "OpenRouter", "connected": true]]])
        XCTAssertEqual(connected?.providers.first?.isConnected, true)
        XCTAssertNil(LocalAgentModelInfo(["model": ""]))
        XCTAssertEqual(LocalAgentModelInfo.effortTitle("low"), "Low")
        XCTAssertEqual(LocalAgentModelInfo.effortTitle("xhigh"), "Extra High")
        XCTAssertEqual(LocalAgentModelInfo.effortTitle(""), "Default")
        XCTAssertNil(info?.levels)
        XCTAssertEqual(info?.effortLevels.map(\.id), ["low", "medium", "high"])
        XCTAssertEqual(info?.hasEffortControl, true)
    }

    func testParsesModelLevels() {
        let info = LocalAgentModelInfo(["provider": "chatgpt", "model": "gpt-6.1-terra", "effort": "", "levelsKnown": true, "levels": [["id": "low", "title": "Low", "description": "Fast responses with lighter reasoning"], ["id": "xhigh", "title": "Extra High", "description": "Extra high reasoning depth"]], "defaultEffort": "low", "effectiveEffort": "low"])
        XCTAssertEqual(info?.effortLevels.map(\.id), ["low", "xhigh"])
        XCTAssertEqual(info?.effortLevels.first?.detail, "Fast responses with lighter reasoning")
        XCTAssertEqual(info?.shownEffort, "low")
        XCTAssertEqual(info?.defaultEffort, "low")
        let local = LocalAgentModelInfo(["provider": "lmstudio", "model": "qwen3", "levelsKnown": true, "levels": [], "effectiveEffort": ""])
        XCTAssertEqual(local?.hasEffortControl, false)
    }
}

final class LocalAgentLanguagesTests: LocalAgentTestCase {
    func testCandidatesCombineUIAndKeyboardLanguages() {
        XCTAssertEqual(LocalAgentLanguages.candidates(preferred: ["en-US", "en-GB"], keyboards: ["en", "ru", "zh-Hans", "nb"]), ["en", "ru", "zh", "no"])
        XCTAssertNil(LocalAgentLanguages.whisperCode("x"))
        XCTAssertEqual(LocalAgentLanguages.whisperCode("pt_BR"), "pt")
    }
}
