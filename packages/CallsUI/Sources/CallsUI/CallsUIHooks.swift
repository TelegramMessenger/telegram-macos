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

private struct HookBox<T> {
    private var value: T?
    private let name: String
    private let placeholder: T

    init(_ name: String, placeholder: T) { (self.name, self.placeholder) = (name, placeholder) }
    var isInstalled: Bool { value != nil }
    var shared: T {
        if let value { return value }
        assertionFailure("\(name).install must be called before use")
        return placeholder
    }
    mutating func install(_ hooks: T) {
        assert(Thread.isMainThread, "\(name).install must be called on the main thread")
        value = hooks
    }
}

public protocol PhoneCallScreenHost: SharedAccountContextProtocol {
    var peerCall: PeerCallScreen? { get set }
}

public enum ConferenceCallJoinResult {
    case success(any GroupCallContextProtocol), fail, samePeer(any GroupCallContextProtocol)
}

public extension AppAction where Input == (PlatformWindow, String, Set<PeerId>), Output == Signal<[PeerId], NoError> {
    static var phoneCallSelectModalPeers: Self { .init("phoneCall.selectModalPeers") }
}

public extension AppAction where Input == (PlatformWindow, Int32, String, () -> Void), Output == Signal<[PeerId], NoError> {
    static var phoneCallSelectNewCallPeers: Self { .init("phoneCall.selectNewCallPeers") }
}

public extension AppAction where Input == (GroupCallInfo, InternalGroupCallReference), Output == Signal<ConferenceCallJoinResult, NoError> {
    static var callsRequestOrJoinConferenceCall: Self { .init("calls.requestOrJoinConferenceCall") }
}


public struct PhoneCallUIHooks {
    public let getCrossAccountCallSession: (any SharedAccountContextProtocol) -> PCallSession?
    public let getCrossAccountGroupCall: (any SharedAccountContextProtocol) -> (any GroupCallContextProtocol)?
    public let groupCallMinFullScreenSize: () -> NSSize
    public let applyGroupCallResult: (any SharedAccountContextProtocol, any GroupCallContextProtocol) -> Void
    public let isPasscodeLocked: () -> Bool

    public init(getCrossAccountCallSession: @escaping (any SharedAccountContextProtocol) -> PCallSession?, getCrossAccountGroupCall: @escaping (any SharedAccountContextProtocol) -> (any GroupCallContextProtocol)?, groupCallMinFullScreenSize: @escaping () -> NSSize, applyGroupCallResult: @escaping (any SharedAccountContextProtocol, any GroupCallContextProtocol) -> Void, isPasscodeLocked: @escaping () -> Bool = { false }) {
        (self.getCrossAccountCallSession, self.getCrossAccountGroupCall, self.groupCallMinFullScreenSize, self.applyGroupCallResult, self.isPasscodeLocked) = (getCrossAccountCallSession, getCrossAccountGroupCall, groupCallMinFullScreenSize, applyGroupCallResult, isPasscodeLocked)
    }

    public static let placeholder = PhoneCallUIHooks(getCrossAccountCallSession: { _ in nil }, getCrossAccountGroupCall: { _ in nil }, groupCallMinFullScreenSize: { NSMakeSize(700, 540) }, applyGroupCallResult: { _, _ in })
    private static var box = HookBox("PhoneCallUIHooks", placeholder: placeholder)
    public static var isInstalled: Bool { box.isInstalled }
    public static var shared: PhoneCallUIHooks { box.shared }
    public static func install(_ hooks: PhoneCallUIHooks) { box.install(hooks) }
}

public func callActionBlockedByPasscodeLock(_ window: PlatformWindow?) -> Bool {
    guard PhoneCallUIHooks.isInstalled, PhoneCallUIHooks.shared.isPasscodeLocked() else { return false }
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
