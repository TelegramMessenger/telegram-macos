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
        .record([
            "title": .string(peer.displayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "public": .bool(peer.addressName != nil)
        ])
    }
}
