import AppKit
import XCTest
@testable import ChatUI

final class ChatInputActionsLoomTests: XCTestCase {
    func testFieldButtonsLayoutMatchesTheLegacyActionsView() {
        let size = NSMakeSize(300, 52)
        let result = ChatInputActionsShared.layout(size: size, entertainmentWidth: 40, extras: [(40, true), (24, false), (22, false), (20, true)])
        XCTAssertEqual(result.entertainment, NSMakeRect(260, 12, 40, 40))
        XCTAssertEqual(result.extras[0], NSMakeRect(220, 12, 40, 40))
        XCTAssertEqual(result.extras[1], NSMakeRect(220, 20, 40, 24))
        XCTAssertEqual(result.extras[2], NSMakeRect(180, 21, 40, 22))
        XCTAssertEqual(result.extras[3], NSMakeRect(140, 22, 40, 20))
    }

    func testAssistantTighteningPullsTheExtrasIntoTheEntertainmentSlot() {
        let result = ChatInputActionsShared.layout(size: NSMakeSize(200, 40), entertainmentWidth: -ChatInputActionsShared.assistantTightening, extras: [(40, false)])
        XCTAssertEqual(result.extras[0], NSMakeRect(168, 0, 40, 40))
        XCTAssertEqual(ChatInputActionsShared.visibleWidth(entertainmentWidth: -8, shown: 1), 32)
        XCTAssertEqual(ChatInputActionsShared.visibleWidth(entertainmentWidth: -8, shown: 0), 0)
        XCTAssertEqual(ChatInputActionsShared.visibleWidth(entertainmentWidth: 40, shown: 2), 120)
    }

    func testBotMenuPillAndContentMatchTheLegacyMenuView() {
        XCTAssertEqual(ChatInputBotMenuShared.desiredWidth(compact: false, title: nil), 60)
        XCTAssertEqual(ChatInputBotMenuShared.desiredWidth(compact: true, title: 70), 40)
        XCTAssertEqual(ChatInputBotMenuShared.desiredWidth(compact: false, title: 70), 137)

        XCTAssertEqual(ChatInputBotMenuShared.pill(size: NSMakeSize(60, 40), compact: false, title: nil), NSMakeRect(20, 0, 40, 40))
        XCTAssertEqual(ChatInputBotMenuShared.pill(size: NSMakeSize(137, 40), compact: false, title: 70), NSMakeRect(17, 0, 120, 40))
        XCTAssertEqual(ChatInputBotMenuShared.pill(size: NSMakeSize(137, 40), compact: true, title: nil), NSMakeRect(97, 0, 40, 40))

        let commands = ChatInputBotMenuShared.content(pill: NSMakeSize(40, 40), title: nil)
        XCTAssertEqual(commands.fill, NSMakeRect(3, 3, 34, 34))
        XCTAssertEqual(commands.lottie, NSMakeRect(5, 5, 30, 30))

        let web = ChatInputBotMenuShared.content(pill: NSMakeSize(120, 40), title: NSMakeSize(70, 17))
        XCTAssertEqual(web.fill, NSMakeRect(3, 3, 114, 34))
        XCTAssertEqual(web.lottie, NSMakeRect(5, 5, 30, 30))
        XCTAssertEqual(web.title, NSMakePoint(38, 11))
    }
}
