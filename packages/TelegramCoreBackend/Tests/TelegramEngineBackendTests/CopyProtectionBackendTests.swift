import Postbox
import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class CopyProtectionBackendTests: XCTestCase {
    private func bareMessage(peerId: PeerId, flags: MessageFlags = [], media: [Media] = []) -> Message {
        Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "Text", attributes: [], media: media, peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testPollVotersAndTranslateShareTheSameCopyProtectionRule() {
        let ada = PickerPeers.user(12, "Ada")
        let openGroup = PickerPeers.group(20, "Group")
        let lockedGroupCreator = PickerPeers.group(20, "Group", role: .creator(rank: nil), flags: [.copyProtectionEnabled])
        let lockedChannelAdmin = PickerPeers.channel(21, "Channel", flags: [.copyProtectionEnabled], rights: [.canPostMessages])
        let lockedChannelCreator = PickerPeers.channel(21, "Channel", flags: [.isCreator, .copyProtectionEnabled], rights: [.canPostMessages])
        let lockedUser = CachedUserData().withUpdatedFlags(.copyProtectionEnabled)
        let mineLocked = CachedUserData().withUpdatedFlags(.myCopyProtectionEnabled)

        XCTAssertTrue(PollVoterPages.allowsCopying(bareMessage(peerId: openGroup.id), peer: openGroup, cachedData: nil))
        XCTAssertFalse(PollVoterPages.allowsCopying(bareMessage(peerId: openGroup.id), peer: nil, cachedData: nil))
        XCTAssertFalse(PollVoterPages.allowsCopying(bareMessage(peerId: lockedGroupCreator.id), peer: lockedGroupCreator, cachedData: nil))
        XCTAssertFalse(PollVoterPages.allowsCopying(bareMessage(peerId: lockedChannelAdmin.id), peer: lockedChannelAdmin, cachedData: nil))
        XCTAssertFalse(PollVoterPages.allowsCopying(bareMessage(peerId: lockedChannelCreator.id), peer: lockedChannelCreator, cachedData: nil))
        XCTAssertFalse(PollVoterPages.allowsCopying(bareMessage(peerId: ada.id), peer: ada, cachedData: lockedUser))
        XCTAssertFalse(PollVoterPages.allowsCopying(bareMessage(peerId: ada.id), peer: ada, cachedData: mineLocked))
        XCTAssertTrue(PollVoterPages.allowsCopying(bareMessage(peerId: ada.id), peer: ada, cachedData: CachedUserData()))

        XCTAssertTrue(LoomTranslateSession.canCopyMessage(bareMessage(peerId: openGroup.id), cachedData: nil, peer: openGroup))
        XCTAssertFalse(LoomTranslateSession.canCopyMessage(bareMessage(peerId: lockedGroupCreator.id), cachedData: nil, peer: lockedGroupCreator))
        XCTAssertFalse(LoomTranslateSession.canCopyMessage(bareMessage(peerId: lockedChannelAdmin.id), cachedData: nil, peer: lockedChannelAdmin))
        XCTAssertFalse(LoomTranslateSession.canCopyMessage(bareMessage(peerId: lockedChannelCreator.id), cachedData: nil, peer: lockedChannelCreator))
        XCTAssertFalse(LoomTranslateSession.canCopyMessage(bareMessage(peerId: ada.id), cachedData: lockedUser, peer: ada))
        XCTAssertFalse(LoomTranslateSession.canCopyMessage(bareMessage(peerId: ada.id), cachedData: mineLocked, peer: ada))
        XCTAssertTrue(LoomTranslateSession.canCopyMessage(bareMessage(peerId: ada.id), cachedData: CachedUserData(), peer: ada))
        XCTAssertFalse(LoomTranslateSession.canCopyMessage(bareMessage(peerId: openGroup.id, flags: [.CopyProtected]), cachedData: nil, peer: openGroup))
        XCTAssertFalse(LoomTranslateSession.canCopyMessage(nil, cachedData: nil, peer: openGroup))
    }
}
