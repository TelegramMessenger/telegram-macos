import AppAnalytics
import InputDataUI
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

final class ChannelVisibilitySession: LoomBoundLibrary, LoomPageBackend {
    let flow: AnalyticsFlow<AnalyticsFlows.PeerInfoVisibility>
    private let context: any AccountContextProtocol, peer: AnalyticsValues.PeerType?
    private weak var page: LoomScreenController?

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        self.context = context
        let isNew = arguments.state["isNew"] == true
        peer = isNew ? nil : arguments.state["isChannel"] == true ? .channel : .group
        flow = AnalyticsFlow(engine: context.engine)
        flow.set(entry: isNew ? .create : .edit)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.libraries = LoomTelegramLibraries.requests { [weak self] command, args, call in
            if command == "revokeLink", let self, let id = args.first.flatMap({ Int64($0.text) }) { return call.complete(self.context.engine.peers.revokePersistentPeerExportedInvitation(peerId: PeerId(id))) }
            self?.handle(command, args: args)
            call.reply(.null)
        }
    }

    func attach(_ screen: LoomScreenController) {
        page = screen
        screen.analyticsPeer = peer
    }

    deinit { flow.finish(.abandoned) }

    private static func link(_ data: CachedPeerData?) -> (invitation: ExportedInvitation, url: String, joined: Int32)? {
        guard let invitation = (data as? CachedChannelData)?.exportedInvitation ?? (data as? CachedGroupData)?.exportedInvitation,
              case let .link(url, _, _, _, _, _, _, joined, _, _, _, _, _) = invitation else { return nil }
        return (invitation, url, joined ?? 0)
    }

    func observe(_ read: LoomReadRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case let .visibility(key) = read.fields, let id = backend.peerId(key) else { return nil }
        let engine = backend.engine, prefix = context.meUrlPrefix, view = engine.account.viewTracker.peerView(id, updateData: true)
        let admined: Signal<[Peer]?, NoError> = .single(nil) |> then(engine.peers.adminedPublicChannels() |> map { $0.map { $0.peer._asPeer() } })
        let joined = view |> map { Self.link($0.cachedData)?.invitation } |> distinctUntilChanged(isEqual: { $0?.link == $1?.link }) |> deliverOnMainQueue |> mapToSignal { invitation -> Signal<[Peer], NoError> in
            guard let invitation else { return .single([]) }
            let importers = engine.peers.peerInvitationImporters(peerId: id, subject: .invite(invite: invitation, requested: false))
            return importers.state |> map { state in withExtendedLifetime(importers) { state.importers.prefix(3).compactMap(\.peer.peer) } }
        }
        let account = engine.data.subscribe(EngineItem.Peer.Peer(id: engine.account.peerId), EngineItem.Configuration.UserLimits(isPremium: false), EngineItem.Configuration.UserLimits(isPremium: true), EngineItem.Configuration.App())
        let updates = combineLatest(view, admined, joined, account, backend.hooks.visibility) |> map { view, admined, joined, account, visibility -> LoomAppDataUpdate in
            let shown = admined?.filter { visibility.isVisible($0.id) }, native = (shown ?? []) + joined, main = peerViewMainPeer(view), channel = main as? TelegramChannel
            guard let peer = channel ?? (main as? TelegramGroup) as Peer? else { return LoomAppDataUpdate(["ready": .bool(main != nil), "kind": "none", "usernames": [], "joined": []], native: native) }
            return LoomAppDataUpdate([
                "ready": true, "kind": channel == nil ? "group" : channel?.isChannel == true ? "broadcast" : "supergroup", "addressName": .optionalString(peer.addressName),
                "prefix": .string(prefix), "displayPrefix": .string(prefix.hasPrefix("https://") ? String(prefix.dropFirst(8)) : prefix),
                "link": Self.link(view.cachedData).map { ["url": .string($0.url), "joined": .integer($0.joined)] } ?? .null, "joined": .list(joined.map { .peerKey($0.id) }),
                "admined": shown.map { .list($0.map { ["id": .peerKey($0.id), "title": .string($0.displayTitle), "username": .optionalString($0.addressName),
                                                       "created": .integer(($0 as? TelegramChannel)?.creationDate ?? ($0 as? TelegramGroup)?.creationDate ?? 0)] }) } ?? .null,
                "adminedCount": .optionalInt(admined?.count), "isPremium": .bool(account.0?.isPremium == true), "premiumIsBlocked": .bool(PremiumLimitConfig.isPurchaseBlocked(in: account.3)),
                "freeLimit": .integer(account.1.maxPublicLinksCount), "premiumLimit": .integer(account.2.maxPublicLinksCount),
                "usernames": .list(peer.usernames.map { ["username": .string($0.username), "active": .bool($0.flags.contains(.isActive)), "editable": .bool($0.flags.contains(.isEditable))] }),
                "discussion": .bool((view.cachedData as? CachedChannelData)?.linkedDiscussionPeerId.peerId != nil), "joinToSend": .bool(channel?.flags.contains(.joinToSend) == true),
                "requestToJoin": .bool(channel?.flags.contains(.requestToJoin) == true), "copyProtected": .bool(peer.isCopyProtectionEnabled),
            ], native: native)
        }
        return (backend.visible(id, updates) |> deliverOnMainQueue).start(next: emit).dispose
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .setVisibility(key, fields) = write.fields, let id = backend.peerId(key) else { return false }
        let peers = backend.engine.peers
        var changes: [Signal<Never, ConvertGroupToSupergroupError>] = []
        if case let .bool(on)? = fields["forwarding"] { changes.append(peers.toggleMessageCopyProtection(peerId: id, enabled: !on) |> ignoreValues |> castError(ConvertGroupToSupergroupError.self)) }
        if let who = fields["joinToSend"]?.asString { changes.append(peers.toggleChannelJoinToSend(peerId: id, enabled: who == "members") |> mapError { _ in .generic }) }
        if case let .bool(on)? = fields["approve"] { changes.append(peers.toggleChannelJoinRequest(peerId: id, enabled: on) |> mapError { _ in .generic }) }
        let others = combineLatest(changes) |> then(.single([])) |> take(1), address = fields["address"]?.asString
        let upgrade: Signal<PeerId?, ConvertGroupToSupergroupError> = address != nil && id.namespace == Namespaces.Peer.CloudGroup ? peers.convertGroupToSupergroup(peerId: id) |> map(Optional.some) : .single(nil)
        let rename = upgrade |> mapToSignal { upgraded -> Signal<PeerId?, ConvertGroupToSupergroupError> in
            guard let address else { return .single(nil) }
            return peers.updateAddressName(domain: .peer(upgraded ?? id), name: address.isEmpty ? nil : address) |> mapError { _ in .generic } |> map { _ in upgraded }
        }
        backend.whenVisible(id, otherwise: { call.fail("hidden") }) {
            backend.complete(call, combineLatest(rename, others), value: { .optionalString($0.0.map { String($0.toInt64()) }) }, error: { $0 == .tooManyChannels ? "tooManyChannels" : "generic" })
        }
        return true
    }

    private func handle(_ command: String, args: [Value]) {
        switch command {
        case "seed":
            guard args.count == 2 else { return }
            flow.setValueIfAbsent(.peerType, (args[0].text == "broadcast" ? AnalyticsValues.PeerType.channel : .group).json)
            flow.setValueIfAbsent(.initial, (args[1].text.isEmpty ? AnalyticsFlows.PeerInfoVisibility.Initial.private : .public).json)
        case "step":
            if let raw = args.first?.asString, let step = AnalyticsFlows.PeerInfoVisibility.Step(rawValue: raw) { flow.step(step) }
        case "saved":
            guard args.count == 2 else { return }
            flow.set(result: args[1].text == "public" ? .public : .private)
            flow.finish(.success)
            page?.onResult?(args[0])
        default:
            break
        }
    }
}
