import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public enum InviteDetailsLoomLibrary {
    static func make(context: any AccountContextProtocol, invitation: _ExportedInvitation, peerId: PeerId, isChannel: Bool, manager: InviteLinkPeerManager, joined: PeerInvitationImportersContext, requested: PeerInvitationImportersContext) -> (libraries: LoomLibraries, images: LoomImageSource) {
        let admin = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: invitation.adminId))
        |> map { $0?._asPeer() }
        let (libraries, avatars) = data(context: context, invitation: invitation, states: combineLatest(admin, joined.state, requested.state))
        libraries.implementAction("inviteDetails.loadMore") { args, _ in
            switch args.first?.asString {
            case "requested": requested.loadMore()
            case "joined": joined.loadMore()
            default: break
            }
        }
        libraries.implementAction("inviteDetails.copy") { _, _ in
            copyToClipboard(invitation.link)
        }
        libraries.implementAction("inviteDetails.share") { _, _ in
            AppActions.perform(.inviteLinksShareLink, context, (invitation.link, context.window))
        }
        libraries.implementAction("inviteDetails.showQR") { _, _ in
            if let modal = InviteLinkQrController(context: context, link: invitation.link, isChannel: isChannel) {
                showModal(with: modal, for: context.window)
            }
        }
        libraries.implementAction("inviteDetails.edit") { [weak manager] _, _ in
            let initial = ClosureInviteLinkLoomLibrary.initialState(.edit(invitation))
            var state = ClosureInviteLinkLoomLibrary.state(initial)
            state["peerId"] = .int(Int(peerId.toInt64()))
            LoomScreens.open("invite.edit", context: context, state: state, presentation: .modal, onResult: { [weak manager] result in
                ClosureInviteLinkLoomLibrary.deliver(result, initial: initial) { updated in
                    guard let manager else { return }
                    let signal = manager.editPeerExportedInvitation(link: invitation, title: updated.editedTitle, expireDate: updated.editedExpireDate, usageLimit: updated.editedUsageLimit, requestNeeded: updated.editedRequestNeeded)
                    _ = showModalProgress(signal: signal, for: context.window).start()
                }
            })
        }
        libraries.implementAction("inviteDetails.revoke") { [weak manager] args, call in
            guard let manager, let event = args.first?.asString else { return }
            _ = showModalProgress(signal: manager.revokePeerExportedInvitation(link: invitation), for: context.window).start()
            call.send(event, [])
        }
        libraries.implementAction("inviteDetails.openProfile") { args, _ in
            guard let id = args.first?.asString.flatMap(Int64.init) else { return }
            AppActions.perform(.inviteLinksOpenPeerInfo, context, PeerId(id))
        }
        return (libraries, avatars)
    }

    #if DEBUG
    public static func preview(context: any AccountContextProtocol, invitation: _ExportedInvitation, admin: Peer?, joined: PeerInvitationImportersState, requested: PeerInvitationImportersState) -> (libraries: LoomLibraries, images: LoomImageSource) {
        let (libraries, avatars) = data(context: context, invitation: invitation, states: .single((admin, joined, requested)))
        return (libraries, avatars)
    }
    #endif

    private static func data(context: any AccountContextProtocol, invitation: _ExportedInvitation, states: Signal<(Peer?, PeerInvitationImportersState, PeerInvitationImportersState), NoError>) -> (LoomLibraries, LoomPeerAvatars) {
        let libraries = LoomLibraries([LoomTelegramLibraries.inviteDetails])
        let avatars = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        libraries.implementSource("inviteDetails.data") { _, _, update in
            let disposable = (states |> deliverOnMainQueue).start(next: { admin, joined, requested in
                let joinedPeers = joined.importers.compactMap { importer in importer.peer.peer.map { ($0, importer) } }
                let requestedPeers = requested.importers.compactMap { importer in importer.peer.peer.map { ($0, importer) } }
                avatars.update([admin].compactMap { $0 } + joinedPeers.map { $0.0 } + requestedPeers.map { $0.0 })
                update(.record([
                    "link": .string(invitation.link),
                    "revoked": .bool(invitation.isRevoked),
                    "permanent": .bool(invitation.isPermanent),
                    "expiresAt": invitation.expireDate.map { .int(Int($0)) } ?? .null,
                    "usageLimit": invitation.usageLimit.map { .int(Int($0)) } ?? .null,
                    "usedCount": invitation.count.map { .int(Int($0)) } ?? .null,
                    "admin": admin.map { adminRecord($0, date: invitation.date) } ?? .null,
                    "pricing": invitation.pricing.map { pricing in
                        .record([
                            "stars": .int(Int(pricing.amount.value)),
                            "nanos": .int(Int(pricing.amount.nanos)),
                            "usdPerStar": .double(inviteLinkStarsUSDValue),
                        ])
                    } ?? .null,
                    "joinedCount": .int(Int(joined.count)),
                    "requestedCount": .int(Int(requested.count)),
                    "joined": .list(joinedPeers.map { importerRecord($0.0, date: $0.1.date, viaFolder: $0.1.joinedViaFolderLink) }),
                    "requested": .list(requestedPeers.map { importerRecord($0.0, date: $0.1.date, viaFolder: $0.1.joinedViaFolderLink) }),
                    "moreJoined": .bool(joined.canLoadMore),
                    "moreRequested": .bool(requested.canLoadMore),
                ]))
            })
            return { disposable.dispose() }
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        libraries.implement("inviteDetails.dateTime") { args in
            guard let seconds = args.first?.asDouble else { return .null }
            let locale = appAppearance.locale
            if formatter.locale != locale { formatter.locale = locale }
            return .string(formatter.string(from: Date(timeIntervalSince1970: seconds)))
        }
        return (libraries, avatars)
    }

    private static func adminRecord(_ peer: Peer, date: Int32) -> Value {
        var fields: [String: Value] = [
            "id": .string(String(peer.id.toInt64())),
            "date": .int(Int(date)),
        ]
        if let user = peer as? TelegramUser {
            fields["user"] = .record([
                "firstName": user.firstName.map(Value.string) ?? .null,
                "lastName": user.lastName.map(Value.string) ?? .null,
                "phone": user.phone.map(Value.string) ?? .null,
                "anonymous": .bool(user.id.isAnonymousSavedMessages),
                "isBot": .bool(user.botInfo != nil),
            ])
        } else {
            fields["title"] = .string(peer.displayTitle)
        }
        return .record(fields)
    }

    private static func importerRecord(_ peer: Peer, date: Int32, viaFolder: Bool) -> Value {
        let user = peer as? TelegramUser
        let anonymous = user?.id.isAnonymousSavedMessages == true
        let hasLocalizedTitle = anonymous || (user != nil && user?.firstName == nil && user?.lastName == nil)
        return .record([
            "id": .string(String(peer.id.toInt64())),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "title": hasLocalizedTitle ? .null : .string(peer.displayTitle),
            "anonymous": .bool(anonymous),
            "date": .int(Int(date)),
            "viaFolder": .bool(viaFolder),
        ])
    }
}
