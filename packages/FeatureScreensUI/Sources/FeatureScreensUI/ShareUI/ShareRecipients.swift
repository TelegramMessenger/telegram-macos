import Foundation
import HiddenChats
import InAppSettings
import InputDataUI
import InputView
import LoomApp; import LoomTelegram; import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

func onMainQueue<T, E>(until isLast: @escaping (T) -> Bool) -> (Signal<T, E>) -> Signal<T, E> {
    { $0 |> take(until: { SignalTakeAction(passthrough: true, complete: isLast($0)) }) |> deliverOnMainQueue }
}

private struct ShareRow: LoomValueConvertible {
    private static let shape = LoomShape.builder([
        "aiId", "autoDeletion", "avatar", "badge", "countsTowardLimit", "date", "id", "isCommunity", "isForum", "isMonoforum", "isSelf", "kind", "nameMarks",
        "paidStars", "peerId", "section", "selectable", "status", "statusActive", "threadId", "title", "tokenTitle", "topicMedia",
    ])
    var id: String, kind = "peer", peerId = "", threadId = "", avatar = "", topicMedia = "", title = "", tokenTitle = "", status = "", section = ""
    var aiId: Int32 = 0, date: Int32 = 0, badge = false
    var nameMarks = Value.null, autoDeletion: Int32?, paidStars = 0
    var statusActive = false, isSelf = false, isCommunity = false, isForum = false, isMonoforum = false, selectable = true, countsTowardLimit = true
    var loomValue: Value {
        Self.shape.make([
            .int(Int(aiId)), autoDeletion.map { .int(Int($0)) } ?? .null, .string(avatar), .bool(badge), .bool(countsTowardLimit), .int(Int(date)), .string(id), .bool(isCommunity), .bool(isForum), .bool(isMonoforum), .bool(isSelf), .string(kind),
            nameMarks, .int(paidStars), .string(peerId), .string(section), .bool(selectable), .string(status), .bool(statusActive), .string(threadId), .string(title), .string(tokenTitle), .string(topicMedia),
        ])
    }
}

private struct ShareFolder: LoomEncodableRecord {
    var id: Int32 = 0, title: String?, entities: Value?, animated = false
}

private struct ShareItems: LoomEncodableRecord {
    var ready = true, rows = Value.list([]), assistants = Value.list([]), additions = Value.list([]), topSeparator = "", bottomSeparator = ""
    var premiumRequired: [String: Bool] = [:], communityChildren: [String: [String]] = [:], query = "", scope = "", moreAfter = 0
}

extension ShareHost {
    typealias Blocked = (failedIds: [String], target: String, targetId: String, waitSeconds: Int32?, blocker: String)
    private struct Entry {
        let main: EngineRawPeer, chat: EngineRawPeer, mono: EngineRawPeer?, autoDeletion: Int32?
        init?(_ rendered: EngineRenderedPeer, autoDeletion: Int32? = nil) {
            guard let main = rendered.peer?._asPeer(), let chat = rendered.chatMainPeer?._asPeer() else { return nil }
            (self.main, self.chat, mono, self.autoDeletion) = (main, chat, rendered.chatOrMonoforumMainPeer?._asPeer(), autoDeletion)
        }
    }
    private typealias Item = TelegramEngine.EngineData.Item
    private typealias Loaded = (presences: [EnginePeer.Id: PeerStatusStringResult], me: EngineRawPeer, cachedData: [EnginePeer.Id: EngineCachedPeerData])
    private typealias Found = (items: ShareItems, peers: [EngineRawPeer], premiumIds: [EnginePeer.Id])

    private var aiTargets: Signal<[ShareAITarget], NoError> { shareAIContent(share) != nil ? ShareAITargets.list?(context) ?? .single([]) : .single([]) }
    private var visibility: Signal<HiddenChatsVisibility, NoError> { HiddenChatsContext.context(for: context.account).visibility }

    private func aiRows(_ targets: [ShareAITarget]) -> [Value] {
        avatars.update(targets.map { $0.peer._asPeer() })
        return targets.map { ShareRow(id: "ai:\($0.id)", kind: "ai", avatar: $0.peer.id.avatarName, title: $0.peer._asPeer().displayTitle, status: $0.status, aiId: $0.id, date: $0.date, badge: $0.badge).loomValue }
    }

