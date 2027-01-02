import InputDataUI
import InputView
import LoomNavigation
import LoomUI
import TelegramContext
import TelegramCore
import XCTest
@testable import ChatInputPanel
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testRightToLeftKeepsTheMessageFieldBetweenItsButtons() throws {
        let initial = LoomNavigationStage.rightToLeft
        defer { LoomNavigationStage.rightToLeft = initial }
        let friend = makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(20)), firstName: "Anna")
        var placed: [[CGRect]] = []
        for rightToLeft in [false, true] {
            LoomNavigationStage.rightToLeft = rightToLeft
            let chat = try makeChat()
            chat.seed([friend], [])
            chat.open(friend)
            let input = chat.chat.genericView.inputView
            (input.view as! LoomView).userInterfaceLayoutDirection = rightToLeft ? .rightToLeft : .leftToRight
            chat.chat.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedInputState(ChatTextInputState(inputText: "hi")) } }
            chat.settle()
            let field = input.textFieldContainer.frame, editor = input.textView.scrollView.frame.offsetBy(dx: field.minX, dy: 0)
            let attach = try XCTUnwrap(input.document.placement("attach")).inputFrame("frame")
            let row = try XCTUnwrap(input.document.placement("fieldbuttons")).inputFrame("frame")
            guard case let .record(state)? = input.document.planningRuntime.value(of: "fieldButtons"), case let .list(buttons)? = state["buttons"] else { return XCTFail("no field buttons") }
            let emoji = try XCTUnwrap(buttons.lazy.compactMap { value -> CGFloat? in
                guard case let .record(button) = value, button["id"]?.asString == "entertainments" else { return nil }
                return button["x"]?.asDouble.map { row.minX + CGFloat($0) }
            }.first)
            XCTAssertGreaterThanOrEqual(editor.minX, attach.maxX, "text over the attach button, right to left \(rightToLeft)")
            XCTAssertLessThanOrEqual(editor.maxX, emoji + 8, "text under the emoji button, right to left \(rightToLeft)")
            placed.append([field, editor])
            chat.close()
        }
        XCTAssertEqual(placed[1], placed[0])
    }

    func testTheEmojiButtonClosesAPanelThatAPressHasUsed() throws {
        let friend = makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(20)), firstName: "Anna")
        let chat = try makeChat(), panel = LoomScreenHost(frame: NSRect(x: 0, y: 0, width: 350, height: 300))
        panel.readyOnce()
        chat.context.bindings = AccountContextBindings(rootNavigation: { [unowned navigation = chat.navigation] in navigation }, entertainment: { panel })
        chat.seed([friend], [])
        chat.open(friend)
        let button = chat.chat.genericView.inputView.container.actions.screen
        let press = { button.onEvent?("partFieldButton", ["", ["button": "entertainments", "operation": "openEntertainment"]]) }
        press()
        XCTAssertEqual(panel.popover?.isShown, true)
        press()
        XCTAssertNil(panel.popover)
        button.onEvent?("partFieldHover", ["", "entertainments", true])
        XCTAssertTrue(chat.reach { panel.popover?.isShown == true })
        press()
        XCTAssertEqual(panel.popover?.isShown, true)
        press()
        XCTAssertNil(panel.popover)
    }
}
