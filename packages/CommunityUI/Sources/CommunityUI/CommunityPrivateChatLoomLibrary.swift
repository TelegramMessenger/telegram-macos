import Cocoa
import InputDataUI
import LoomCore
import Postbox
import ShortPeerRow
import TelegramContext
import TelegramUtils
import TGUIKit

enum CommunityPrivateChatLoomLibrary {
    static func make(context: any AccountContextProtocol, chatPeer: Peer?, requestedBy: Peer?, memberCount: Int32?, messageOwner: @escaping () -> Void) -> (state: [String: Value], images: LoomPeerAvatars, meta: [String: Value], onResult: (Value) -> Void) {
        let images = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages) { _ in
            .avatar(24)
        }
        if let chatPeer {
            images.update([chatPeer])
        }
        let hasOwner = requestedBy != nil
        let state: [String: Value] = [
            "chatTitle": chatPeer.map { .string($0.displayTitle) } ?? .null,
            "avatar": .string(chatPeer.map { LoomPeerAvatars.name($0.id) } ?? ""),
            "memberCount": .int(Int(memberCount ?? 0)),
            "hasOwner": .bool(hasOwner),
        ]
        let meta: [String: Value] = hasOwner ? [:] : ["cancelButton": .string("")]
        return (state, images, meta, { value in
            guard value == .string("messageOwner") else { return }
            DispatchQueue.main.async(execute: messageOwner)
        })
    }
}
