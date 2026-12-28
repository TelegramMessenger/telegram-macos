import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramUtils

public enum InviteJoinScreens {
    private static let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(0))

    public static func native(_ invite: ExternalJoiningChatState.Invite) -> [String: Any] {
        let group = TelegramGroup(id: groupId, title: invite.title, photo: [invite.photoRepresentation].compactMap { $0 }, participantCount: Int(invite.participantsCount), role: .member, membership: .Left, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        return ["avatarPeers": [group] + (invite.participants?.map { $0._asPeer() } ?? [])]
    }

    public static func state(_ invite: ExternalJoiningChatState.Invite) -> [String: Value] {
        ["avatar": .string(LoomPeerAvatars.name(groupId)), "name": .string(invite.title), "about": invite.about.map(Value.string) ?? .null,
         "participants": .int(Int(invite.participantsCount)), "channel": .bool(invite.flags.isChannel), "broadcast": .bool(invite.flags.isBroadcast),
         "scam": .bool(invite.flags.isScam), "fake": .bool(invite.flags.isFake), "verified": .bool(invite.flags.isVerified), "preview": preview(invite)]
    }

    private static func preview(_ invite: ExternalJoiningChatState.Invite) -> Value {
        ["avatar": .string(LoomPeerAvatars.name(groupId)), "title": .string(invite.title), "count": .int(Int(invite.participantsCount)),
         "participants": invite.participants.map { .list($0.map(participant)) } ?? .null]
    }

    private static func participant(_ peer: EnginePeer) -> Value {
        let avatar = Value.string(LoomPeerAvatars.name(peer.id))
        guard case let .user(user) = peer else { return .record(["title": .string(peer._asPeer().rawDisplayTitle), "avatar": avatar]) }
        return .record(LoomPeerRecord.user(user).merging(["kind": .string("user"), "avatar": avatar]) { $1 })
    }
}
