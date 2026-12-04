import ChatHistoryModel
import Postbox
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

    private func isEligible(_ message: Message, additionalData: MessageEntryAdditionalData = .init(), isPeerSavedMessages: Bool = false) -> Bool {
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .bubble,
                                                  .Full(rank: nil, rankType: .none, header: .normal), nil,
                                                  .init(nil, additionalData))
        return ChatHistoryRowActions.reactionIsEligible(for: message, entry: entry, isPeerSavedMessages: isPeerSavedMessages)
    }

    private func makePhoto(namespace: Int32 = Namespaces.Message.Cloud, flags: MessageFlags = []) -> Message {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(2))
        let peer = TelegramGroup(id: peerId, title: "Photos", photo: [], participantCount: 2, role: .member,
                                 membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[peerId] = peer
        let id = MessageId(peerId: peerId, namespace: namespace, id: 1)
        let photo = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 1), representations: [],
                                       immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        return Message(stableId: 1, stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
                       timestamp: 0, flags: flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                       author: peer, text: "", attributes: [], media: [photo], peers: peers, associatedMessages: SimpleDictionary(),
                       associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }
}
