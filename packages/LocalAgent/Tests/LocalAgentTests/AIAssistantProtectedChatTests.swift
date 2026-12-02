import XCTest
@testable import LocalAgent

final class AIAssistantProtectedChatTests: LocalAgentTestCase {
    private let telegram = AIAssistantProtectedChat(title: "Telegram")

    private func starterStore() -> AIShortcutStore {
        let store = AIShortcutStore(file: nil)
        for id in AIShortcutStore.defaultStarters {
            let template = AIShortcutSuggester.template(id)!
            store.pin(store.save(template.shortcut).id)
        }
        store.pin(store.save(AIShortcut(title: "Weather", script: "ask: What's the weather in Dubai today?")).id)
        return store
    }

    func testProtectedChatHidesChipsThatReadTheChat() {
        let store = starterStore()
        let normal = store.chips(in: "peer:1", hasChat: AIAssistantProtectedChat.chipsHaveChat(true, protected: nil)).map(\.shortcut.title)
        XCTAssertEqual(normal.count, 5)
        for id in ["factcheck", "summary", "missed"] {
            XCTAssertTrue(normal.contains(AIShortcutSuggester.template(id)!.title), id)
        }
        let protected = store.chips(in: "peer:777000", hasChat: AIAssistantProtectedChat.chipsHaveChat(true, protected: telegram)).map(\.shortcut.title)
        XCTAssertEqual(protected, ["Weather"])
        XCTAssertFalse(AIAssistantProtectedChat.chipsHaveChat(false, protected: nil))
    }

    func testChatShortcutsAreBlockedUnlessAMessageWasPicked() {
        for id in AIShortcutStore.defaultStarters {
            let shortcut = AIShortcutSuggester.template(id)!.shortcut
            XCTAssertTrue(telegram.blocks(shortcut, focused: false), id)
            XCTAssertFalse(telegram.blocks(shortcut, focused: true), id)
        }
        XCTAssertFalse(telegram.blocks(AIShortcut(title: "Unread", script: "run: unread_count\nsay: {{result}}"), focused: false))
        XCTAssertFalse(telegram.blocks(AIShortcut(title: "Weather", script: "ask: What's the weather in Dubai today?"), focused: false))
        XCTAssertTrue(telegram.blocks(AIShortcut(title: "Hi", script: "send: Hello"), focused: false))
    }

    func testNoticeIsTheAgentsOwnExplanationShownOnce() {
        XCTAssertEqual(telegram.notice, LocalAgentActionError.neverAvailable("Telegram").text)
        XCTAssertTrue(telegram.notice.contains("Telegram"))
        XCTAssertTrue(telegram.needsNotice(shown: []))
        XCTAssertTrue(telegram.needsNotice(shown: ["Hi! I'm your AI assistant.", "Done."]))
        XCTAssertFalse(telegram.needsNotice(shown: ["Hi!", telegram.notice]))
        XCTAssertTrue(AIAssistantProtectedChat(title: "Anna").needsNotice(shown: [telegram.notice]))
    }

    func testPlaceholderAndAgentScopeExplainTheRestriction() {
        XCTAssertFalse(telegram.placeholder.isEmpty)
        XCTAssertEqual(telegram.placeholder, AIAssistantProtectedChat(title: "Anna").placeholder)
        XCTAssertTrue(telegram.agentScope.contains("\"Telegram\""))
        XCTAssertTrue(telegram.agentScope.contains("never available"))
        XCTAssertFalse(telegram.agentScope.contains("chat id"))
    }
}
