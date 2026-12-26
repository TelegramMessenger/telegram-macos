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

public protocol PhoneCallScreenHost: SharedAccountContextProtocol {
    var peerCall: PeerCallScreen? { get set }
}

public struct PhoneCallUIHooks {
    public let getCrossAccountCallSession: (any SharedAccountContextProtocol) -> PCallSession?
    public let getCrossAccountGroupCall: (any SharedAccountContextProtocol) -> (any GroupCallContextProtocol)?
    public let joinConference: (any AccountContextProtocol, GroupCallInfo, InternalGroupCallReference) -> Signal<any GroupCallContextProtocol, NoError>
    public let isPasscodeLocked: () -> Bool

    public init(getCrossAccountCallSession: @escaping (any SharedAccountContextProtocol) -> PCallSession?, getCrossAccountGroupCall: @escaping (any SharedAccountContextProtocol) -> (any GroupCallContextProtocol)?, joinConference: @escaping (any AccountContextProtocol, GroupCallInfo, InternalGroupCallReference) -> Signal<any GroupCallContextProtocol, NoError>, isPasscodeLocked: @escaping () -> Bool = { false }) {
        (self.getCrossAccountCallSession, self.getCrossAccountGroupCall, self.joinConference, self.isPasscodeLocked) = (getCrossAccountCallSession, getCrossAccountGroupCall, joinConference, isPasscodeLocked)
    }

    public static let placeholder = PhoneCallUIHooks(getCrossAccountCallSession: { _ in nil }, getCrossAccountGroupCall: { _ in nil }, joinConference: { _, _, _ in .complete() })
    public private(set) static var shared = placeholder
    public static func install(_ hooks: PhoneCallUIHooks) {
        shared = hooks
        AppActions.register(.featureMakeGroupCallAvatarMenuItem) { GroupCallAvatarMenuItem($1, context: $0) }
    }
}

public func callActionBlockedByPasscodeLock(_ window: PlatformWindow?) -> Bool {
    guard PhoneCallUIHooks.shared.isPasscodeLocked() else { return false }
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
