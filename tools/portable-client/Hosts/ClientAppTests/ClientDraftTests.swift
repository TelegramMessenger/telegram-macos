@testable import ClientApp
import Postbox
import XCTest

final class ClientDraftTests: XCTestCase {
    private let first = MessageId(peerId: PeerId(1), namespace: 0, id: 1)
    private let second = MessageId(peerId: PeerId(1), namespace: 0, id: 2)

    func testCancelEditRestoresDraftAndReply() {
        var draft = ClientMain.Draft()
        draft.text = "  Tomorrow 👋\n"
        draft.reply = (first, "Mira", "When?")
        draft.edit = (second, "Old", "Old")
        draft.text = "Updated"
        XCTAssertEqual(draft.text, "Updated")
        XCTAssertEqual(draft.edit?.preview, "Old")

        draft.closeQuote()
        XCTAssertEqual(draft.text, "  Tomorrow 👋\n")
        XCTAssertEqual(draft.reply?.id, first)
        XCTAssertNil(draft.edit)

        draft.closeQuote()
        XCTAssertNil(draft.reply)
        XCTAssertEqual(draft.text, "  Tomorrow 👋\n")
    }

    func testPendingForwardIsSuspendedWhileEditing() {
        var draft = ClientMain.Draft()
        draft.forward = [first]
        draft.edit = (second, "Old", "Old")
        draft.text = ""
        XCTAssertFalse(draft.forwarding)

        draft.closeQuote()
        XCTAssertTrue(draft.forwarding)
        XCTAssertEqual(draft.forward, [first])
        XCTAssertEqual(draft.text, "")

        draft.closeQuote()
        XCTAssertFalse(draft.forwarding)
        XCTAssertTrue(draft.forward.isEmpty)
    }

    func testReplacingEditKeepsOriginalDraft() {
        var draft = ClientMain.Draft()
        draft.text = "Unsent"
        draft.edit = (first, "First", "First")
        draft.text = "Changed"
        draft.edit = (second, "Second", "Second")
        XCTAssertEqual(draft.text, "Second")
        draft.closeQuote()
        XCTAssertEqual(draft.text, "Unsent")
    }
}
