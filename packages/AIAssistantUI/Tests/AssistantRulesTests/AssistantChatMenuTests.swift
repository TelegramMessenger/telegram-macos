import XCTest
@testable import AssistantRules

final class AssistantChatMenuTests: XCTestCase {
    private var menu = AssistantChatMenu(isEmbedded: false, hasNewChatButton: true, hasRecoverableRequest: false, hasSomethingToClear: false)

    private func entries(_ kind: ShelfChat.Kind?) -> [AssistantMenuEntry] {
        menu.entries(for: kind.map { ShelfChat(id: 1, kind: $0, created: 1, updated: 1) })
    }

    func testAnOrdinaryChatOffersATemporaryOne() {
        for kind in [.general, .ordinary, nil] as [ShelfChat.Kind?] {
            XCTAssertEqual(entries(kind), [.newTemporaryChat, .separator, .shortcuts])
        }
        for kind in [.agent, .group(3), .temporary] as [ShelfChat.Kind] {
            XCTAssertEqual(entries(kind), [.shortcuts])
        }
    }

    func testNewChatIsInTheMenuWhenTheHeaderHasNoButton() {
        menu.hasNewChatButton = false
        XCTAssertEqual(entries(.ordinary), [.newChat, .newTemporaryChat, .separator, .shortcuts])
        XCTAssertEqual(entries(.temporary), [.newChat, .separator, .shortcuts])
        XCTAssertEqual(entries(.agent), [.shortcuts])
    }

    func testARequestThatCanBeRecoveredAndAChatThatCanBeCleared() {
        menu.hasRecoverableRequest = true
        XCTAssertEqual(entries(.agent), [.shortcuts, .recoverRequest])
        menu.hasSomethingToClear = true
        XCTAssertEqual(entries(.agent), [.shortcuts, .recoverRequest, .separator, .clearChat])
    }

    func testTheChatOfAnEditorOffersOnlyANewOne() {
        menu.isEmbedded = true
        menu.hasRecoverableRequest = true
        XCTAssertEqual(entries(.ordinary), [.newChat])
        menu.hasSomethingToClear = true
        XCTAssertEqual(entries(.ordinary), [.newChat, .separator, .clearChat])
    }
}
