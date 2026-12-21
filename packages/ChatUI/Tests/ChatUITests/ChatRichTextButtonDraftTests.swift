import XCTest
import Postbox
import TelegramCore
import RichTextEditorCore
@testable import ChatUI
@testable import ChatInputPanel

final class ChatRichTextButtonDraftTests: XCTestCase {
    func testCopyTextCanBeAuthoredAndEncodedWithoutChangingWhitespace() throws {
        let action = ButtonAction.copyText("  two lines\nsecond 😀  ")
        XCTAssertEqual(try JSONDecoder().decode(ButtonAction.self, from: JSONEncoder().encode(action)), action)
        XCTAssertEqual(replyMarkupButtonAction(from: action), .copyText(payload: "  two lines\nsecond 😀  "))
    }

    func testUserProfileAcceptsLargeCloudUserIds() {
        let id = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5_000_000_000))
        let draft = ChatRichTextButtonDraft(action: .userProfile(peerId: id.toInt64()))
        XCTAssertEqual(draft.profileId, id)
        XCTAssertEqual(replyMarkupButtonAction(from: draft.action), .openUserProfile(peerId: id))
    }

    func testMalformedAndNonUserProfileIdsCannotBeSaved() {
        let nonUsers = [Namespaces.Peer.CloudChannel, Namespaces.Peer.CloudGroup, Namespaces.Peer.SecretChat].map {
            PeerId(namespace: $0, id: ._internalFromInt64Value(99)).toInt64()
        }
        for raw in nonUsers + [0, -1, Int64.min, Int64.max, 1 << 55, 1 << 32] {
            XCTAssertNil(ChatRichTextButtonDraft(action: .userProfile(peerId: raw)).profileId)
        }
    }
}
