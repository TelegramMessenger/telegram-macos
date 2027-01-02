import XCTest
import InputDataUI
import LocalAgent
import LoomCore
import LoomUI
@testable import AIAssistantUI

final class AIAssistantLoomScreensTests: XCTestCase {
    func testShortcutAnchorTracksRowBoundsAndKeepsTheChipRect() throws {
        let document = try LoomScreenSource.bundled(id: "ai.shortcut.library", bundle: .module).bundledDocument()
        let library: Value = .record(["saved": .list([]), "starters": .list([])])
        let view = LoomPlatformView.openPage(document: document, initialState: ["library": library], frame: CGRect(x: 0, y: 0, width: 380, height: 500), trust: .app, startsSources: false)
        view.updateNow()
        let row = try XCTUnwrap(view.interactionView(id: "new"))
        let chip = CGRect(x: 3, y: 4, width: 21, height: 16)
        guard case let .region(resolveRow) = LoomModalSource.shortcutAnchor(row),
              case let .region(resolveChip) = LoomModalSource.shortcutAnchor(row, rect: chip) else { return XCTFail() }
        row.frame.size.width += 12
        let region = try XCTUnwrap(resolveRow())
        XCTAssertTrue(region.view === row)
        XCTAssertEqual(region.rect, row.bounds)
        XCTAssertEqual(resolveChip()?.rect, chip)
        guard case .automatic = LoomModalSource.shortcutAnchor(view.interactionView(id: "missing")) else { return XCTFail() }
    }

    func testFloatingBubbleClipsTheHostedAvatarToACircle() throws {
        let entry = try XCTUnwrap(LoomScreenRegistry.entry("ai.floating.bubble"))
        let document = try entry.source.document()
        let runtime = LoomRustSession(document: document, environment: DefaultEnvironment(strings: [:]), initialState: [:], trust: .app)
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
        let entry = try XCTUnwrap(LoomScreenRegistry.entry("ai.chat.profile"))
        let document = try entry.source.bundledDocument()
        let chat = AIAssistantConversation(id: AIAssistantConversation.mainId, title: "Renamed chat", created: 1, updated: 1)
        let record: Value = .record(["ready": .bool(true), "title": .string(chat.title), "mainTitle": .string(AIAssistantConversations.mainTitle), "main": .bool(chat.isMain), "project": .string(""), "projects": .list([]), "pinned": .bool(false), "chatList": .bool(false), "peer": .bool(false), "agents": .list([]), "custom": .list([])])
        let environment = DefaultEnvironment(strings: [
            "AIAssistant.Conversations.General": "Current catalog title",
            "AIConversation.ProfileController.AIChat": "AI chat",
        ])
        let runtime = LoomRustSession(document: document, environment: environment, initialState: ["chat": record], trust: .app)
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
}
