import ChatHistoryModel
@testable import TelegramCore
import XCTest
@testable import ChatUI

final class ChatHistoryReactionEligibilityTests: XCTestCase {
    func testCloudPhotoIsEligibleOnlyWhenDeliveryIsSettled() {
        let photo = makePhoto()
        XCTAssertTrue(isEligible(photo))
        XCTAssertFalse(isEligible(makePhoto(flags: [.Unsent])))
        XCTAssertFalse(isEligible(makePhoto(flags: [.Failed])))
        XCTAssertFalse(isEligible(makePhoto(namespace: Namespaces.Message.Local, flags: [.Unsent])))
        XCTAssertFalse(isEligible(photo, isPeerSavedMessages: true))
    }

    func testReplacingMediaTemporarilyDisablesReactionsOnASentCloudPhoto() {
        let photo = makePhoto()
        let updating = ChatUpdatingMessageMedia(text: "Edited photo", entities: nil, disableUrlPreview: false,
                                               media: .update(.standalone(media: photo.media[0])), invertMediaAttribute: nil, richText: nil, progress: 0.5)
        XCTAssertTrue(isEligible(photo))
        XCTAssertFalse(isEligible(photo, additionalData: .init(updatingMedia: updating)))
    }

    private func isEligible(_ message: EngineRawMessage, additionalData: MessageEntryAdditionalData = .init(), isPeerSavedMessages: Bool = false) -> Bool {
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .bubble,
                                                  .Full(rank: nil, rankType: .none, header: .normal), nil,
                                                  .init(nil, additionalData))
        return ChatHistoryRowActions.reactionIsEligible(for: message, entry: entry, isPeerSavedMessages: isPeerSavedMessages)
    }

    private func makePhoto(namespace: Int32 = Namespaces.Message.Cloud, flags: EngineMessage.Flags = []) -> EngineRawMessage {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(2))
        let peer = makeChatTestGroup(id: peerId, title: "Photos", participantCount: 2)
        var peers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>()
        peers[peerId] = peer
        let id = EngineMessage.Id(peerId: peerId, namespace: namespace, id: 1)
        let photo = TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: 1), representations: [],
                                       immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        return makeChatTestMessage(
            stableId: 1, id: id, timestamp: 0, flags: flags, author: peer, media: [photo], peers: peers
        )
    }
}
