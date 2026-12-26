import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountHooks {
    public typealias SharedFolder = (peers: [PeerId], slug: String?, updates: ChatFolderUpdates?, filter: ChatListFilter?, managesLinks: Bool,
                                     links: Signal<[ExportedChatFolderLink], NoError>, link: (String) -> ExportedChatFolderLink?,
                                     change: (String?, ExportedChatFolderLink?) -> Void, limits: ([String]) -> Signal<(limitFilters: Bool, limitInvites: Bool), NoError>, eligible: (Peer) -> Bool)
    public typealias FolderLink = (id: Int32, link: ExportedChatFolderLink?, included: [PeerId], exposed: [PeerId], eligible: (Peer) -> Bool, result: (ExportedChatFolderLink?) -> Void)
}

extension LoomAppDataAccountBackend {
    private typealias Item = TelegramEngine.EngineData.Item

    func startFolderSharing(_ read: LoomReadRequest.Fields, _ call: LoomCall, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        switch read {
        case .invitations:
            guard let folder = hooks.sharedFolder(call) else { return nil }
            return folder.links.start(next: { links in
                emit(LoomAppDataUpdate(.list(links.map { link in
                    ["id": .string(link.slug), "title": .string(link.title), "url": .string(link.link), "peerCount": .int(link.peerIds.count), "revoked": .bool(link.isRevoked)]
                })))
            }).dispose
        case .folderCounts:
            guard let folder = hooks.sharedFolder(call) else { return nil }
            let items = folder.peers.map { Item.Peer.ParticipantCount(id: $0) }
            return (engine.data.get(EngineDataMap(items)) |> deliverOnMainQueue).start(next: { counts in
                var result: [String: Value] = [:]
                for (id, count) in counts { result[String(id.toInt64())] = count.map(Value.int) }
                emit(LoomAppDataUpdate(.record(LoomRecord(result))))
            }).dispose
        case .linkPeers:
            guard let scope = hooks.folderLink(call) else { return nil }
            var seen = Set<PeerId>()
            let ids = (scope.exposed + scope.included).filter { seen.insert($0).inserted }
            let list = engine.data.subscribe(EngineDataList(ids.map(Item.Peer.Peer.init(id:))))
            let records = LoomAppDataRecords(accountPeerId: engine.account.peerId, entityRecords: hooks.entityRecords)
            return (combineLatest(list, hooks.visibility) |> deliverOnMainQueue).start(next: { items, visibility in
                let peers = items.compactMap { $0 }.filter { visibility.isVisible($0.id) && ($0._asPeer() as? TelegramGroup)?.migrationReference == nil }
                let rows = peers.map { peer in records.peer(peer, presence: nil) { $0["eligible"] = .bool(scope.eligible(peer._asPeer())) } }
                emit(LoomAppDataUpdate(["ready": true, "peers": .list(rows)], native: peers.map { $0._asPeer() }))
            }).dispose
        default: return nil
        }
    }

    func performFolderSharing(_ action: LoomActionRequest.Fields, _ call: LoomCall) {
        switch action {
        case let .dismissUpdates(folderId):
            guard let id = folderId.flatMap(Int32.init(exactly:)) ?? hooks.sharedFolder(call)?.updates?.folderId else { return }
            _ = engine.peers.hideChatFolderUpdates(folderId: id).startStandalone()
        case let .leaveFolder(ids):
            guard let folder = hooks.sharedFolder(call), let id = folder.filter?.id, folder.updates == nil, !folder.managesLinks else { return }
            let selected = Set(ids.compactMap(LoomAppDataRecords.peerId))
            _ = engine.peers.leaveChatFolder(folderId: id, removePeerIds: folder.peers.filter(selected.contains)).startStandalone()
        default: return
        }
    }

    func writeFolderSharing(_ write: LoomWriteRequest.Fields, _ call: LoomCall) {
        switch write {
        case let .joinFolderInvite(ids): joinFolder(ids, call)
        case let .exportLink(deleting): exportFolderLink(deleting, call)
        case let .removeLink(slug):
            guard let folder = hooks.sharedFolder(call), folder.managesLinks, case let .filter(id, _, _, _)? = folder.filter, let link = folder.link(slug) else { return call.fail("generic") }
            complete(call, engine.peers.deleteChatFolderLink(filterId: id, link: link), error: { _ in "generic" }, completed: {
                folder.change(link.slug, nil)
                return .null
            })
        case let .editLink(title, peers): editFolderLink(title, peers, call)
        case .deleteLink:
            guard let scope = hooks.folderLink(call), let link = scope.link else { return call.fail("failed") }
            complete(call, engine.peers.deleteChatFolderLink(filterId: scope.id, link: link), completed: {
                scope.result(nil)
                return "deleted"
            })
        default: call.fail("generic")
        }
    }

