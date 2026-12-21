import AppAnalytics
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

enum InviteJoinScreens {
    static let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(0))

    static func configuration(_ arguments: LoomScreenArguments, invite: ExternalJoiningChatState.Invite, title: String, state: [String: Value]) -> LoomScreenConfiguration? {
        guard let context = arguments.account as? any AccountContextProtocol else { return nil }
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: arguments.native("analytics", as: AnalyticsContext.self) ?? Analytics.shared.unresolvedContext())
        let group = TelegramGroup(id: groupId, title: invite.title, photo: [invite.photoRepresentation].compactMap { $0 }, participantCount: Int(invite.participantsCount), role: .member, membership: .Left, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        let peers: [Peer] = [group] + (invite.participants?.map { $0._asPeer() } ?? [])
        return LoomScreenConfiguration(title: title, state: state, modal: { screen, interactions, size in
            let avatars = LoomPeerAvatars.make(account: context.account, fallback: screen.images, roundsForumAvatars: true) { .avatar($0.width >= 70 ? 30 : 20) }
            avatars.update(peers)
            screen.images = avatars
            screen.analyticsContext = origin
            let modal = LoomScreenModal(screen, modalInteractions: interactions, size: size)
            modal.analyticsContext = origin
            return modal
        })
    }

    static func request(_ invite: ExternalJoiningChatState.Invite) -> [String: Value] {
        ["avatar": .string(LoomPeerAvatars.name(groupId)), "name": .string(invite.title), "about": invite.about.map(Value.string) ?? .null,
         "participants": .int(Int(invite.participantsCount)), "channel": .bool(invite.flags.isChannel), "broadcast": .bool(invite.flags.isBroadcast),
         "scam": .bool(invite.flags.isScam), "fake": .bool(invite.flags.isFake), "verified": .bool(invite.flags.isVerified)]
    }

    static func preview(_ invite: ExternalJoiningChatState.Invite) -> Value {
        let colors = theme.colors.peerColors(5)
        return ["avatar": .string(LoomPeerAvatars.name(groupId)), "title": .string(invite.title), "count": .int(Int(invite.participantsCount)),
                "participants": invite.participants.map { .list($0.map { participant($0._asPeer()) }) } ?? .null,
                "avatarColors": .list([.string(colors.top.loomSRGBHex), .string(colors.bottom.loomSRGBHex)])]
    }

    private static func participant(_ peer: Peer) -> Value {
        let avatar = Value.string(LoomPeerAvatars.name(peer.id))
        switch peer {
        case let user as TelegramUser:
            var fields = LoomPeerRecord.user(user)
            fields["kind"] = .string("user")
            fields["avatar"] = avatar
            return .record(fields)
        case let filter as TelegramFilterCategory:
            return .record(["kind": .string("filter"), "category": .int(Int(filter.category.rawValue)), "avatar": avatar])
        case is TelegramStoryRepostPeerObject:
            return .record(["kind": .string("repost"), "avatar": avatar])
        default:
            return .record(["title": .string(peer.rawDisplayTitle), "avatar": avatar])
        }
    }
}
