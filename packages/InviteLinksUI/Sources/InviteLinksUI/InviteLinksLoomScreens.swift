import InputDataUI
import Postbox
import TelegramContext
import TelegramCore

public enum InviteLinksLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("invite.qr", bundle: .module)
        LoomScreenRegistry.registerScreen("invite.requestJoin", bundle: .module, requiresAccount: true) { _, arguments in
            guard let invite = arguments.native("invite", as: ExternalJoiningChatState.Invite.self) else { return nil }
            return InviteJoinScreens.configuration(arguments, invite: invite, title: invite.title, state: InviteJoinScreens.request(invite))
        }
        LoomScreenRegistry.registerScreen("invite.joinPreview", bundle: .module, requiresAccount: true) { _, arguments in
            guard let invite = arguments.native("invite", as: ExternalJoiningChatState.Invite.self) else { return nil }
            return InviteJoinScreens.configuration(arguments, invite: invite, title: " ", state: ["preview": InviteJoinScreens.preview(invite)])
        }
        LoomScreenRegistry.registerScreen("invite.privacyLimited", bundle: .module, requiresAccount: true) { _, arguments in
            guard let peerId = Self.peerId(from: arguments) else { return nil }
            let forbidden = arguments.native("forbidden", as: [TelegramForbiddenInvitePeer].self) ?? []
            return LoomScreenConfiguration(state: [
                "peerId": .string(String(peerId.toInt64())),
                "ids": .list((arguments.native("ids", as: [PeerId].self) ?? []).map { .string(String($0.toInt64())) }),
                "forbidden": .list(forbidden.map { ["id": .string(String($0.peer.id.toInt64())), "canInviteWithPremium": .bool($0.canInviteWithPremium), "premiumRequiredToContact": .bool($0.premiumRequiredToContact)] }),
            ])
        }
        LoomScreenRegistry.register("invite.edit", bundle: .module)
        LoomScreenRegistry.register("invite.details", bundle: .module)
        LoomScreenRegistry.registerScreen("invite.links", bundle: .module, requiresAccount: true) { _, arguments in
            guard let peerId = Self.peerId(from: arguments) else { return nil }
            let isChannel = arguments.native("isChannel", as: Bool.self) ?? arguments.state["isChannel"]?.isTruthy ?? false
            return LoomScreenConfiguration(state: ["peerId": .string(String(peerId.toInt64())), "isChannel": .bool(isChannel)])
        }
        LoomScreenRegistry.registerScreen("invitelinks.joinrequests", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.account as? any AccountContextProtocol, let peerId = Self.peerId(from: arguments) else { return nil }
            if let manager = arguments.native("manager", as: PeerInvitationImportersContext.self) {
                InviteLinkShares.share(manager, account: context.account.id, peerId: peerId)
            }
            let openInviteLinks = arguments.native("openInviteLinks", as: (() -> Void).self)
            return LoomScreenConfiguration(state: ["peerId": .string(String(peerId.toInt64()))], onResult: { if $0.asString == "inviteLinks" { openInviteLinks?() } })
        }
    }

    private static func peerId(from arguments: LoomScreenArguments) -> PeerId? {
        arguments.native("peerId", as: PeerId.self)
            ?? arguments.state["peerId"]?.asInt.map { PeerId(Int64($0)) }
            ?? arguments.state["peerId"]?.asString.flatMap(Int64.init).map { PeerId($0) }
    }
}