    private func joinFolder(_ inputIds: [Value], _ call: LoomCall) {
        guard let folder = hooks.sharedFolder(call) else { return call.fail("generic") }
        let selected = Set(inputIds.compactMap(LoomAppDataRecords.peerId)), ids = folder.peers.filter(selected.contains)
        func failure(_ error: JoinChatFolderLinkError) -> String {
            switch error {
            case .dialogFilterLimitExceeded: return "folders"
            case .sharedFolderLimitExceeded: return "sharedFolders"
            case .tooManyChannels: return "inactiveChannels"
            case .tooManyChannelsInAccount: return "channels"
            case .generic: return "generic"
            }
        }
        if let slug = folder.slug {
            complete(call, engine.peers.joinChatFolderLink(slug: slug, peerIds: ids), value: {
                ["folderId": .int(Int($0.folderId)), "name": .string($0.title.text), "joinedCount": .int($0.newChatCount)]
            }, error: failure)
        } else if let updates = folder.updates {
            complete(call, engine.peers.joinAvailableChatsInFolder(updates: updates, peerIds: ids), error: failure, completed: {
                let name: Value = if case let .filter(_, title, _, _)? = folder.filter { .string(title.text) } else { .null }
                return ["folderId": .null, "name": name, "joinedCount": .int(ids.count)]
            })
        } else { call.fail("generic") }
    }

    private func exportFolderLink(_ deleting: [Value], _ call: LoomCall) {
        guard let folder = hooks.sharedFolder(call), folder.managesLinks, case let .filter(id, _, _, data)? = folder.filter else { return call.fail("generic") }
        let ids = data.includePeers.peers, peers = engine.data.get(EngineDataList(ids.map(Item.Peer.Peer.init(id:))))
        let limits = folder.limits(deleting.compactMap(\.asString))
        let request = combineLatest(peers, limits) |> take(1) |> deliverOnMainQueue |> castError(String.self)
        |> mapToSignal { [engine] peers, limits -> Signal<ExportedChatFolderLink?, String> in
            guard peers.contains(where: { $0.map { folder.eligible($0._asPeer()) } == true }) else { return .single(nil) }
            if limits.limitFilters { return .fail("sharedFolders") }
            if limits.limitInvites { return .fail("sharedInvites") }
            return engine.peers.exportChatFolder(filterId: id, title: "", peerIds: ids) |> map { Optional($0) } |> mapError { error -> String in
                switch error {
                case .limitExceeded: return "sharedInvites"
                case .sharedFolderLimitExceeded: return "sharedFolders"
                case .tooManyChannels: return "inactiveChannels"
                case .tooManyChannelsInAccount: return "channels"
                case .someUserTooManyChannels: return "someUserTooManyChannels"
                case .generic: return "generic"
                }
            }
        }
        complete(call, request, value: { link in
            guard let link else { return .null }
            folder.change(nil, link)
            return .string(link.slug)
        }, error: { $0 })
    }

    private func editFolderLink(_ title: String, _ peers: [Value], _ call: LoomCall) {
        guard let scope = hooks.folderLink(call), let link = scope.link else { return call.fail("failed") }
        call.waiveTimeout()
        let selected = Set(peers.compactMap(LoomAppDataRecords.peerId)), original = Set(link.peerIds), additions = selected.subtracting(original)
        guard !selected.isEmpty, additions.isSubset(of: scope.included), selected.intersection(original).isSubset(of: scope.exposed) else { return call.fail("failed") }
        let chosen = selected.union(original.subtracting(scope.exposed))
        let changed = chosen == original ? nil : link.peerIds.filter(chosen.contains) + additions.sorted()
        let items = (changed ?? []).map(Item.Peer.Peer.init(id:)), resolved = engine.data.get(EngineDataMap(items))
        let request = combineLatest(resolved, hooks.visibility) |> take(1) |> castError(String.self)
        |> mapToSignal { [engine] peers, visibility -> Signal<ExportedChatFolderLink, String> in
            for id in changed ?? [] {
                guard let peer = peers[id] ?? nil, PeerReference(peer._asPeer()) != nil else { return .fail("unresolved") }
                if additions.contains(id) && (!visibility.isVisible(id) || !scope.eligible(peer._asPeer())) { return .fail("failed") }
            }
            return engine.peers.editChatFolderLink(filterId: scope.id, link: link, title: title, peerIds: changed, revoke: false) |> mapError { _ in "failed" }
        }
        call.onCancel((request |> deliverOnMainQueue).start(next: { saved in
            scope.result(saved)
            call.reply("saved")
        }, error: { call.fail(.string($0)) }).dispose)
    }
}
