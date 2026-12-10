import Cocoa
import PeerAvatarHooks
import InputDataUI
import LoomCore
import Postbox
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

enum CommunityPrivateChatLoomLibrary {
    static func make(context: any AccountContextProtocol, chatPeer: Peer?, requestedBy: Peer?, memberCount: Int32?, messageOwner: @escaping () -> Void) -> (state: [String: Value], images: any FeaturePeerAvatarSource, meta: [String: Value], onResult: (Value) -> Void) {
        let images = FeaturePeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages) { _ in
            .avatar(24)
        }
        if let chatPeer {
            images.update([chatPeer])
        }
        let state: [String: Value] = [
            "chat": chatPeer.map(peerRecord) ?? .null,
            "memberCount": memberCount.map { .int(Int($0)) } ?? .null,
            "requestedById": requestedBy.map { .string(String($0.id.toInt64())) } ?? .null,
        ]
        let meta: [String: Value] = requestedBy == nil ? ["cancelButton": .string("")] : [:]
        return (state, images, meta, { value in
            guard value == .string("messageOwner") else { return }
            DispatchQueue.main.async(execute: messageOwner)
        })
    }

    private static func peerRecord(_ peer: Peer) -> Value {
        var record: [String: Value] = ["id": .string(String(peer.id.toInt64()))]
        switch peer {
        case let user as TelegramUser:
            record["user"] = .record([
                "firstName": user.firstName.map(Value.string) ?? .null,
                "lastName": user.lastName.map(Value.string) ?? .null,
                "phone": user.phone.map(Value.string) ?? .null,
                "anonymous": .bool(user.id.isAnonymousSavedMessages),
            ])
        case let group as TelegramGroup:
            record["title"] = .string(group.title)
        case let channel as TelegramChannel:
            record["title"] = .string(channel.title)
        case let community as TelegramCommunity:
            record["title"] = .string(community.title)
        case is TelegramFilterCategory, is TelegramStoryRepostPeerObject:
            record["syntheticTitle"] = .string(peer.displayTitle)
        default:
            break
        }
        return .record(record)
    }
}
