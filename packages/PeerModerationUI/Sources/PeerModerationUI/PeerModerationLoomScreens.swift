import AppAnalytics
import InputDataUI
import LoomCore
import Postbox
import TGUIKit
import TelegramContext
import TelegramCore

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
