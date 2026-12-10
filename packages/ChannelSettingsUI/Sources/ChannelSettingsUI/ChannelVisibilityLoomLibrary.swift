import Cocoa
import BasicAlerts
import AppAnalytics
import HiddenChatHooks
import FeatureNavigation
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

public extension AppAction where Input == Void, Output == Void {
    static var channelVisibilityOpenPublicLinkPremium: Self { .init("channelVisibility.openPublicLinkPremium") }
}

public extension AppAction where Input == (ExportedInvitation, PeerId, Bool, AnyObject), Output == ModalViewController? {
    static var channelVisibilityMakeExportedInvitationController: Self { .init("channelVisibility.makeExportedInvitationController") }
}

public extension AppAction where Input == (AnyObject, ExportedInvitation), Output == Signal<[Peer], NoError> {
    static var channelVisibilityInvitationImporters: Self { .init("channelVisibility.invitationImporters") }
}

enum ChannelVisibilityLoomLibrary {
    struct Screen {
        let libraries: LoomLibraries
        let images: LoomPeerAvatars
        let completion: Signal<PeerId?, NoError>
    }

    struct Snapshot {
        let peer: Peer?
        let cachedData: CachedPeerData?
        let revoke: [Peer]?
        let importers: [Peer]
    }

    static func title(isChannel: Bool) -> String {
        isChannel ? L.telegram.channelVisibilityControllerChannel : L.telegram.channelVisibilityControllerGroup
    }

    static func analytics(isNew: Bool, isChannel: Bool) -> (screen: String, peer: AnalyticsValues.PeerType?) {
        (isNew ? AnalyticsScreen.createChannelVisibility.rawValue : AnalyticsScreen.peerInfoVisibility.rawValue, isNew ? nil : (isChannel ? .channel : .group))
    }

    private final class Session {
        let flow: AnalyticsFlow<AnalyticsFlows.PeerInfoVisibility>
        let completion = Promise<PeerId?>()
        let check = MetaDisposable()
        let revokePeer = MetaDisposable()
        let save = MetaDisposable()
        let actions = DisposableSet()
        var peer: Peer?
        var link: ExportedInvitation?

        init(engine: TelegramEngine, isNew: Bool) {
            flow = AnalyticsFlow(engine: engine)
            flow.set(entry: isNew ? .create : .edit)
        }

