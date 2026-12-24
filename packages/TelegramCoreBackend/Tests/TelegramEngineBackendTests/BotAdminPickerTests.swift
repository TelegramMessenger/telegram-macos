import XCTest
import Postbox
import TelegramCore
@testable import TelegramEngineBackend

final class BotAdminPickerTests: XCTestCase {
    func testChannelLinkUsesAdminPermission() {
        let picker = PeerPickerSettings.botAdminChannels
        XCTAssertTrue(picker.allows(channel(creator: true), exclude: []))
        XCTAssertTrue(picker.allows(channel(rights: [.canAddAdmins]), exclude: []))
        XCTAssertTrue(picker.allows(channel(rights: [.canAddAdmins, .canInviteUsers]), exclude: []))
        XCTAssertFalse(picker.allows(channel(rights: [.canInviteUsers]), exclude: []))
        XCTAssertFalse(picker.allows(channel(), exclude: []))
        XCTAssertFalse(picker.allows(channel(rights: [.canAddAdmins], membership: .left), exclude: []))
        XCTAssertFalse(picker.allows(channel(rights: [.canAddAdmins], membership: .kicked), exclude: []))
        XCTAssertFalse(picker.allows(channel(rights: [.canAddAdmins], group: true), exclude: []))
    }

    func testChannelLinkRespectsExclusions() {
        let peer = channel(rights: [.canAddAdmins])
        let picker = PeerPickerSettings.botAdminChannels
        XCTAssertFalse(picker.allows(peer, exclude: [peer.id]))
    }

    func testInvitePickerStillUsesInvitePermission() {
        let picker: PeerPickerSettings = [.channels, .groups, .checkInvite]
        XCTAssertFalse(picker.allows(channel(rights: [.canAddAdmins]), exclude: []))
        XCTAssertTrue(picker.allows(channel(rights: [.canInviteUsers]), exclude: []))
    }

    func testChannelLinkUsesAllLocalChannelsBeforeAndAfterSearch() {
        let picker = PeerPickerSettings.botAdminChannels
        let queries = ["", "Older", "Archived", ""]
        XCTAssertEqual(queries.map { picker.chatSource(for: $0) }, [
            .localChannels(count: .max), .search("older"), .search("archived"), .localChannels(count: .max)
        ])
    }

    func testOtherPickersStillUseRecentChats() {
        let mixed: PeerPickerSettings = [.channels, .groups, .checkInvite]
        let groups: PeerPickerSettings = [.groups, .checkInvite]
        XCTAssertTrue(groups.allows(channel(rights: [.canInviteUsers], group: true), exclude: []))
        XCTAssertFalse(groups.allows(channel(rights: [.canInviteUsers]), exclude: []))
        for picker in [mixed, groups, PeerPickerSettings.channels, []] {
            XCTAssertEqual(picker.chatSource(for: ""), .recent(count: 100))
            XCTAssertEqual(picker.chatSource(for: "News"), .search("news"))
        }
    }

    private func channel(creator: Bool = false, rights: TelegramChatAdminRightsFlags = [], group: Bool = false, membership: TelegramChannelParticipationStatus = .member) -> TelegramChannel {
        return TelegramChannel(
            id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(1)),
            accessHash: nil, title: "Test", username: nil, photo: [], creationDate: 0, version: 0,
            participationStatus: membership, info: group ? .group(.init(flags: [])) : .broadcast(.init(flags: [])),
            flags: creator ? [.isCreator] : [], restrictionInfo: nil,
            adminRights: rights.isEmpty ? nil : TelegramChatAdminRights(rights: rights),
            bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil
        )
    }
}