    private func row(_ peer: EngineRawPeer, secret: EnginePeer.Id? = nil, monoforumTitle: String? = nil, presence: PeerStatusStringResult? = nil, autoDeletion: Int32? = nil, cachedData: EngineCachedPeerData? = nil, section: String = "", selectable: Bool = true) -> Value {
        let id = String((secret ?? peer.id).toInt64()), isSelf = peer.id == context.peerId
        var row = ShareRow(id: (secret == nil ? "peer:" : "secret:") + id, kind: secret == nil ? "peer" : "secret", peerId: id, avatar: peer.id.avatarName, title: peer.isMonoForum ? monoforumTitle ?? peer.displayTitle : peer.displayTitle, tokenTitle: peer.compactDisplayTitle, section: section, isSelf: isSelf, selectable: selectable, countsTowardLimit: peer.id.namespace._internalGetInt32Value() != ChatListFilterPeerCategories.Namespace)
        guard secret == nil else { return row.loomValue }
        (row.status, row.autoDeletion) = (share.statusString(peer, presence: presence, autoDeletion: autoDeletion) ?? "", autoDeletion)
        row.statusActive = share.showsPresence && presence?.status.isEmpty == false && presence?.statusColor == activeTheme.colors.accent
        row.nameMarks = .record(LoomPeerRecord.marks(peer, includeLiteMode: true))
        row.paidStars = isSelf ? 0 : Int(paidMessagePrice(peer: peer, cachedData: cachedData, isSecretChat: false)?.value ?? 0)
        (row.isCommunity, row.isMonoforum) = (peer is TelegramCommunity, peer.isMonoForum)
        row.isForum = peerIsChannelForum(peer) || (peer.groupAccess.canManageDirect && peer.isMonoForum)
        return row.loomValue
    }

    private func loadPresencesAndSelf(_ peerIds: [EnginePeer.Id]) -> Signal<Loaded, NoError> {
        let engine = context.engine, statusTheme = PeerStatusStringTheme(activeTheme.colors), unique = Array(Set(peerIds))
        let views = combineLatest(unique.map(engine.peers.storedPeerView(id:)))
        return combineLatest(views, engine.loadedPeer(context.peerId) |> map { $0._asPeer() }) |> take(1) |> map { [context] views, selfPeer in
            var presences: [EnginePeer.Id: PeerStatusStringResult] = [:], cachedData: [EnginePeer.Id: EngineCachedPeerData] = [:]
            for view in views {
                cachedData[view.peerId] = view.cachedData
                presences[view.peerId] = stringStatus(for: view, context: context, theme: statusTheme)
            }
            return (presences, selfPeer, cachedData)
        }
    }

    private func follow<T>(_ signal: Signal<T, NoError>, _ update: @escaping (ShareItems) -> Void, _ find: @escaping (ShareHost, T) -> Found) -> () -> Void {
        let premiumDisposable = MetaDisposable()
        let disposable = signal.start(next: { [weak self] value in
            guard let self else { return }
            var (items, peers, premiumIds) = find(self, value)
            avatars.update(peers)
            update(items)
            premiumDisposable.set(premiumIds.isEmpty ? nil : (context.engine.peers.isPremiumRequiredToContact(premiumIds) |> deliverOnMainQueue).startStrict(next: { required in
                guard !required.isEmpty else { return }
                items.premiumRequired = Dictionary(uniqueKeysWithValues: required.keys.map { (String($0.toInt64()), true) })
                update(items)
            }))
        })
        return { disposable.dispose(); premiumDisposable.dispose() }
    }

