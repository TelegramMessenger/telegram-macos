import AppAnalytics
import Cocoa
import HostedRows
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme

public enum PeerModerationTagRankType {
    case none
    case admin
    case owner
}

public struct PeerModerationHooks {
    public var makeChatController: (any AccountContextProtocol, PeerId) -> ViewController? = { _, _ in nil }
    public var makeTagPreviewItem: (CGFloat, any AccountContextProtocol, Peer, String, PeerModerationTagRankType, String, TelegramPresentationTheme, @escaping () -> NSRect) -> HostedRowItem = { width, _, _, _, _, _, _, _ in
        HostedRowItem(NSSize(width: width + 40, height: 0), stableId: arc4random())
    }
    public var updateTagPreviewBackground: (HostedRowView, Bool) -> Void = { _, _ in }
    public var selectAddMembers: (any AccountContextProtocol, String) -> Signal<[PeerId], NoError> = { _, _ in .complete() }
    public var selectSearchChannelMember: (any AccountContextProtocol, PeerId, PeerChannelMemberCategoriesContextsManager, String, @escaping (Peer, @escaping () -> Void, RenderedChannelParticipant?) -> Signal<[ContextMenuItem], NoError>) -> Signal<PeerId?, NoError> = { _, _, _, _, _ in .complete() }
    public var selectBlocklistMember: (any AccountContextProtocol, PeerId, PeerChannelMemberCategoriesContextsManager, String, @escaping (PeerId, RenderedChannelParticipant?) -> Signal<Bool, NoError>) -> Signal<PeerId?, NoError> = { _, _, _, _, _ in .complete() }
    public var selectPermissionExceptionMember: (any AccountContextProtocol, PeerId, String, @escaping (PeerId, RenderedChannelParticipant?) -> Signal<Bool, NoError>) -> Signal<RenderedChannelParticipant?, NoError> = { _, _, _, _ in .complete() }

    public init() {}

    private static var _shared: PeerModerationHooks?

    public static var shared: PeerModerationHooks {
        return _shared ?? PeerModerationHooks()
    }

    public static func install(_ hooks: PeerModerationHooks) {
        assert(Thread.isMainThread, "PeerModerationHooks.install must be called on the main thread")
        _shared = hooks
    }
}

public extension AppAction where Input == (NavigationViewController, PeerId), Output == Void {
    static var peerModerationPushPeerInfo: Self { .init("peerModeration.pushPeerInfo") }
}

public extension AppAction where Input == Peer, Output == ViewController {
    static var peerModerationMakePeerInfoController: Self { .init("peerModeration.makePeerInfoController") }
}

public enum PeerModerationLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("peer.blocklist", bundle: .module) { context, arguments in
            guard let peerId = Self.peerId(from: arguments, key: "peerId") else { return nil }
            return ChannelBlocklistLoomLibrary.make(context: context, peerId: peerId)
        }
        LoomScreenRegistry.register("peer.members", bundle: .module) { context, arguments in
            guard let peerId = Self.peerId(from: arguments, key: "peerId") else { return nil }
            return ChannelMembersLoomLibrary.make(context: context, peerId: peerId)
        }
        LoomScreenRegistry.register("peer.permissions", bundle: .module) { context, arguments in
            guard let peerId = Self.peerId(from: arguments, key: "peerId") else { return nil }
            return ChannelPermissionsLoomLibrary.make(context: context, peerId: peerId)
        }
        LoomScreenRegistry.register("peer.restricted", bundle: .module) { context, arguments in
            guard let peerId = Self.peerId(from: arguments, key: "peerId"),
                  let memberId = Self.peerId(from: arguments, key: "memberId") else {
                return nil
            }
            let initialParticipant = arguments.native("initialParticipant", as: ChannelParticipant.self)
            let analyticsContext = arguments.native("analyticsContext", as: AnalyticsContext.self)
            let updated = arguments.native("updated", as: ((TelegramChatBannedRights) -> Void).self) ?? { _ in }
            return RestrictedLoomLibrary.make(
                context: context,
                peerId: peerId,
                memberId: memberId,
                initialParticipant: initialParticipant,
                analyticsContext: analyticsContext,
                updated: updated
            )
        }
    }

    private static func peerId(from arguments: LoomScreenArguments, key: String) -> PeerId? {
        arguments.native(key, as: PeerId.self)
            ?? arguments.state[key]?.asInt.map { PeerId(Int64($0)) }
            ?? arguments.state[key]?.asString.flatMap(Int64.init).map { PeerId($0) }
    }
}
