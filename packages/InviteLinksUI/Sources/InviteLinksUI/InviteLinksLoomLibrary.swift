import Cocoa
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramUtils

enum InviteLinksLoomLibrary {
    struct Creator {
        let peer: Peer
        let count: Int
    }

    struct Snapshot {
        let peer: Peer
        let admin: Peer?
        let isAdmin: Bool
        let totalCount: Int
        let permanent: _ExportedInvitation?
        let active: [_ExportedInvitation]?
        let revoked: [_ExportedInvitation]
        let creators: [Creator]
        let joined: [Peer]
        let canLoadMore: Bool

        var publicAddress: String? { isAdmin ? nil : peer.addressName }
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId, isChannel: Bool, manager suppliedManager: InviteLinkPeerManager?) -> LoomLibraries {
        let manager = suppliedManager ?? InviteLinkPeerManager(context: context, peerId: peerId)
        let libraries = LoomLibraries([LoomTelegramLibraries.inviteLinks])
        let images = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        var latest: Snapshot?
        var peerSignals = [context.account.postbox.loadedPeerWithId(peerId)]
        if let adminId = manager.adminId {
            peerSignals.append(context.account.postbox.loadedPeerWithId(adminId))
        }

        libraries.implementSource("inviteLinks.state") { _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.images = images
            }
            let states = manager.state |> deliverOnMainQueue
            let data = combineLatest(states, combineLatest(peerSignals))
            let snapshots = data |> mapToSignal { state, peers -> Signal<Snapshot, NoError> in
                let isAdmin = manager.adminId != nil
                let peer = peers[0]
                let permanent = isAdmin || peer.addressName == nil ? state.list?.first(where: \.isPermanent) : nil
                let importers: Signal<[Peer], NoError>
                if let permanent {
                    importers = manager.importer(for: permanent).joined.state
                        |> map { $0.importers.prefix(3).compactMap { $0.peer.peer } }
                } else {
                    importers = .single([])
                }
                let creators: [Creator] = (state.creators ?? []).compactMap { creator in
                    creator.peer.peer.map { Creator(peer: $0, count: Int(creator.count)) }
                }
                return importers |> map { joined in
                    Snapshot(
                        peer: peer, admin: isAdmin ? peers.last : nil, isAdmin: isAdmin, totalCount: Int(state.totalCount),
                        permanent: permanent, active: state.list?.filter { $0.link != permanent?.link },
                        revoked: state.revokedList ?? [], creators: creators, joined: joined,
                        canLoadMore: !state.activeLoaded || !state.revokedLoaded
                    )
                }
            }
            let disposable = (snapshots |> deliverOnMainQueue).start(next: { snapshot in
                latest = snapshot
                images.update(snapshot.joined + snapshot.creators.map(\.peer))
                update(record(snapshot, context: context))
            })
            return { disposable.dispose() }
        }

        func invitation(_ url: String) -> _ExportedInvitation? {
            guard let latest else { return nil }
            if latest.permanent?.link == url { return latest.permanent }
            return latest.active?.first { $0.link == url } ?? latest.revoked.first { $0.link == url }
        }