    private func found(_ entries: [Entry], _ loaded: Loaded, offersSelf: Bool, ready: Bool) -> Found {
        var rows: [Value] = [], peers = [loaded.me], premiumIds: [EnginePeer.Id] = [], seen = Set<EnginePeer.Id>()
        if offersSelf, canDisplaySharePeer(loaded.me, share: share) { seen.insert(loaded.me.id); rows.append(row(loaded.me)) }
        for entry in entries where !seen.contains(entry.main.id) && canDisplaySharePeer(entry.main, share: share) {
            let id = entry.main.id, isSecret = id.namespace == Namespaces.Peer.SecretChat
            seen.insert(id)
            peers += [entry.chat, entry.mono].compactMap { $0 }
            if !isSecret && id != context.peerId { premiumIds.append(id) }
            rows.append(isSecret ? row(entry.chat, secret: id) : row(entry.main, monoforumTitle: entry.mono?.displayTitle, presence: loaded.presences[entry.chat.id], autoDeletion: entry.autoDeletion, cachedData: loaded.cachedData[id]))
        }
        return (ShareItems(ready: ready || !rows.isEmpty, rows: rows.loomValue), peers, loaded.me.isPremium ? [] : premiumIds)
    }

    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ send: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        let engine = context.engine, emit = { (value: Value) in send(LoomAppDataUpdate(value)) }
        switch read.fields {
        case .shareFolders:
            guard share.hasFolders else { emit(["ready": true, "folders": []]); return {} }
            return (combineLatest(chatListFilterPreferences(engine: engine), aiTargets |> map { !$0.isEmpty } |> distinctUntilChanged) |> deliverOnMainQueue).start(next: { [weak self] filters, hasTargets in
                self?.filtersById = Dictionary(filters.list.map { ($0.folderId, $0) }) { $1 }
                let folders = filters.list.map { folder in
                    guard case let .filter(id, title, _, _) = folder else { return ShareFolder() }
                    return ShareFolder(id: id, title: title.text, entities: ChatTextRecords.records(title.entities, associatedMedia: [:]), animated: title.enableAnimations)
                }
                emit(["ready": true, "assistants": .bool(hasTargets), "folders": folders.loomValue])
            }).dispose
        case .shareDefaults:
            let ids = share.defaultSelectedIds
            var seen = Set<EnginePeer.Id>()
            let prefix = (share.additionTopItems?.items ?? []).map(\.peer).filter { ids.contains($0.id) && seen.insert($0.id).inserted }
            let missing = ids.filter { !seen.contains($0) }
            let lookup: Signal<[EnginePeer.Id: EnginePeer?], NoError> = missing.isEmpty ? .single([:]) : engine.data.get(EngineDataMap(missing.map { Item.Peer.Peer(id: $0) }))
            return (lookup |> deliverOnMainQueue).start(next: { [weak self] fetched in
                guard let self else { return }
                let peers = prefix + missing.compactMap { (fetched[$0] ?? nil)?._asPeer() }
                emit(["ready": true, "selected": peers.map { self.row($0) }.loomValue])
            }).dispose
        case .shareItems(let query, let focused, let inputFolderId, let kind, let inputDestinationPeerId, let mono, let multiple, let chatLimit):
            let folderId = Int32(inputFolderId), peerId = Int64(inputDestinationPeerId).map(EnginePeer.Id.init)
            if !query.isEmpty { analyticsForwardJourney?.searchUsed(if: true) }
            let scope = peerId.map { "\(kind):\($0.toInt64())" } ?? ""
            let update: (ShareItems) -> Void = { [weak self] items in
                var items = items
                (items.query, items.scope) = (query, scope)
                items.communityChildren = Dictionary(uniqueKeysWithValues: (self?.communityChildPeerIds ?? [:]).map { (String($0.key.toInt64()), $0.value.map { String($0.toInt64()) }) })
                emit(items.loomValue)
            }
            if kind == "forum", let peerId { return subscribeForumTopics(peerId: peerId, isMonoforum: mono, update: update) }
            if kind == "community", let peerId { return subscribeCommunityChats(peerId: peerId, update: update) }
            if query.isEmpty { return (!multiple && focused) ? subscribeFocusedPeers(update: update) : subscribeChatList(folderId: folderId, limit: Int(chatLimit), update: update) }
            return subscribeSearch(query: query, folderId: folderId, update: update)
        default: return nil
        }
    }

    private func subscribeForumTopics(peerId: EnginePeer.Id, isMonoforum: Bool, update: @escaping (ShareItems) -> Void) -> () -> Void {
        let signal = context.engine.messages.threadList(peerId: peerId, isMonoforum: isMonoforum) |> filter { !$0.isLoading } |> take(1) |> deliverOnMainQueue
        return origin.preservingPresentation(signal).start(next: { [weak self] list in
            guard let self else { return }
            var peerUpdates: [EngineRawPeer] = []
            let rows: [Value] = list.items.reversed().compactMap { item in
                guard let peer = item.renderedPeer.peer?._asPeer() else { return nil }
                if isMonoforum {
                    guard case let .chatList(threadPeerId) = item.id, peer.canSendMessage(true) else { return nil }
                    peerUpdates.append(peer)
                    let threadId = threadPeerId.toInt64()
                    return ShareRow(id: "topic:\(threadId)", kind: "topic", peerId: String(peerId.toInt64()), threadId: String(threadId), avatar: peer.id.avatarName, title: peer.displayTitle).loomValue
                }
                guard case let .forum(threadId) = item.id, let data = item.threadData, peer.canSendMessage(true, threadData: data) else { return nil }
                let info = data.info, iconKey = "\(peerId.toInt64())_\(threadId)_\(info.icon ?? 0)_\(info.iconColor)"
                self.topicIcons[iconKey] = TopicIcon(fileId: info.icon, title: info.title, iconColor: info.iconColor, isGeneral: threadId == 1)
                return ShareRow(id: "topic:\(threadId)", kind: "topic", peerId: String(peerId.toInt64()), threadId: String(threadId), topicMedia: "share:topic:\(iconKey)", title: info.title).loomValue
            }
            if !peerUpdates.isEmpty { self.avatars.update(peerUpdates) }
            update(ShareItems(rows: rows.loomValue))
        }).dispose
    }

    private func subscribeCommunityChats(peerId: EnginePeer.Id, update: @escaping (ShareItems) -> Void) -> () -> Void {
        let engine = context.engine
        engine.account.viewTracker.forceUpdateCachedPeerData(peerId: peerId)
        let linkedIds = engine.data.subscribe(Item.Peer.CachedData(id: peerId))
            |> mapToSignal { ($0 as? CachedCommunityData).map { .single($0.linkedPeers.compactMap { $0.peerId == peerId ? nil : $0.peerId }) } ?? .never() } |> distinctUntilChanged
        let childPeers: Signal<[EngineRawPeer], NoError> = linkedIds |> mapToSignal { [engine] ids in
            ids.isEmpty ? .single([]) : engine.data.subscribe(EngineDataMap(ids.map { Item.Peer.Peer(id: $0) })) |> map { peers in ids.compactMap { (peers[$0] ?? nil)?._asPeer() } }
        } |> take(1)
        return origin.preservingPresentation(childPeers |> deliverOnMainQueue).start(next: { [weak self] peers in
            guard let self else { return }
            let allowed = peers.filter { !($0 is TelegramCommunity) && self.share.possibilityPerformTo($0) }
            self.communityChildPeerIds[peerId] = Set(allowed.map(\.id))
            self.avatars.update(allowed)
            update(ShareItems(rows: allowed.map { self.row($0) }.loomValue))
        }).dispose
    }

    private func subscribeFocusedPeers(update: @escaping (ShareItems) -> Void) -> () -> Void {
        let engine = context.engine
        let signal = combineLatest(engine.loadedPeer(context.peerId) |> map { $0._asPeer() }, engine.peers.recentPeers(), engine.peers.recentlySearchedPeers(), visibility) |> take(1)
            |> mapToSignal { [weak self] user, top, recent, visibility -> Signal<(EngineRawPeer, [EngineRawPeer], [RecentlySearchedPeer], HiddenChatsVisibility, Loaded), NoError> in
                guard let self else { return .complete() }
                let top = if case let .peers(peers) = top { peers } else { [EngineRawPeer]() }
                return self.loadPresencesAndSelf(top.map(\.id) + recent.map(\.peer.peerId)) |> map { (user, top, recent, visibility, $0) }
            } |> deliverOnMainQueue
        return follow(signal, update) { session, values in
            let (user, top, recent, visibility, loaded) = values
            var seen: Set<EnginePeer.Id> = [user.id], recentIds = seen, peers: [EngineRawPeer] = [], rows: [Value] = []
            func add(_ peer: EngineRawPeer, _ monoforumTitle: String? = nil, _ section: String = "") {
                peers.append(peer)
                rows.append(session.row(peer, monoforumTitle: monoforumTitle, cachedData: loaded.cachedData[peer.id], section: section))
            }
            if canDisplaySharePeer(user, share: session.share) { add(user) }
            for peer in top where visibility.allowsActivity(from: peer.id) && canDisplaySharePeer(peer, share: session.share) && seen.insert(peer.id).inserted { add(peer, nil, "popular") }
            for rendered in recent where visibility.allowsActivity(from: rendered.peer.peerId) {
                if let peer = rendered.peer.chatMainPeer, canDisplaySharePeer(peer, share: session.share), recentIds.insert(peer.id).inserted { add(peer, rendered.peer.chatOrMonoforumMainPeer?.displayTitle, "recent") }
            }
            return (ShareItems(rows: rows.loomValue), peers, user.isPremium ? [] : Array(seen.union(recentIds)))
        }
    }

    private func subscribeChatList(folderId: Int32, limit: Int, update: @escaping (ShareItems) -> Void) -> () -> Void {
        if folderId == ShareAITargets.folderId {
            return (aiTargets |> deliverOnMainQueue).start(next: { [weak self] in
                if let self { update(ShareItems(assistants: aiRows($0).loomValue)) }
            }).dispose
        }
        let filter = filtersById[folderId] ?? .allChats
        let predicateSig = (context as? SidebarUIEnvironment).map { visibleFolders($0, account: context.account) |> take(1) |> map { chatListFilterPredicate(for: $0.shown(filter), communityCategories: $0.categories) } } ?? .single(nil)
        let topIds = (share.additionTopItems?.items ?? []).map(\.peer.id)
        let fullSignal = combineLatest(predicateSig, visibility |> take(1))
            |> mapToSignal { [engine = context.engine] predicate, visibility in
                engine.loomReadTailChatList(groupId: .root, filterPredicate: predicate, count: limit) |> map { (EngineChatList($0.0, accountPeerId: engine.account.peerId), visibility) }
            }
            |> mapToSignal { [weak self] list, visibility -> Signal<(EngineChatList, HiddenChatsVisibility, Loaded), NoError> in
                guard let self else { return .complete() }
                return self.loadPresencesAndSelf(list.items.map(\.renderedPeer.peerId) + topIds) |> map { (list, visibility, $0) }
            } |> onMainQueue(until: { list, _, _ in !list.isLoading || !list.items.isEmpty })
        return follow(fullSignal, update) { session, values in
            let (list, visibility, loaded) = values
            let entries = list.items.reversed().compactMap { Entry($0.renderedPeer, autoDeletion: $0.autoremoveTimeout) }.filter { visibility.allowsActivity(from: $0.main.id) }
            var found = session.found(entries, loaded, offersSelf: filter == .allChats, ready: !list.isLoading)
            found.items.moreAfter = list.hasEarlier ? limit : 0
            guard let addition = session.share.additionTopItems else { return found }
            let colors = session.activeTheme.colors
            (found.items.ready, found.items.topSeparator, found.items.bottomSeparator) = (true, addition.topSeparator, addition.bottomSeparator)
            found.peers += addition.items.map(\.peer)
            found.items.additions = addition.items.map { session.row($0.peer, presence: PeerStatusStringResult(title: $0.peer.displayTitle, status: $0.status ?? "", theme: .init(titleColor: colors.text, statusColor: colors.grayText)), cachedData: loaded.cachedData[$0.peer.id], selectable: addition.selectable) }.loomValue
            return found
        }
    }

    private func subscribeSearch(query: String, folderId: Int32, update: @escaping (ShareItems) -> Void) -> () -> Void {
        let engine = context.engine
        let localPeers = engine.contacts.searchTypedPeers(query)
        let remotePeers = Signal<([EngineRenderedPeer], Bool), NoError>.single(([], false))
            |> then(Signal<Void, NoError>.single(()) |> delay(0.2, queue: .concurrentDefaultQueue()) |> mapToSignal { [engine] _ in
                engine.contacts.searchRemotePeers(query: query.lowercased()) |> map { ($0.0.map { EngineRenderedPeer(peer: $0.peer) } + $0.1.map { EngineRenderedPeer(peer: $0.peer) }, true) }
            })
        let searchSignal = combineLatest(localPeers, remotePeers, visibility |> take(1)) |> map { [weak self] local, remoteValue, visibility -> ([EngineRenderedPeer], Bool) in
            let (remote, completed) = remoteValue
            let strangers = self?.strangers(remote, query: query) ?? []
            return ((local + remote).filter { visibility.allowsActivity(from: $0.peerId) } + strangers, completed)
        } |> mapToSignal { [weak self] peers, completed -> Signal<([EngineRenderedPeer], Bool, Loaded), NoError> in
            guard let self else { return .complete() }
            return self.loadPresencesAndSelf(peers.map(\.peerId)) |> map { (peers, completed, $0) }
        }
        return follow(combineLatest(searchSignal, folderId == ShareAITargets.folderId ? aiTargets : .single([])) |> deliverOnMainQueue, update) { session, values in
            let ((peers, completed, loaded), targets) = values
            var found = session.found(peers.compactMap { Entry($0) }, loaded, offersSelf: query.isSavedMessagesText || peers.contains { $0.peerId == loaded.me.id }, ready: completed)
            let assistants = session.aiRows(ShareAITargets.matching(targets, query: query))
            (found.items.assistants, found.items.ready) = (assistants.loomValue, found.items.ready || !assistants.isEmpty)
            return found
        }
    }

    func paidMessageStars(_ ids: [EnginePeer.Id]) -> Signal<[EnginePeer.Id: StarsAmount], NoError> {
        let engine = context.engine, accountPeerId = engine.account.peerId
        return engine.data.get(EngineDataMap(ids.map { Item.Peer.Peer(id: $0) }), EngineDataMap(ids.map { Item.Peer.CachedData(id: $0) })) |> map { peers, cached -> ([EnginePeer.Id: StarsAmount], [EnginePeer.Id]) in
            var prices: [EnginePeer.Id: StarsAmount] = [:], unresolved: [EnginePeer.Id] = []
            for id in ids where id != accountPeerId {
                guard let peer = (peers[id] ?? nil)?._asPeer() else { continue }
                let cachedData = cached[id] ?? nil
                if let price = paidMessagePrice(peer: peer, cachedData: cachedData, isSecretChat: id.namespace == Namespaces.Peer.SecretChat) {
                    prices[id] = price
                } else if case .stars(.none)? = localRequirementToContact(peer: peer, cachedData: cachedData), peer.isPremium {
                    unresolved.append(id)
                }
            }
            return (prices, unresolved)
        } |> mapToSignal { [engine] prices, unresolved in
            guard !unresolved.isEmpty else { return .single(prices) }
            return engine.peers.isPremiumRequiredToContact(unresolved) |> take(1) |> timeout(15, queue: .mainQueue(), alternate: .single([:])) |> map { req in
                var prices = prices
                for (id, r) in req { if case let .stars(price) = r, price.value > 0 { prices[id] = price } }
                return prices
            }
        }
    }

    static func shareTimestamp(_ local: TimeInterval, _ timeDifference: TimeInterval) -> Int32 {
        Int32(local + timeDifference)
    }

    func restrictions(_ ids: [EnginePeer.Id]) -> Signal<([(TelegramChannel, CachedChannelData?)], Set<EnginePeer.Id>), NoError> {
        let engine = context.engine
        let channels = engine.data.get(EngineDataMap(ids.map { Item.Peer.Peer(id: $0) }), EngineDataMap(ids.map { Item.Peer.CachedData(id: $0) })) |> map { peers, cached in ids.compactMap { id in ((peers[id] ?? nil)?._asPeer() as? TelegramChannel).map { ($0, (cached[id] ?? nil) as? CachedChannelData) } } }
        return combineLatest(channels, engine.messages.unsentMessageIds() |> take(1) |> map { Set($0.map(\.peerId)) })
    }

    static func slowModeFailure(_ peerAndData: [(TelegramChannel, CachedChannelData?)], unsentIds: Set<EnginePeer.Id>, hasComment: Bool, several: Bool = false, timestamp: Int32) -> Blocked? {
        var failed: [(peerId: EnginePeer.Id, waitSeconds: Int32?, target: String, blocker: String)] = []
        for (peer, cached) in peerAndData {
            guard case let .group(info) = peer.info, info.flags.contains(.slowModeEnabled), peer.adminRights == nil, !peer.flags.contains(.isCreator) else { continue }
            if let required = cached?.boostsToUnrestrict, required > 0, let applied = cached?.appliedBoosts, applied >= required { continue }
            if let validUntil = cached?.slowModeValidUntilTimestamp, validUntil > timestamp { failed.append((peer.id, validUntil - timestamp, "token", "slowModeWait")) }
            if hasComment { failed.append((peer.id, nil, "comment", "slowModeComment")) }
            if several || unsentIds.contains(peer.id) { failed.append((peer.id, nil, "token", "pendingMessages")) }
        }
        guard let last = failed.last else { return nil }
        return (failed.map { String($0.peerId.toInt64()) }, last.target, String(last.peerId.toInt64()), last.waitSeconds, last.blocker)
    }
}
