import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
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
    func leaveChannels(_ requestWrite: LoomWriteRequest, _ call: LoomCall) {
        guard case .leaveChannels(let inputIds) = requestWrite.fields else { return }
        let peers = (inputIds).compactMap { Int64($0.text).flatMap { shownInactiveChannels[PeerId($0)] } }
        guard !peers.isEmpty else { return call.fail("failed") }
        let held = hooks.analytics(call)(), engine = self.engine
        let remove = combineLatest(peers.map { engine.peers.removePeerChat(peerId: $0.id, reportChatSpam: false) }) |> ignoreValues
        complete(call, engine.peers.ensurePeersAreLocallyAvailable(peers: peers) |> then(remove) |> afterDisposed { withExtendedLifetime(held) {} })
    }

    private static func permanentInvitation(_ cachedData: CachedPeerData?) -> ExportedInvitation? {
        let raw = (cachedData as? CachedChannelData)?.exportedInvitation ?? (cachedData as? CachedGroupData)?.exportedInvitation
        guard let raw, invitationLinkInfo(raw) != nil else { return nil }
        return raw
    }

    private static func invitationLinkInfo(_ invitation: ExportedInvitation) -> (link: String, count: Int32?)? {
        switch invitation {
        case let .link(link, _, _, _, _, _, _, count, _, _, _, _, _): return (link, count)
        case .publicJoinRequest: return nil
        }
    }

    private static func creationDate(_ peer: Peer) -> Int {
        if let channel = peer as? TelegramChannel { return Int(channel.creationDate) }
        if let group = peer as? TelegramGroup { return Int(group.creationDate) }
        return 0
    }

    func peerVisibility(_ id: PeerId) -> AppDataSignal {
        let peerView = engine.account.viewTracker.peerView(id, updateData: true)
        let admined: Signal<[Peer]?, NoError> = .single(nil) |> then(engine.peers.adminedPublicChannels() |> map { Optional($0.map { $0.peer._asPeer() }) })
        let importers: Signal<[Peer], NoError> = peerView
            |> map { Self.permanentInvitation($0.cachedData) }
            |> distinctUntilChanged(isEqual: { $0.flatMap(Self.invitationLinkInfo)?.link == $1.flatMap(Self.invitationLinkInfo)?.link })
            |> deliverOnMainQueue
            |> mapToSignal { [weak self] permanent -> Signal<[Peer], NoError> in
                guard let self, let permanent else { return .single([]) }
                let importers = self.engine.peers.peerInvitationImporters(peerId: id, subject: .invite(invite: permanent, requested: false))
                return importers.state |> map { [importers] state in withExtendedLifetime(importers) { state.importers.prefix(3).compactMap(\.peer.peer) } }
            }
        let meta = engine.data.subscribe(
            TelegramEngine.EngineData.Item.Peer.Peer(id: engine.account.peerId),
            TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: false),
            TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: true),
            TelegramEngine.EngineData.Item.Configuration.App()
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
            let kind: String
            if let channel {
                if case .broadcast = channel.info { kind = "broadcast" } else { kind = "supergroup" }
            } else {
                kind = "group"
            }
            var discussion = false
            if let cachedData = view.cachedData as? CachedChannelData, case let .known(linked) = cachedData.linkedDiscussionPeerId, linked != nil {
                discussion = true
            }
            let copyProtected = peer.isCopyProtectionEnabled
            let link = Self.permanentInvitation(view.cachedData).flatMap(Self.invitationLinkInfo).map {
                Value.record(["url": .string($0.link), "joined": .int(Int($0.count ?? 0))])
            } ?? .null
            let premiumBlocked: Bool
            if case let .dictionary(values)? = appConfig.data, case let .bool(blocked)? = values["premium_purchase_blocked"] {
                premiumBlocked = blocked
            } else {
                premiumBlocked = true
            }
            let record: Value = .record([
                "ready": .bool(true),
                "kind": .string(kind),
                "addressName": peer.addressName.map(Value.string) ?? .null,
                "prefix": .string(prefix),
                "displayPrefix": .string(displayPrefix),
                "link": link,
                "joined": .list(importers.map { .string(String($0.id.toInt64())) }),
                "admined": visibleAdmined.map { info in
                    .list(info.visible.map { item in
                        .record([
                            "id": .string(String(item.id.toInt64())),
                            "title": .string(LoomTelegramReadHooks.peerDisplayTitle(item)),
                            "username": item.addressName.map(Value.string) ?? .null,
                            "created": .int(Self.creationDate(item)),
                        ])
                    })
                } ?? .null,
                "adminedCount": visibleAdmined.map { .int($0.total) } ?? .null,
                "isPremium": .bool(accountPeer?.isPremium ?? false),
                "premiumIsBlocked": .bool(premiumBlocked),
                "freeLimit": .int(Int(freeLimits.maxPublicLinksCount)),
                "premiumLimit": .int(Int(premiumLimits.maxPublicLinksCount)),
                "usernames": .list(peer.usernames.map { item in
                    .record([
                        "username": .string(item.username),
                        "active": .bool(item.flags.contains(.isActive)),
                        "editable": .bool(item.flags.contains(.isEditable)),
                    ])
                }),
                "discussion": .bool(discussion),
                "joinToSend": .bool(channel?.flags.contains(.joinToSend) == true),
                "requestToJoin": .bool(channel?.flags.contains(.requestToJoin) == true),
                "copyProtected": .bool(copyProtected),
            ])
            return LoomAppDataUpdate(record, native: nativePeers)
        }
    }

    func setPeerVisibility(_ id: PeerId, _ value: Value, _ call: LoomCall) {
        guard case let .record(fields) = value else { return call.fail("generic") }
        let address = fields["address"]?.asString
        let forwarding: Bool? = { if case let .bool(flag)? = fields["forwarding"] { return flag }; return nil }()
        let joinToSend = fields["joinToSend"]?.asString
        let approve: Bool? = { if case let .bool(flag)? = fields["approve"] { return flag }; return nil }()
        var signals: [Signal<Never, NoError>] = []
        if let forwarding {
            signals.append(engine.peers.toggleMessageCopyProtection(peerId: id, enabled: !forwarding) |> ignoreValues)
        }
        if let joinToSend {
            signals.append(engine.peers.toggleChannelJoinToSend(peerId: id, enabled: joinToSend == "members") |> `catch` { _ in .complete() })
        }
        if let approve {
            signals.append(engine.peers.toggleChannelJoinRequest(peerId: id, enabled: approve) |> `catch` { _ in .complete() })
        }
        guard let address else {
            complete(call, combineLatest(signals) |> map { _ in () })
            return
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
