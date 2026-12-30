import TelegramCore
import XCTest
@testable import ChatUI

final class GroupMessageBanRightsTests: XCTestCase {
    func testOnlyAdministratorsWhoMayNotBeEditedAreProtected() {
        let list = [.creator(id: user(1), adminInfo: nil, rank: nil), member(2, editable: false), member(3, editable: true), member(4)]
        XCTAssertEqual(GroupMessageSelection.protectedAdmins(list), [user(1), user(2)])
    }

    func testTheWindowGetsTheRestrictionsOfEachMember() {
        XCTAssertEqual(GroupMessageSelection.bans([member(2, banned: .init(flags: [.banSendPhotos], untilDate: 1)), member(3)]), ["2": 524288])
    }

    private func user(_ id: Int64) -> EnginePeer.Id {
        EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(id))
    }

    private func member(_ id: Int64, editable: Bool? = nil, banned: TelegramChatBannedRights? = nil) -> ChannelParticipant {
        let admin = editable.map { ChannelParticipantAdminInfo(rights: .init(rights: []), promotedBy: user(9), canBeEditedByAccountPeer: $0) }
        let ban = banned.map { ChannelParticipantBannedInfo(rights: $0, restrictedBy: user(9), timestamp: 0, isMember: true) }
        return .member(id: user(id), invitedAt: 0, adminInfo: admin, banInfo: ban, rank: nil, subscriptionUntilDate: nil)
    }
}
