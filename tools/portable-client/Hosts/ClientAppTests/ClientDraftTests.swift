@testable import ClientApp
import Postbox
import TelegramCore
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

    func testEditOutcomeKeepsDraftUntilConfirmed() {
        var draft = ClientMain.Draft()
        let composed = Updated_ChatTextInputState(string: "Unsent", selectionRange: 1..<4)
        draft.input = composed
        draft.reply = (first, "Mira", "When?")
        draft.forward = [first]
        draft.edit = (second, "Old", Updated_ChatTextInputState(string: "Old"))
        let session = draft.editSession
        draft.input = Updated_ChatTextInputState(string: "Updated", selectionRange: 1..<3)
        let input = draft.input
        XCTAssertEqual(session, draft.editSession)
        var pending = ClientMain.PendingEdits()
        guard let failed = pending.begin(second) else { return XCTFail("missing request") }
        XCTAssertNil(pending.begin(second))
        XCTAssertNil(pending.resolve(second, failed, .progress(0.5)))
        XCTAssertEqual(pending.resolve(second, failed, .done(false)), false)
        XCTAssertEqual(draft.input, input)
        XCTAssertNotNil(draft.edit)
        guard let retry = pending.begin(second) else { return XCTFail("missing retry") }
        XCTAssertNotEqual(retry, failed)
        XCTAssertNil(pending.resolve(second, failed, .done(true)))
        XCTAssertEqual(pending.resolve(second, retry, .done(true)), true)
        XCTAssertNil(pending.resolve(second, retry, .done(false)))
        draft.input = Updated_ChatTextInputState(string: "Updated", selectionRange: 7..<7)
        XCTAssertTrue(draft.finishEdit(session: session, input: input))
        XCTAssertNil(draft.edit)
        XCTAssertEqual(draft.input, composed)
        XCTAssertEqual(draft.reply?.id, first)
        XCTAssertEqual(draft.forward, [first])
    }

    func testEditCompletionCannotClearNewerInputOrSession() {
        var draft = ClientMain.Draft()
        draft.edit = (second, "Old", Updated_ChatTextInputState(string: "Submitted"))
        let session = draft.editSession, input = draft.input
        draft.input = Updated_ChatTextInputState(string: "Newer")
        XCTAssertFalse(draft.finishEdit(session: session, input: input))
        XCTAssertEqual(draft.input.string, "Newer")
        draft.closeQuote()
        draft.edit = (second, "Old", input)
        XCTAssertFalse(draft.finishEdit(session: session, input: input))
        XCTAssertNotNil(draft.edit)
        var pending = ClientMain.PendingEdits()
        guard let request = pending.begin(second) else { return XCTFail("missing request") }
        pending = ClientMain.PendingEdits()
        XCTAssertNil(pending.resolve(second, request, .done(true)))
    }
}