        deinit {
            flow.finish(.abandoned)
            check.dispose()
            revokePeer.dispose()
            save.dispose()
            actions.dispose()
        }
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId, isChannel: Bool, isNew: Bool, linksManager: AnyObject?) -> Screen {
        let libraries = LoomLibraries([LoomTelegramLibraries.channelVisibility])
        let images = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let session = Session(engine: context.engine, isNew: isNew)
        let flow = session.flow

        libraries.implementSource("channelVisibility.state") { _, _, update in
            let disposable = (snapshots(context: context, peerId: peerId, manager: linksManager) |> deliverOnMainQueue).start(next: { snapshot in
                if let peer = snapshot.peer {
                    flow.setIfAbsent(peerType: peer.isChannel ? .channel : .group)
                    flow.setIfAbsent(initial: peer.addressName?.isEmpty == false ? .public : .private)
                }
                session.peer = snapshot.peer
                session.link = exportedInvitation(snapshot.cachedData)
                images.update((snapshot.revoke ?? []) + snapshot.importers)
                update(record(snapshot, context: context, isNew: isNew, canOpenLink: linksManager != nil))
            })
            return { disposable.dispose() }
        }

        libraries.implementSource("channelVisibility.check") { args, _, update in
            guard let name = args.first?.asString, !name.isEmpty, name != session.peer?.addressName else {
                update(.null)
                return {}
            }
            flow.step(.editUsername)
            let disposable = (context.engine.peers.validateAddressNameInteractive(domain: .peer(peerId), name: name) |> deliverOnMainQueue).start(next: { status in
                if let step = usernameCheckStep(status) {
                    flow.step(step)
                }
                update(validation(status, name: name))
            })
            return { disposable.dispose() }
        }

        libraries.implementAction("channelVisibility.step") { args, _ in
            if let step = AnalyticsFlows.PeerInfoVisibility.Step(rawValue: args[0].text) {
                flow.step(step)
            }
        }

        libraries.implementAction("channelVisibility.copy") { args, _ in
            flow.step(.copyLink)
            copyToClipboard(args[0].text)
        }

        libraries.implementAction("channelVisibility.share") { args, _ in
            flow.step(.shareLink)
            AppActions.perform(.featureShareLink, context, (context.window, args[0].text))
        }

        libraries.implementAction("channelVisibility.revokeLink") { _, _ in
            flow.step(.revokeLink)
            session.actions.add(showModalProgress(signal: context.engine.peers.revokePersistentPeerExportedInvitation(peerId: peerId), for: context.window).start())
        }

        libraries.implementAction("channelVisibility.manageLinks") { _, call in
            flow.step(.manageLinks)
            var native: [String: Any] = ["peerId": peerId, "isChannel": isChannel]
            if let linksManager {
                native["manager"] = linksManager
            }
            guard let view = call.origin as? NSView, let navigation = LoomScreenController.owner(of: view)?.navigationController,
                  let controller = LoomScreens.controller("invite.links", context: context, native: native) else { return }
            navigation.push(controller)
        }

        libraries.implementAction("channelVisibility.openLink") { args, call in
            guard let manager = linksManager, let invitation = session.link,
                  let modal = AppActions.perform(.channelVisibilityMakeExportedInvitationController, context, (invitation, peerId, isChannel, manager)) ?? nil else { return }
            let view = call.origin as? LoomView
            let row = args[0].text
            showModal(with: modal, for: context.window, morphSource: { [weak view] in view?.interactionView(id: row) })
        }

        libraries.implementAction("channelVisibility.revokePeer") { args, call in
            let event = args[0].text
            guard let id = Int64(args[1].text) else {
                call.send(event, [.bool(false)])
                return
            }
            session.revokePeer.set((context.engine.peers.updateAddressName(domain: .peer(PeerId(id)), name: nil) |> deliverOnMainQueue).start(error: { _ in
                call.send(event, [.bool(false)])
            }, completed: {
                flow.step(.revokeOtherPublicLink)
                call.send(event, [.bool(true)])
            }))
        }

        libraries.implementAction("channelVisibility.setActive") { args, _ in
            guard let name = args[0].asString else { return }
            flow.step(.toggleExtraUsername)
            session.actions.add(context.engine.peers.toggleAddressNameActive(domain: .peer(peerId), name: name, active: args[1].isTruthy).start())
        }

        libraries.implementAction("channelVisibility.reorder") { args, _ in
            guard case let .list(values)? = args.first else { return }
            let current = session.peer?.usernames ?? []
            let byName = Dictionary(current.map { ($0.username, $0) }, uniquingKeysWith: { first, _ in first })
            let names = values.compactMap { $0.asString }.compactMap { byName[$0] }
            guard names.count == current.count else { return }
            flow.step(.reorderUsernames)
            session.actions.add(context.engine.peers.reorderAddressNames(domain: .peer(peerId), names: names).start())
        }

        libraries.implementAction("channelVisibility.fragment") { args, _ in
            let link = "fragment.com/username/\(args[0].text)"
            AppActions.perform(.channelSettingsExecuteInAppLink, context, link)
        }

        libraries.implementAction("channelVisibility.premium") { _, _ in
            guard !context.premiumIsBlocked else { return }
            AppActions.perform(.channelVisibilityOpenPublicLinkPremium, context)
        }

        libraries.implementAction("channelVisibility.save") { args, call in
            guard let peer = session.peer else { return }
            let request = SaveRequest(
                selected: args[1].asString,
                username: args[2].asString,
                forwarding: args[3] == .null ? nil : args[3].isTruthy,
                joinToSend: args[4].asString,
                approve: args[5] == .null ? nil : args[5].isTruthy
            )
            save(request, peer: peer, peerId: peerId, context: context, session: session, failed: { call.send(args[0].text, []) })
        }

        return Screen(libraries: libraries, images: images, completion: session.completion.get())
    }

