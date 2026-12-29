import FeatureNavigation
import Foundation
import LoomUI; import PlatformServices
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramCallsCore
import TelegramTheme
import PrivateCallScreen
import InputDataUI
import TelegramUtils
import LoomCore; import TelegramEngineBackend

public protocol PhoneCallScreenHost: CallHost {
    var peerCall: PeerCallScreen? { get set }
}

public func callActionBlockedByPasscodeLock(_ lock: AppLockState, _ window: PlatformWindow?) -> Bool {
    guard lock.isPasscodeLocked else { return false }
    if let window { CallNotices.show("passcodeLocked", for: window) }
    return true
}

enum GroupCallIdentity {
    static func records(_ peers: [FoundPeer], account: EnginePeer, chat: EnginePeer) -> Value {
        let rawChat = chat._asPeer()
        return .record([
            "ready": true, "isGroup": .bool(rawChat.isGroup), "isSupergroup": .bool(rawChat.isSupergroup),
            "account": peerRecord(account, subscribers: nil),
            "peers": .list(peers.map { peerRecord($0.peer, subscribers: $0.subscribers) })
        ])
    }

    static func peerRecord(_ peer: EnginePeer, subscribers: Int32?) -> Value {
        let raw = peer._asPeer()
        return LoomAppDataInviteRecords.peerName(peer, id: peer.id.toInt64(), avatar: LoomPeerAvatars.name(peer.id), fields: [
            "isChannel": .bool(raw.isChannel), "isGroup": .bool(raw.isGroup), "isSupergroup": .bool(raw.isSupergroup),
            "subscribers": subscribers.map { .int(Int($0)) } ?? .null,
            "isScam": .bool(raw.isScam), "isFake": .bool(raw.isFake), "isVerified": .bool(raw.isVerified),
            "verificationIcon": raw.verificationIconFileId.map { .int(Int($0)) } ?? .null,
        ])
    }
}
