@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientDraftsTests: XCTestCase {
    private let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(42))

    func testNormalizedAndEncodePreservesTextEntitiesAndReplyAndClearsWhenEmpty() {
        XCTAssertNil(ClientDraftSync.normalized(text: "", reply: nil))
        let reply = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 99)
        let entities = [MessageTextEntity(range: 0..<4, type: .Bold), MessageTextEntity(range: 10..<14, type: .TextUrl(url: "https://telegram.org"))]
        let draft = ClientDraftSync.normalized(text: "Bold link maps", entities: entities, reply: reply)
        XCTAssertEqual(draft, ClientStoredDraft(text: "Bold link maps", entities: entities, reply: reply))

        let encoded = ClientDraftSync.encode(draft, timestamp: 1_700_000_000)
        XCTAssertEqual(encoded?.text, "Bold link maps")
        XCTAssertEqual(encoded?.entities, entities)
        XCTAssertEqual(encoded?.replySubject?.messageId, reply)
        XCTAssertEqual(encoded?.timestamp, 1_700_000_000)
        XCTAssertEqual(ClientDraftSync.decode(encoded), draft)
        XCTAssertNil(ClientDraftSync.encode(nil, timestamp: 1_700_000_000))
    }

    func testExternalDraftAdoptionRespectsLocalTypingAndEditMode() {
        let external = ClientStoredDraft(text: "synced from phone", entities: [], reply: nil)
        XCTAssertTrue(ClientDraftSync.shouldAdoptExternal(external, localText: "", isEditing: false))
        XCTAssertFalse(ClientDraftSync.shouldAdoptExternal(external, localText: "already typing", isEditing: false))
        XCTAssertFalse(ClientDraftSync.shouldAdoptExternal(external, localText: "", isEditing: true))
        XCTAssertFalse(ClientDraftSync.shouldAdoptExternal(nil, localText: "", isEditing: false))
    }

    func testChatListDraftSpansFormatPrefixWithThemeRoleFollowedByDraftBody() {
        let spans = ClientDraftSync.chatListSpans(label: "Draft:", draftText: "I will bring the maps and")
        XCTAssertEqual(spans, [
            ["text": "Draft: ", "color": "draftLabel"],
            ["text": "I will bring the maps and"],
        ])
    }
}
