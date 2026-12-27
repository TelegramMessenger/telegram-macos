import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

extension LoomAppDataAccountBackend {
    func inactiveChannels(_ records: LoomAppDataRecords) -> AppDataSignal {
        combineLatest(engine.peers.inactiveChannelList(), hooks.visibility |> take(1)) |> deliverOnMainQueue |> map { [weak self] channels, visibility in
            let shown = channels.filter { visibility.isVisible($0.peer.id) }
            self?.shownInactiveChannels = Dictionary(shown.map { ($0.peer.id, $0.peer) }, uniquingKeysWith: { first, _ in first })
            let rows: [Value] = shown.map { row in records.namedPeer(row.peer, id: row.peer.id.toInt64(), fields: ["lastActivityDate": .integer(row.lastActivityDate)]) }
            return LoomAppDataUpdate(.list(rows), native: shown.map { $0.peer._asPeer() })
        }
    }
    func leaveChannels(_ ids: [Value], _ call: LoomCall) {
        let peers = ids.compactMap { Int64($0.text).flatMap { shownInactiveChannels[PeerId($0)] } }
        guard !peers.isEmpty else { return call.fail("failed") }
        let held = hooks.analytics(call)(), engine = self.engine
        let remove = combineLatest(peers.map { engine.peers.removePeerChat(peerId: $0.id, reportChatSpam: false) }) |> ignoreValues
        complete(call, engine.peers.ensurePeersAreLocallyAvailable(peers: peers) |> then(remove) |> afterDisposed { withExtendedLifetime(held) {} })
    }

    static func discussionPeerId(_ data: CachedPeerData?) -> PeerId? {
        guard case let .known(id)? = (data as? CachedChannelData)?.linkedDiscussionPeerId else { return nil }
        return id
    }

    private static func permanentInvitation(_ data: CachedPeerData?) -> (invite: ExportedInvitation, link: String, joined: Int32)? {
        let invite = (data as? CachedChannelData)?.exportedInvitation ?? (data as? CachedGroupData)?.exportedInvitation
        guard let invite, case let .link(link, _, _, _, _, _, _, joined, _, _, _, _, _) = invite else { return nil }
        return (invite, link, joined ?? 0)
    }

