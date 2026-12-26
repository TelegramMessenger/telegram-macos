import FeatureNavigation
import Foundation
import LoomUI; import PlatformServices
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramCallsCore
import TelegramTheme
import PrivateCallScreen
import InputDataUI
import TelegramUtils
import LoomCore

public protocol PhoneCallScreenHost: CallHost {
    var peerCall: PeerCallScreen? { get set }
}

public func callActionBlockedByPasscodeLock(_ lock: AppLockState, _ window: PlatformWindow?) -> Bool {
    guard lock.isPasscodeLocked else { return false }
    if let window { CallNotices.show("passcodeLocked", for: window) }
    return true
}

public enum GroupCallIdentity {
    public static func records(_ peers: [FoundPeer], account: Peer, chat: Peer) -> Value {
        .record([
            "ready": true, "isGroup": .bool(chat.isGroup), "isSupergroup": .bool(chat.isSupergroup),
            "account": peerRecord(account, subscribers: nil),
            "peers": .list(peers.map { peerRecord($0.peer._asPeer(), subscribers: $0.subscribers) })
        ])
    }

    static func peerRecord(_ peer: Peer, subscribers: Int32?) -> Value {
        let name = LoomPeerRecord.name(peer)
        let title: Value = switch peer {
        case let filter as TelegramFilterCategory: filter.displayTitle.map(Value.string) ?? .null
        case let repost as TelegramStoryRepostPeerObject: .string(repost.displayTitle ?? "")
        default: name?["title"] ?? .null
        }
        return .record([
            "id": .string(String(peer.id.toInt64())), "title": title, "user": name?["user"] ?? .null,
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "isChannel": .bool(peer.isChannel), "isGroup": .bool(peer.isGroup), "isSupergroup": .bool(peer.isSupergroup),
            "subscribers": subscribers.map { .int(Int($0)) } ?? .null,
            "isScam": .bool(peer.isScam), "isFake": .bool(peer.isFake), "isVerified": .bool(peer.isVerified),
            "verificationIcon": peer.verificationIconFileId.map { .int(Int($0)) } ?? .null,
            "isStoryRepost": .bool(peer is TelegramStoryRepostPeerObject),
        ])
    }
}
