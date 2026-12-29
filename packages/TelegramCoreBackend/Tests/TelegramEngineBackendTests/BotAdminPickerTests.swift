import XCTest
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

    func testTheRecentChatsOfAPickerAreOnlyTheOnesItShows() {
        let hidden = channel(rights: [.canInviteUsers], group: true), person = PickerPeers.user(2, "Ada"), group = PickerPeers.group(3, "G")
        let secret = TelegramSecretChat(id: PickerPeers.id(4, Namespaces.Peer.SecretChat), creationDate: 0, regularPeerId: person.id, accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
        func shown(_ settings: PeerPickerSettings) -> [EnginePeer.Id] {
            let filter = settings.chatFilter(exclude: [hidden.id]), peers: [EngineRawPeer] = [hidden, person, group, secret]
            return peers.filter { filter.includes(peer: $0, groupId: .root, isRemovedFromTotalUnreadCount: false, isUnread: false, isContact: true, messageCounterResult: nil) }.map(\.id)
        }
        XCTAssertEqual(shown([.groups, .checkInvite]), [group.id])
        XCTAssertEqual(shown([.contacts, .remote]), [person.id, secret.id])
    }

    private func channel(creator: Bool = false, rights: TelegramChatAdminRightsFlags = [], group: Bool = false, membership: TelegramChannelParticipationStatus = .member) -> TelegramChannel {
        PickerPeers.channel(1, "Test", group: group, flags: creator ? [.isCreator] : [], rights: rights.isEmpty ? nil : rights, membership: membership)
    }
}
