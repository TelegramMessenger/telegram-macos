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
        "ai.agent.profile",
        "ai.routine",
        "ai.chat.profile",
        "ai.group.profile",
        "ai.settings",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        super.tearDown()
    }

    func testFloatingBubbleClipsTheHostedAvatarToACircle() throws {
        AIAssistantLoomScreens.register()
        let entry = try XCTUnwrap(LoomScreenRegistry.entry("ai.floating.bubble"))
        let document = try entry.source.document()
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: [:]), initialState: [:], trust: .app)
        _ = runtime.flush()
        var avatar: Element?
        runtime.root.forEachDescendant {
            if $0.kind == .media && $0.style.image == "bubble.avatar" { avatar = $0 }
        }
        let media = try XCTUnwrap(avatar)
        XCTAssertEqual(media.style.width, AIFloatingBubbleView.avatarSize)
        XCTAssertEqual(media.style.height, AIFloatingBubbleView.avatarSize)
        let surface = try XCTUnwrap(media.parent).style
        XCTAssertTrue(surface.clip)
        XCTAssertGreaterThanOrEqual(surface.cornerRadius, AIFloatingBubbleView.avatarSize / 2)
    }

    func testMainChatHeaderKeepsTheStoredNameWhenTheCatalogAndChatTitleChange() throws {
        AIAssistantLoomScreens.register()
        let entry = try XCTUnwrap(LoomScreenRegistry.entry("ai.chat.profile"))
        let document = try entry.source.bundledDocument()
        let chat = AIAssistantConversation(id: AIAssistantConversation.mainId, title: "Renamed chat", created: 1, updated: 1)
        let record: Value = .record(["ready": .bool(true), "title": .string(chat.title), "mainTitle": .string(AIAssistantConversations.mainTitle), "main": .bool(chat.isMain), "project": .string(""), "projects": .list([]), "pinned": .bool(false), "chatList": .bool(false), "peer": .bool(false), "agents": .list([]), "custom": .list([])])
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
        let configuredScreens: Set<String> = [
            "ai.shortcut.library", "ai.shortcut.edit",
            "ai.agent.basic", "ai.agent.new", "ai.agent.edit", "ai.agent.profile", "ai.routine",
            "ai.chat.profile", "ai.group.profile", "ai.settings",
        ]
        let nativeLibraryScreens: Set<String> = []
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            XCTAssertEqual(entry.requiresAccount, configuredScreens.union(nativeLibraryScreens).contains(id), id)
            XCTAssertEqual(entry.makeConfiguration != nil, configuredScreens.contains(id), id)
            XCTAssertEqual(entry.makeLibraries != nil, nativeLibraryScreens.contains(id), id)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }
}
