@testable import ClientApp
import Postbox
import XCTest

final class ClientDraftTests: XCTestCase {
    private let first = MessageId(peerId: PeerId(1), namespace: 0, id: 1)
    private let second = MessageId(peerId: PeerId(1), namespace: 0, id: 2)

    func testCancelEditRestoresDraftAndReply() {
        var draft = ClientMain.Draft()
        draft.input = Updated_ChatTextInputState(string: "  Tomorrow 👋\n")
        draft.reply = (first, "Mira", "When?")
        draft.edit = (second, "Old", Updated_ChatTextInputState(string: "Old"))
        draft.input = Updated_ChatTextInputState(string: "Updated")
        XCTAssertEqual(draft.input.string, "Updated")
        XCTAssertEqual(draft.edit?.preview, "Old")

        draft.closeQuote()
        XCTAssertEqual(draft.input.string, "  Tomorrow 👋\n")
        XCTAssertEqual(draft.reply?.id, first)
        XCTAssertNil(draft.edit)

        draft.closeQuote()
        XCTAssertNil(draft.reply)
        XCTAssertEqual(draft.input.string, "  Tomorrow 👋\n")
    }

    func testPendingForwardIsSuspendedWhileEditing() {
        var draft = ClientMain.Draft()
        draft.forward = [first]
        draft.edit = (second, "Old", Updated_ChatTextInputState(string: "Old"))
        draft.input = Updated_ChatTextInputState(string: "")
        XCTAssertFalse(draft.forwarding)

        draft.closeQuote()
        XCTAssertTrue(draft.forwarding)
        XCTAssertEqual(draft.forward, [first])
        XCTAssertEqual(draft.input.string, "")

        draft.closeQuote()
        XCTAssertFalse(draft.forwarding)
        XCTAssertTrue(draft.forward.isEmpty)
    }

    func testReplacingEditKeepsOriginalDraft() {
        var draft = ClientMain.Draft()
        draft.input = Updated_ChatTextInputState(string: "Unsent")
        draft.edit = (first, "First", Updated_ChatTextInputState(string: "First"))
        draft.input = Updated_ChatTextInputState(string: "Changed")
        draft.edit = (second, "Second", Updated_ChatTextInputState(string: "Second"))
        XCTAssertEqual(draft.input.string, "Second")
        draft.closeQuote()
        XCTAssertEqual(draft.input.string, "Unsent")
    }
}
