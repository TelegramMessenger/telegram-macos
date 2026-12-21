import XCTest
import TelegramCore
@testable import ChatListUI

final class ChatListEntryEqualityTests: XCTestCase {
    private struct Action: UIChatListTextAction {
        let text = "Title"
        let info = "Info"
        let canDismiss = true
        let compare: (any UIChatListTextAction) -> Bool

        func action() { XCTFail("Equality ran the action") }
        func dismiss() { XCTFail("Equality dismissed the card") }
        func isEqual(_ rhs: any UIChatListTextAction) -> Bool { compare(rhs) }
    }

    func testChatListStructuralRowsCompareTheirPayloadsAndCases() {
        XCTAssertEqual(UIChatListEntry.htmlDemo(2, "demo"), .htmlDemo(2, "demo"))
        XCTAssertNotEqual(UIChatListEntry.htmlDemo(2, "demo"), .htmlDemo(3, "demo"))
        XCTAssertNotEqual(UIChatListEntry.htmlDemo(2, "demo"), .htmlDemo(2, "other"))
        XCTAssertNotEqual(UIChatListEntry.grace(true), .grace(false))
        XCTAssertNotEqual(UIChatListEntry.loading(.allChats), .systemDeprecated(.allChats))
        XCTAssertEqual(UIChatListEntry.space, .space)
    }

    func testCustomRowDelegatesEqualityToTheLeftAction() {
        let left = UIChatListEntry.custom(Action { $0 is Action })
        let right = UIChatListEntry.custom(Action { _ in false })
        XCTAssertEqual(left, right)
        XCTAssertNotEqual(right, left)
        XCTAssertNotEqual(left, .space)
    }

    func testAdditionalItemsComparePromotionAndPosition() throws {
        let chat = try XCTUnwrap(ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(1), base: 100).first)
        let proxy = EngineChatList.AdditionalItem(item: chat, promoInfo: .init(content: .proxy))
        let psa = EngineChatList.AdditionalItem(item: chat, promoInfo: .init(content: .psa(type: "info", message: nil)))
        let row = UIChatAdditionalItem(item: proxy, index: 0)
        XCTAssertEqual(row, UIChatAdditionalItem(item: proxy, index: 0))
        XCTAssertNotEqual(row, UIChatAdditionalItem(item: proxy, index: 1))
        XCTAssertNotEqual(row, UIChatAdditionalItem(item: psa, index: 0))
    }
}