        bindPresentation(to: libraries)
        libraries.implementAction("inviteLinks.loadMore") { _, _ in
            if latest?.canLoadMore == true { manager.loadNext() }
        }
        libraries.implementAction("inviteLinks.copy") { args, _ in
            copyToClipboard(args[0].text)
        }
        libraries.implementAction("inviteLinks.share") { args, _ in
            AppActions.perform(.inviteLinksShareLink, context, (args[0].text, context.window))
        }
        libraries.implementAction("inviteLinks.showQR") { args, _ in
            if let modal = InviteLinkQrController(context: context, link: args[0].text, isChannel: isChannel) {
                showModal(with: modal, for: context.window)
            }
        }
        libraries.implementAction("inviteLinks.open") { args, call in
            guard let link = invitation(args[0].text),
                  let modal = ExportedInvitationController(invitation: link, peerId: peerId, isChannel: isChannel, accountContext: context, manager: manager, context: manager.importer(for: link)) else { return }
            let view = call.origin as? LoomView
            let row = args[1].text
            showModal(with: modal, for: context.window, morphSource: { [weak view] in view?.interactionView(id: row) })
        }
        libraries.implementAction("inviteLinks.openAdmin") { args, call in
            guard let view = call.origin as? NSView, let navigation = LoomScreenController.owner(of: view)?.navigationController,
                  let creator = latest?.creators.first(where: { String($0.peer.id.toInt64()) == args[0].text }) else { return }
            let otherManager = InviteLinkPeerManager(context: context, peerId: peerId, adminId: creator.peer.id)
            if let controller = LoomScreens.controller("invite.links", context: context, native: [
                "peerId": peerId,
                "isChannel": isChannel,
                "manager": otherManager,
            ]) {
                navigation.push(controller)
            }
        }
        libraries.implementAction("inviteLinks.create") { args, call in
            let event = args[0].text
            let view = call.origin as? LoomView
            let row = args[1].text
            let initial = ClosureInviteLinkLoomLibrary.initialState(.new)
            var state = ClosureInviteLinkLoomLibrary.state(initial)
            state["peerId"] = .int(Int(peerId.toInt64()))
            guard let modal = LoomScreens.controller("invite.edit", context: context, state: state, onResult: { [weak manager] result in
                ClosureInviteLinkLoomLibrary.deliver(result, initial: initial) { input in
                    guard let manager else { return }
                    let signal = manager.createPeerExportedInvitation(
                        title: input.title,
                        expireDate: input.date == .max ? nil : input.date + Int32(Date().timeIntervalSince1970),
                        usageLimit: input.count == .max ? nil : input.count,
                        requestNeeded: input.requestApproval,
                        pricing: input.pricing
                    )
                    _ = showModalProgress(signal: signal, for: context.window).start(next: { link in
                        if let link { call.send(event, [.string(link.link)]) }
                    })
                }
            }) as? ModalViewController else { return }
            showModal(with: modal, for: context.window, morphSource: { [weak view] in view?.interactionView(id: row) })
        }
        libraries.implementAction("inviteLinks.edit") { args, call in
            let event = args[1].text
            guard let link = invitation(args[0].text), !link.isRevoked, !link.isPermanent else { return }
            let initial = ClosureInviteLinkLoomLibrary.initialState(.edit(link))
            var state = ClosureInviteLinkLoomLibrary.state(initial)
            state["peerId"] = .int(Int(peerId.toInt64()))
            LoomScreens.open("invite.edit", context: context, state: state, presentation: .modal, onResult: { [weak manager] result in
                ClosureInviteLinkLoomLibrary.deliver(result, initial: initial) { input in
                    guard let manager else { return }
                    let signal = manager.editPeerExportedInvitation(link: link, title: input.editedTitle, expireDate: input.editedExpireDate, usageLimit: input.editedUsageLimit, requestNeeded: input.editedRequestNeeded)
                    run(signal, context: context, call: call, event: event)
                }
            })
        }
        libraries.implementAction("inviteLinks.revoke") { args, call in
            guard let link = invitation(args[0].text), !link.isRevoked, latest?.admin?.isBot != true else { return }
            run(manager.revokePeerExportedInvitation(link: link), context: context, call: call, event: args[1].text)
        }
        libraries.implementAction("inviteLinks.delete") { args, call in
            guard let link = invitation(args[0].text), link.isRevoked else { return }
            run(manager.deletePeerExportedInvitation(link: link), context: context, call: call, event: args[1].text)
        }
        libraries.implementAction("inviteLinks.deleteAll") { args, call in
            guard latest?.revoked.isEmpty == false else { return }
            run(manager.deleteAllRevokedPeerExportedInvitations(), context: context, call: call, event: args[0].text)
        }
        return libraries
    }

    static func bindPresentation(to libraries: LoomLibraries) {
        libraries.implement("inviteLinks.usage") { args in
            guard case let .record(link) = args[0], let now = args[1].asDouble else { return .string("") }
            return .string(usage(link, now: Int(now)))
        }
        libraries.implementAction("inviteLinks.navigationLabel") { args, call in
            guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) else { return }
            screen.titleText = args[0].asString
            screen.setCenterStatus(args[1].asString)
        }
    }

    private static func run<T, E>(_ signal: Signal<T, E>, context: any AccountContextProtocol, call: LoomCall, event: String) {
        _ = showModalProgress(signal: signal, for: context.window).start(completed: { call.send(event, []) })
    }

    static func record(_ snapshot: Snapshot, context: any AccountContextProtocol) -> Value {
        let primary = snapshot.permanent.map(linkRecord) ?? .null
        let publicURL = snapshot.publicAddress.map { context.meUrlPrefix + $0 }
        let publicLabel = snapshot.publicAddress.map { context.meUrlDisplayPrefix + $0 }
        return .record([
            "ready": .bool(true),
            "isAdmin": .bool(snapshot.isAdmin),
            "isChannel": .bool(snapshot.peer.isChannel),
            "peerTitle": .string(snapshot.peer.displayTitle),
            "adminTitle": snapshot.admin.map { .string($0.displayTitle) } ?? .null,
            "adminIsBot": .bool(snapshot.admin?.isBot == true),
            "totalCount": .int(snapshot.totalCount),
            "primary": primary,
            "publicURL": publicURL.map(Value.string) ?? .null,
            "publicLabel": publicLabel.map(Value.string) ?? .null,
            "active": snapshot.active.map { .list($0.map(linkRecord)) } ?? .null,
            "revoked": .list(snapshot.revoked.map(linkRecord)),
            "creators": .list(snapshot.creators.map { creator in
                .record([
                    "id": .string(String(creator.peer.id.toInt64())),
                    "avatar": .string(LoomPeerAvatars.name(creator.peer.id)),
                    "title": .string(creator.peer.displayTitle),
                    "count": .int(creator.count),
                ])
            }),
            "joined": .list(snapshot.joined.enumerated().map { index, peer in
                .record([
                    "key": .string(String(peer.id.toInt64())),
                    "image": .string(LoomPeerAvatars.contentName(peer.id, size: 38, inset: 6, clipped: index > 0)),
                ])
            }),
            "canLoadMore": .bool(snapshot.canLoadMore),
        ])
    }

    private static func linkRecord(_ link: _ExportedInvitation) -> Value {
        .record([
            "url": .string(link.link),
            "title": link.title.map(Value.string) ?? .null,
            "permanent": .bool(link.isPermanent),
            "revoked": .bool(link.isRevoked),
            "approval": .bool(link.requestApproval),
            "paid": .bool(link.pricing != nil),
            "expires": link.expireDate.map { .int(Int($0)) } ?? .null,
            "start": .int(Int(link.startDate ?? link.date)),
            "limit": link.usageLimit.map { .int(Int($0)) } ?? .null,
            "joined": link.count.map { .int(Int($0)) } ?? .null,
            "requested": link.requestedCount.map { .int(Int($0)) } ?? .null,
        ])
    }

    private static func usage(_ link: LoomRecord, now: Int) -> String {
        let count = link["joined"]?.asInt
        let limit = link["limit"]?.asInt
        let expires = link["expires"]?.asInt
        let revoked = link["revoked"]?.isTruthy == true
        let expired = expires.map { $0 < now } ?? false
        var text: String
        if revoked && (count ?? 0) == 0 {
            text = L.inviteLink.joinedRevoked
        } else {
            if let count {
                text = L.inviteLink.joinedNew(count).replacingOccurrences(of: String(count), with: count.prettyNumber)
            } else if let limit, !expired {
                text = L.inviteLink.canJoin(limit)
            } else if limit != nil {
                text = L.inviteLink.joinedRevoked
            } else {
                text = L.inviteLink.joinedNew(0)
            }
            if link["approval"]?.isTruthy == true, let requested = link["requested"]?.asInt {
                let requests = L.inviteLink.requested(requested).replacingOccurrences(of: String(requested), with: requested.prettyNumber)
                text = text.isEmpty ? requests : text + ", " + requests
            }
        }
        if revoked {
            return text + " " + L.inviteLink.stickerRevoked
        }
        if let count, let limit {
            text += " " + L.inviteLink.remaining(limit - count)
        }
        if expired {
            text += " " + L.inviteLink.stickerExpired
        } else if let expires {
            let left = expires - now
            let duration = left <= 86_400
                ? String(format: "%02d:%02d:%02d", left / 3600, left / 60 % 60, left % 60)
                : autoremoveLocalized(left, roundToCeil: true)
            text += " • " + L.inviteLink.stickerTimeLeft(duration)
        }
        return text
    }
}
