import XCTest
import Postbox
import TelegramCore
@testable import SelectPeersUI

final class BotAdminChannelTests: XCTestCase {
    func testChannelLinkUsesAdminPermission() {
        let picker = SelectChatsBehavior(settings: [.botAdminChannels], limit: 1)
        XCTAssertTrue(picker.filterPeer(channel(creator: true)))
        XCTAssertTrue(picker.filterPeer(channel(rights: [.canAddAdmins])))
        XCTAssertTrue(picker.filterPeer(channel(rights: [.canAddAdmins, .canInviteUsers])))
        XCTAssertFalse(picker.filterPeer(channel(rights: [.canInviteUsers])))
        XCTAssertFalse(picker.filterPeer(channel()))
        XCTAssertFalse(picker.filterPeer(channel(rights: [.canAddAdmins], member: false)))
        XCTAssertFalse(picker.filterPeer(channel(rights: [.canAddAdmins], group: true)))
    }

    func testChannelLinkRespectsExclusions() {
        let peer = channel(rights: [.canAddAdmins])
        let picker = SelectChatsBehavior(settings: [.botAdminChannels], excludePeerIds: [peer.id], limit: 1)
        XCTAssertFalse(picker.filterPeer(peer))
    }

    func testInvitePickerStillUsesInvitePermission() {
        let picker = SelectChatsBehavior(settings: [.channels, .groups, .checkInvite], limit: 1)
        XCTAssertFalse(picker.filterPeer(channel(rights: [.canAddAdmins])))
        XCTAssertTrue(picker.filterPeer(channel(rights: [.canInviteUsers])))
    }

    private func channel(creator: Bool = false, rights: TelegramChatAdminRightsFlags = [], group: Bool = false, member: Bool = true) -> TelegramChannel {
        return TelegramChannel(
            id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(1)),
            accessHash: nil, title: "Test", username: nil, photo: [], creationDate: 0, version: 0,
            participationStatus: member ? .member : .left, info: group ? .group(.init(flags: [])) : .broadcast(.init(flags: [])),
            flags: creator ? [.isCreator] : [], restrictionInfo: nil,
            adminRights: rights.isEmpty ? nil : TelegramChatAdminRights(rights: rights),
            bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil
        )
    }
}