    struct SaveRequest {
        let selected: String?
        let username: String?
        let forwarding: Bool?
        let joinToSend: String?
        let approve: Bool?
    }

    static func updatedAddressName(_ request: SaveRequest, peer: Peer) -> String? {
        if let peer = peer as? TelegramChannel {
            let isPublic: Bool
            if let selected = request.selected {
                isPublic = selected == "public"
            } else {
                isPublic = peer.addressName?.isEmpty == false
            }
            let current = isPublic ? (request.username ?? peer.addressName ?? "") : ""
            if !current.isEmpty {
                return current != peer.addressName ? current : nil
            } else {
                return peer.addressName != nil ? "" : nil
            }
        } else if peer is TelegramGroup {
            let current = request.username ?? ""
            return current.isEmpty ? nil : current
        } else {
            return nil
        }
    }

    private static func save(_ request: SaveRequest, peer: Peer, peerId: PeerId, context: any AccountContextProtocol, session: Session, failed: @escaping () -> Void) {
        let flow = session.flow
        var signals: [Signal<Never, NoError>] = []
        if let forwarding = request.forwarding {
            signals.append(context.engine.peers.toggleMessageCopyProtection(peerId: peerId, enabled: !forwarding) |> ignoreValues)
        }
        if let joinToSend = request.joinToSend {
            signals.append(context.engine.peers.toggleChannelJoinToSend(peerId: peerId, enabled: joinToSend == "members") |> `catch` { _ in .complete() })
        }
        if let approve = request.approve {
            signals.append(context.engine.peers.toggleChannelJoinRequest(peerId: peerId, enabled: approve) |> `catch` { _ in .complete() })
        }

        guard let updated = updatedAddressName(request, peer: peer) else {
            session.save.set((combineLatest(signals) |> deliverOnMainQueue).start(completed: {
                flow.set(result: peer.addressName?.isEmpty == false ? .public : .private)
                flow.finish(.success)
                session.completion.set(.single(nil))
            }))
            return
        }

        let confirm: Signal<Void, UpdateAddressNameError>
        if updated.isEmpty, let address = peer.addressName {
            let text = peer.isChannel ? L.channelVisibility.confirmMakePrivateChannel(address) : L.channelVisibility.confirmMakePrivateGroup(address)
            confirm = verifyAlertSignal(for: context.window, information: text) |> filter { $0 == .basic } |> take(1) |> map { _ in } |> castError(UpdateAddressNameError.self)
        } else {
            confirm = .single(Void())
        }

        let name = updated.isEmpty ? nil : updated
        let signal: Signal<PeerId?, ConvertGroupToSupergroupError>
        if peer.isGroup {
            signal = context.engine.peers.convertGroupToSupergroup(peerId: peerId)
                |> mapToSignal { upgradedPeerId -> Signal<PeerId?, ConvertGroupToSupergroupError> in
                    return confirm
                        |> mapToSignal { showModalProgress(signal: context.engine.peers.updateAddressName(domain: .peer(upgradedPeerId), name: name), for: context.window) }
                        |> mapError { _ in ConvertGroupToSupergroupError.generic }
                        |> mapToSignal { _ in .single(Optional(upgradedPeerId)) }
                }
                |> deliverOnMainQueue
        } else {
            signal = confirm
                |> mapToSignal { showModalProgress(signal: context.engine.peers.updateAddressName(domain: .peer(peerId), name: name), for: context.window) }
                |> mapToSignal { _ in .single(nil) }
                |> mapError { _ in ConvertGroupToSupergroupError.generic }
        }

        let others = combineLatest(signals)
            |> then(.single([]))
            |> take(1)
            |> castError(ConvertGroupToSupergroupError.self)
            |> deliverOnMainQueue

        session.save.set(combineLatest(signal, others).start(next: { updatedPeerId, _ in
            flow.set(result: updated.isEmpty ? .private : .public)
            flow.finish(.success)
            session.completion.set(.single(updatedPeerId))
        }, error: { error in
            switch error {
            case .tooManyChannels:
                flow.step(.saveFailedLimit)
                AppActions.perform(.featureShowInactiveChannels, context, (.upgrade, nil))
            case .generic:
                flow.step(.saveFailed)
                alert(for: context.window, info: L.unscoped.unknownError)
            }
            failed()
        }))
    }

