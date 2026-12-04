import InputDataUI
import LoomCore
import Postbox
import TelegramContext
import TelegramCore
import TGUIKit

public extension AppAction where Input == (String, Window), Output == Void {
    static var inviteLinksShareLink: Self { .init("inviteLinks.shareLink") }
}

public extension AppAction where Input == PeerId, Output == Void {
    static var inviteLinksOpenPeerInfo: Self { .init("inviteLinks.openPeerInfo") }
}

public extension AppAction where Input == (String, String, Window), Output == Void {
    static var inviteLinksShareQrImage: Self { .init("inviteLinks.shareQrImage") }
}

public enum InviteLinksLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("invite.permanent", bundle: .module) { context, arguments in
            guard let peerId = Self.peerId(from: arguments) else { return nil }
            return InvitePermanentLoomLibrary.make(context: context, peerId: peerId)
        }
        LoomScreenRegistry.register("invite.privacyLimited", bundle: .module) { context, arguments in
            guard let peerId = Self.peerId(from: arguments) else { return nil }
            let ids = arguments.native("ids", as: [PeerId].self)
                ?? (arguments.state["ids"]?.asList ?? []).compactMap { value in
                    value.asInt.map { PeerId(Int64($0)) } ?? value.asString.flatMap(Int64.init).map { PeerId($0) }
                }
            let forbidden = arguments.native("forbidden", as: [TelegramForbiddenInvitePeer].self) ?? []
            return InvitePrivacyLimitedLoomLibrary.make(context: context, peerId: peerId, ids: ids, forbidden: forbidden)
        }
        LoomScreenRegistry.register("invite.edit", bundle: .module) { context, arguments in
            guard let peerId = Self.peerId(from: arguments) else { return nil }
            return ClosureInviteLinkLoomLibrary.make(context: context, peerId: peerId)
        }
        LoomScreenRegistry.register("invite.links", bundle: .module) { context, arguments in
            guard let peerId = Self.peerId(from: arguments) else { return nil }
            let isChannel = arguments.native("isChannel", as: Bool.self) ?? arguments.state["isChannel"]?.isTruthy ?? false
            let manager = arguments.native("manager", as: InviteLinkPeerManager.self)
            return InviteLinksLoomLibrary.make(context: context, peerId: peerId, isChannel: isChannel, manager: manager)
        }
        LoomScreenRegistry.register("invitelinks.joinrequests", bundle: .module) { context, arguments in
            guard let peerId = Self.peerId(from: arguments),
                  let manager = arguments.native("manager", as: PeerInvitationImportersContext.self) else {
                return nil
            }
            let openInviteLinks = arguments.native("openInviteLinks", as: (() -> Void).self) ?? {}
            return RequestJoinMemberListLoomLibrary.make(context: context, peerId: peerId, manager: manager, openInviteLinks: openInviteLinks)
        }
    }

    private static func peerId(from arguments: LoomScreenArguments) -> PeerId? {
        arguments.native("peerId", as: PeerId.self)
            ?? arguments.state["peerId"]?.asInt.map { PeerId(Int64($0)) }
            ?? arguments.state["peerId"]?.asString.flatMap(Int64.init).map { PeerId($0) }
    }
}
