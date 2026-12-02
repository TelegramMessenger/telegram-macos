import AppKit
import XCTest
import TGUIKit
@testable import ChatUI

final class ChatInputPanelProvidersTests: XCTestCase {
    func testSelectionFramesMatchTheLegacyPanelLayout() {
        let frames = ChatInputSelectionLayoutCache.frames(size: NSMakeSize(600, 52))
        XCTAssertEqual(frames.delete, NSMakeRect(12, 0, 40, 40))
        XCTAssertEqual(frames.forward, NSMakeRect(548, 0, 40, 40))
        XCTAssertEqual(frames.maxTextWidth, 548 - 10 - 52 - 10 - 20)
        XCTAssertEqual(frames.contentHeight, 52 - ChatInputView.inputBottomInset)
    }

    func testNewsContainerUsesTheLegacyPaddingAndEdge() {
        let add = ChatInputNewsChannelActions.containerFrame(size: NSMakeSize(600, 52), contentWidth: 100, mode: .add, scale: 2)
        XCTAssertEqual(add, NSMakeRect(202, 0, 196, 40))
        let added = ChatInputNewsChannelActions.containerFrame(size: NSMakeSize(600, 52), contentWidth: 100, mode: .addedToNews, scale: 2)
        XCTAssertEqual(added, NSMakeRect(218, 0, 164, 40))
        let narrow = ChatInputNewsChannelActions.containerFrame(size: NSMakeSize(200, 52), contentWidth: 400, mode: .add, scale: 2)
        XCTAssertEqual(narrow, NSMakeRect(10, 0, 180, 40))
    }

    func testStateContentMapsEveryPanelState() {
        XCTAssertNil(ChatInputStateProvider.Content.make(.normal))
        XCTAssertNil(ChatInputStateProvider.Content.make(.editing))
        XCTAssertNil(ChatInputStateProvider.Content.make(.selecting))
        XCTAssertNil(ChatInputStateProvider.Content.make(.block("")))
        XCTAssertEqual(ChatInputStateProvider.Content.make(.block("Muted"))?.kind, "block")
        XCTAssertEqual(ChatInputStateProvider.Content.make(.restricted("No"))?.kind, "restricted")
        XCTAssertEqual(ChatInputStateProvider.Content.make(.frozen({ _ in }))?.kind, "frozen")
        XCTAssertEqual(ChatInputStateProvider.Content.make(.action("Join", { _ in }, right: nil, left: nil))?.kind, "action")
        guard case let .action(_, _, isBot, _, _, _)? = ChatInputStateProvider.Content.make(.botStart("Start", { _ in })) else {
            return XCTFail("bot start is an action")
        }
        XCTAssertTrue(isBot)
    }
}
