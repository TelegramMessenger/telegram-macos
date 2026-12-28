import Postbox
import TelegramCore
import XCTest
@testable import ChatUI

final class GroupMessageBanRightsTests: XCTestCase {
    func testOnlyAdministratorsWhoMayNotBeEditedAreProtected() {
        let creator = RenderedChannelParticipant(participant: .creator(id: user(1).id, adminInfo: nil, rank: nil), peer: .user(user(1)))
        let list = [creator, member(2, editable: false), member(3, editable: true), member(4, editable: nil)]
        XCTAssertEqual(GroupMessageSelection.protectedAdmins(list), Set([1, 2].map { user($0).id }))
    }

    private func user(_ id: Int64) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)), accessHash: nil, firstName: "U", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil,
                     restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                     subscriberCount: nil, verificationIconFileId: nil)
    }

    private func member(_ id: Int64, editable: Bool?) -> RenderedChannelParticipant {
        let info = editable.map { ChannelParticipantAdminInfo(rights: .init(rights: []), promotedBy: user(9).id, canBeEditedByAccountPeer: $0) }
        return RenderedChannelParticipant(participant: .member(id: user(id).id, invitedAt: 0, adminInfo: info, banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: .user(user(id)))
    }
}
