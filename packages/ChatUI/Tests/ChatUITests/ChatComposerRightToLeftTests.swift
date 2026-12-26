import InputView
import LoomNavigation
import LoomUI
import Postbox
import TelegramCore
import XCTest
@testable import ChatInputPanel
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testRightToLeftKeepsTheMessageFieldBetweenItsButtons() throws {
        let initial = LoomNavigationStage.rightToLeft
        defer { LoomNavigationStage.rightToLeft = initial }
        let friend = makeChatTestUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(20)), firstName: "Anna")
        var placed: [[CGRect]] = []
        for rightToLeft in [false, true] {
            LoomNavigationStage.rightToLeft = rightToLeft
            let chat = try makeChat()
            chat.seed([friend], [])
            chat.open(friend)
            let input = chat.chat.genericView.inputView
            input.view.userInterfaceLayoutDirection = rightToLeft ? .rightToLeft : .leftToRight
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
}