    func peerVisibility(_ id: PeerId) -> AppDataSignal {
        let peerView = engine.account.viewTracker.peerView(id, updateData: true)
        let admined: Signal<[Peer]?, NoError> = .single(nil) |> then(engine.peers.adminedPublicChannels() |> map { Optional($0.map { $0.peer._asPeer() }) })
        let importers: Signal<[Peer], NoError> = peerView
            |> map { Self.permanentInvitation($0.cachedData) }
            |> distinctUntilChanged(isEqual: { $0?.link == $1?.link })
            |> deliverOnMainQueue
            |> mapToSignal { [weak self] permanent -> Signal<[Peer], NoError> in
                guard let self, let permanent else { return .single([]) }
                let importers = self.engine.peers.peerInvitationImporters(peerId: id, subject: .invite(invite: permanent.invite, requested: false))
                return importers.state |> map { [importers] state in withExtendedLifetime(importers) { state.importers.prefix(3).compactMap(\.peer.peer) } }
            }
        let meta = engine.data.subscribe(
            EngineItem.Peer.Peer(id: engine.account.peerId),
            EngineItem.Configuration.UserLimits(isPremium: false),
            EngineItem.Configuration.UserLimits(isPremium: true),
            EngineItem.Configuration.App()
        )
        let prefix = hooks.context?.meUrlPrefix ?? "https://t.me/"
        let displayPrefix = prefix.hasPrefix("https://") ? String(prefix.dropFirst("https://".count)) : prefix
        return combineLatest(peerView, admined, importers, hooks.visibility, meta) |> map { view, admined, importers, visibility, meta in
            let (accountPeer, freeLimits, premiumLimits, appConfig) = meta
            let visibleAdmined = admined.map { (total: $0.count, visible: $0.filter { visibility.isVisible($0.id) }) }
            let nativePeers: [Peer] = (visibleAdmined?.visible ?? []) + importers
            guard let peer = peerViewMainPeer(view), peer is TelegramChannel || peer is TelegramGroup else {
                return LoomAppDataUpdate(.record(["ready": .bool(peerViewMainPeer(view) != nil), "kind": .string("none"), "usernames": .list([]), "joined": .list([])]), native: nativePeers)
            }
            let channel = peer as? TelegramChannel
            let kind: Value = switch channel?.info {
            case .broadcast?: "broadcast"
            case .group?: "supergroup"
            case nil: "group"
            }
            let link = Self.permanentInvitation(view.cachedData).map {
                Value.record(["url": .string($0.link), "joined": .integer($0.joined)])
            } ?? .null
            return LoomAppDataUpdate(.record([
                "ready": .bool(true),
                "kind": kind,
                "addressName": .optionalString(peer.addressName),
                "prefix": .string(prefix),
                "displayPrefix": .string(displayPrefix),
                "link": link,
                "joined": .list(importers.map { .peerKey($0.id) }),
                "admined": visibleAdmined.map { info in
                    .list(info.visible.map { item in
                        .record([
                            "id": .peerKey(item.id),
                            "title": .string(LoomTelegramReadHooks.peerDisplayTitle(item)),
                            "username": .optionalString(item.addressName),
                            "created": .integer((item as? TelegramChannel)?.creationDate ?? (item as? TelegramGroup)?.creationDate ?? 0),
                        ])
                    })
                } ?? .null,
                "adminedCount": visibleAdmined.map { .int($0.total) } ?? .null,
                "isPremium": .bool(accountPeer?.isPremium ?? false),
                "premiumIsBlocked": .bool(PremiumLimitConfig.isPurchaseBlocked(in: appConfig)),
                "freeLimit": .int(Int(freeLimits.maxPublicLinksCount)),
                "premiumLimit": .int(Int(premiumLimits.maxPublicLinksCount)),
                "usernames": LoomAppDataRecords.usernameItems(peer.usernames),
                "discussion": .bool(Self.discussionPeerId(view.cachedData) != nil),
                "joinToSend": .bool(channel?.flags.contains(.joinToSend) == true),
                "requestToJoin": .bool(channel?.flags.contains(.requestToJoin) == true),
                "copyProtected": .bool(peer.isCopyProtectionEnabled),
            ]), native: nativePeers)
        }
    }

    func setPeerVisibility(_ id: PeerId, _ fields: LoomRecord, _ call: LoomCall) {
        var signals: [Signal<Never, NoError>] = []
        if case let .bool(forwarding)? = fields["forwarding"] {
            signals.append(engine.peers.toggleMessageCopyProtection(peerId: id, enabled: !forwarding) |> ignoreValues)
        }
        if let joinToSend = fields["joinToSend"]?.asString {
            signals.append(engine.peers.toggleChannelJoinToSend(peerId: id, enabled: joinToSend == "members") |> `catch` { _ in .complete() })
        }
        if case let .bool(approve)? = fields["approve"] {
            signals.append(engine.peers.toggleChannelJoinRequest(peerId: id, enabled: approve) |> `catch` { _ in .complete() })
        }
        guard let address = fields["address"]?.asString else {
            return complete(call, combineLatest(signals) |> map { _ in () })
        }
        let name = address.isEmpty ? nil : address
        let target: Signal<PeerId?, ConvertGroupToSupergroupError> = id.namespace == Namespaces.Peer.CloudGroup
            ? engine.peers.convertGroupToSupergroup(peerId: id) |> map(Optional.some)
            : .single(nil)
        let update = target |> mapToSignal { [engine] upgraded -> Signal<PeerId?, ConvertGroupToSupergroupError> in
            engine.peers.updateAddressName(domain: .peer(upgraded ?? id), name: name)
                |> mapError { _ in .generic }
                |> mapToSignal { _ in .single(upgraded) }
        }
        let others = combineLatest(signals) |> then(.single([])) |> take(1) |> castError(ConvertGroupToSupergroupError.self)
        complete(call, combineLatest(update, others) |> map(\.0), value: { upgraded in
            upgraded.map { .string(String($0.toInt64())) } ?? .null
        }, error: { error in
            error == .tooManyChannels ? "tooManyChannels" : "generic"
        })
    }
}
