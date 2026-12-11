import LoomCore
import Postbox
import ShortPeerRow
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

enum DiscussionSetLoomLibrary {
    static func make(context: any AccountContextProtocol, channel: Peer, group: Peer) -> (state: [String: Value], images: LoomPeerAvatars) {
        let avatars = LoomPeerAvatars(account: context.account, fallback: nil, placeholderFont: { _ in .avatar(22) })
        avatars.update([channel, group])
        return (["channel": record(channel), "group": record(group)], avatars)
    }

    private static func record(_ peer: Peer) -> Value {
        let hasRawTitle = peer is TelegramChannel || peer is TelegramGroup || peer is TelegramCommunity
        return .record([
            "title": hasRawTitle ? .string(peer.rawDisplayTitle) : .null,
            "fallbackTitle": hasRawTitle ? .null : .string(peer.displayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "addressName": peer.addressName.map(Value.string) ?? .null
        ])
    }
}