    private static func snapshots(context: any AccountContextProtocol, peerId: PeerId, manager: AnyObject?) -> Signal<Snapshot, NoError> {
        let peerView = context.account.viewTracker.peerView(peerId, updateData: true)
        let admined: Signal<[Peer]?, NoError> = .single(nil) |> then(context.engine.peers.adminedPublicChannels() |> map { Optional($0.map { $0.peer._asPeer() }) })
        let importers: Signal<[Peer], NoError> = peerView
            |> map { exportedInvitation($0.cachedData) }
            |> distinctUntilChanged(isEqual: { $0.flatMap(invitationLinkInfo)?.link == $1.flatMap(invitationLinkInfo)?.link })
            |> deliverOnMainQueue
            |> mapToSignal { [weak manager] permanent -> Signal<[Peer], NoError> in
                guard let permanent, let manager, AppActions.perform(.channelSettingsEnableBetaFeatures, context) ?? false else {
                    return .single([])
                }
                return AppActions.perform(.channelVisibilityInvitationImporters, context, (manager, permanent)) ?? .single([])
            }
        return combineLatest(peerView, admined, importers, FeatureHiddenChatsHooks.context(for: context.account).visibility)
            |> map { view, admined, importers, visibility in
                let peer = peerViewMainPeer(view)
                let revoke = admined.map { channels -> [Peer] in
                    let limits = context.premiumLimits
                    let hasCollectibleUsernames = peer?.usernames.contains(where: { !$0.flags.contains(.isEditable) }) == true
                    if channels.count < limits.channels_public_limit_default || (context.isPremium && channels.count < limits.channels_public_limit_premium) || hasCollectibleUsernames {
                        return []
                    }
                    return channels.filter { visibility.isVisible($0.id) }
                }
                return Snapshot(peer: peer, cachedData: view.cachedData, revoke: revoke, importers: importers)
            }
    }

    static func exportedInvitation(_ cachedData: CachedPeerData?) -> ExportedInvitation? {
        let raw = (cachedData as? CachedChannelData)?.exportedInvitation ?? (cachedData as? CachedGroupData)?.exportedInvitation
        guard let raw, invitationLinkInfo(raw) != nil else { return nil }
        return raw
    }

    private static func invitationLinkInfo(_ invitation: ExportedInvitation) -> (link: String, count: Int32?)? {
        switch invitation {
        case let .link(link, _, _, _, _, _, _, count, _, _, _, _, _):
            return (link, count)
        case .publicJoinRequest:
            return nil
        }
    }

    private static func usernameCheckStep(_ status: AddressNameValidationStatus) -> AnalyticsFlows.PeerInfoVisibility.Step? {
        switch status {
        case .checking:
            return nil
        case .invalidFormat:
            return .usernameInvalid
        case let .availability(availability):
            switch availability {
            case .available:
                return .usernameAvailable
            case .purchaseAvailable:
                return .usernamePurchaseAvailable
            case .taken:
                return .usernameTaken
            case .invalid:
                return .usernameInvalid
            }
        }
    }

    static func validation(_ status: AddressNameValidationStatus, name: String) -> Value {
        let code: String
        var format = ""
        var color = "text"
        switch status {
        case .checking:
            code = "checking"
        case let .invalidFormat(error):
            code = "invalid"
            switch error {
            case .startsWithUnderscore: format = "underscoreStart"
            case .endsWithUnderscore: format = "underscoreEnd"
            case .startsWithDigit: format = "digitStart"
            case .invalidCharacters: format = "invalidCharacters"
            case .tooShort: format = "tooShort"
            }
            color = "red"
        case let .availability(availability):
            switch availability {
            case .available:
                code = "available"
                color = "accent"
            case .purchaseAvailable:
                code = "purchaseAvailable"
                color = "secondary"
            case .taken:
                code = "taken"
                color = "red"
            case .invalid:
                code = "invalid"
                color = "red"
            }
        }
        return .record(["name": .string(name), "status": .string(code), "format": .string(format), "color": .string(color)])
    }

