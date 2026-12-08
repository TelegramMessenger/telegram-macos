import XCTest
import InputDataUI
import LocalAgent
import LoomCore
@testable import AIAssistantUI

final class AIAssistantLoomScreensTests: XCTestCase {
    private let screenIds = [
        "ai.connect",
        "ai.shortcut.library",
        "ai.floating.bubble",
        "ai.floating.panel",
        "ai.agent.basic",
        "ai.agent.new",
        "ai.group.create",
        "ai.task",
        "ai.agent.instructions",
        "ai.access",
        "ai.name",
        "ai.automation",
        "ai.access.agent",
        "ai.shortcut.edit",
        "ai.shortcut.input",
        "ai.agent.edit",
        "ai.chat.profile",
        "ai.group.profile",
        "ai.settings",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        super.tearDown()
    }

    func testMainChatHeaderKeepsTheStoredNameWhenTheCatalogAndChatTitleChange() throws {
        AIAssistantLoomScreens.register()
        let id = "ai.chat.profile"
        let entry = try XCTUnwrap(LoomScreenRegistry.entry(id))
        guard case let .bundled(_, bundle) = entry.source else {
            return XCTFail("Expected the bundled chat profile")
        }
        let url = try XCTUnwrap(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"))
        let document = try Document(data: Data(contentsOf: url), limits: .bundled)
        let chat = AIAssistantConversation(id: AIAssistantConversation.mainId, title: "Renamed chat", created: 1, updated: 1)
        let record = aiChatProfileRecord(chat, projects: [], chatAgents: [], hookTitles: [:], agents: [], agentName: { _ in nil })
        let environment = DefaultEnvironment(strings: [
            "AIAssistant.Conversations.General": "Current catalog title",
            "AIConversation.ProfileController.AIChat": "AI chat",
        ])
        let runtime = LoomRuntime(document: document, environment: environment, initialState: ["chat": record], trust: .app)
        _ = runtime.flush()
        var texts: [String] = []
        var labels: [String] = []
        runtime.root.forEachDescendant { element in
            if element.kind == .text { texts.append(element.style.text) }
            if !element.style.accessibilityLabel.isEmpty { labels.append(element.style.accessibilityLabel) }
        }
        XCTAssertTrue(labels.contains(AIAssistantConversations.mainTitle + ", AI chat"))
        XCTAssertTrue(texts.contains(AIAssistantConversations.mainTitle))
        XCTAssertTrue(texts.contains("Renamed chat"))
        XCTAssertFalse(texts.contains("Current catalog title"))
    }

    func testRegisterPopulatesAIAssistantScreensWithBundledDocuments() throws {
        AIAssistantLoomScreens.register()
        let accountRequired: Set<String> = [
            "ai.agent.edit",
            "ai.chat.profile",
            "ai.group.profile",
            "ai.settings",
        ]
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            if accountRequired.contains(id) {
                XCTAssertTrue(entry.requiresAccount, id)
                XCTAssertNotNil(entry.makeConfiguration, id)
            }
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }
}