    static func sortedRevoke(_ peers: [Peer]) -> [Peer] {
        peers.sorted { lhs, rhs in
            creationDate(lhs) > creationDate(rhs)
        }
    }

    private static func creationDate(_ peer: Peer) -> Int32 {
        if let channel = peer as? TelegramChannel { return channel.creationDate }
        if let group = peer as? TelegramGroup { return group.creationDate }
        return 0
    }

    static func record(_ snapshot: Snapshot, context: any AccountContextProtocol, isNew: Bool, canOpenLink: Bool) -> Value {
        guard let peer = snapshot.peer, peer is TelegramChannel || peer is TelegramGroup else {
            return .record(["ready": .bool(snapshot.peer != nil), "kind": .string("none"), "usernames": .list([]), "joined": .list([])])
        }
        let channel = peer as? TelegramChannel
        let isGroup: Bool
        if let channel, case .broadcast = channel.info {
            isGroup = false
        } else {
            isGroup = true
        }
        var discussion = false
        if let cachedData = snapshot.cachedData as? CachedChannelData, case let .known(linked) = cachedData.linkedDiscussionPeerId, linked != nil {
            discussion = true
        }
        let copyProtected: Bool
        if let group = peer as? TelegramGroup {
            copyProtected = group.flags.contains(.copyProtectionEnabled)
        } else {
            copyProtected = channel?.flags.contains(.copyProtectionEnabled) == true
        }
        let link = exportedInvitation(snapshot.cachedData).flatMap(invitationLinkInfo).map { invitation -> Value in
            .record([
                "url": .string(invitation.link),
                "label": .string(invitation.link.replacingOccurrences(of: "https://", with: "")),
                "joined": .int(Int(invitation.count ?? 0)),
            ])
        } ?? .null
        let limits = context.premiumLimits
        let free = snapshot.revoke?.count ?? Int(limits.channels_public_limit_default)
        let premium = Int(limits.channels_public_limit_premium)
        let fields: [String: Value] = [
            "ready": .bool(true),
            "kind": .string(channel != nil ? "channel" : "group"),
            "isGroup": .bool(isGroup),
            "broadcast": .bool(peer.isChannel),
            "supergroup": .bool(channel?.isSupergroup == true),
            "addressName": peer.addressName.map(Value.string) ?? .null,
            "prefix": .string(context.meUrlPrefix),
            "isNew": .bool(isNew),
            "link": link,
            "joined": .list(snapshot.importers.map { .string(LoomPeerAvatars.name($0.id)) }),
            "canOpenLink": .bool(canOpenLink),
            "revoke": snapshot.revoke.map { peers in
                .list(sortedRevoke(peers).map { peer in
                    .record([
                        "id": .string(String(peer.id.toInt64())),
                        "avatar": .string(LoomPeerAvatars.name(peer.id)),
                        "title": .string(peer.displayTitle),
                        "status": .string(context.meUrlDisplayPrefix + (peer.addressName ?? "unknown")),
                    ])
                })
            } ?? .null,
            "limit": .record([
                "show": .bool(!context.isPremium && !context.premiumIsBlocked),
                "free": .string("\(free)"),
                "premium": .string("\(premium)"),
                "ratio": .double(premium > 0 ? min(1, max(0, Double(free) / Double(premium))) : 0.5),
            ]),
            "usernames": .list(peer.usernames.map { item in
                .record([
                    "id": .string(item.username),
                    "username": .string(item.username),
                    "active": .bool(item.flags.contains(.isActive)),
                    "editable": .bool(item.flags.contains(.isEditable)),
                ])
            }),
            "discussion": .bool(discussion),
            "joinToSend": .bool(channel?.flags.contains(.joinToSend) == true),
            "requestToJoin": .bool(channel?.flags.contains(.requestToJoin) == true),
            "copyProtected": .bool(copyProtected),
        ]
        return .record(fields)
    }
}
