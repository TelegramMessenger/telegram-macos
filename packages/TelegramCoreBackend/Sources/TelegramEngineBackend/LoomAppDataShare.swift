import Foundation
import InAppSettings
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

func onMainQueue<T, E>(until isLast: @escaping (T) -> Bool) -> (Signal<T, E>) -> Signal<T, E> {
    { $0 |> take(until: { SignalTakeAction(passthrough: true, complete: isLast($0)) }) |> deliverOnMainQueue }
}

final class LoomShareSession {
    private struct Entry {
        let main: Peer, peer: Peer, rendered: RenderedPeer, presence: Any?, autoDeletion: Int32?, cachedData: CachedPeerData?
        var isSecret: Bool { main.id.namespace == Namespaces.Peer.SecretChat }
    }
    private typealias AITarget = (id: Int32, title: String, status: String, peer: Peer, date: Int32, badge: Bool)

    private static let rowShape = LoomShape.builder([
        "aiId", "autoDeletion", "avatar", "countsTowardLimit", "hasEmojiStatus", "hasVerificationIcon", "id", "isCommunity", "isFake", "isForum", "isMonoforum", "isPremium", "isScam", "isSelf", "isVerified",
        "kind", "paidStars", "peerId", "photoBadge", "premiumRequired", "section", "selectable", "separator", "status", "statusActive", "threadId", "title", "tokenTitle", "topicMedia",
    ])

    private let engine: TelegramEngine, hooks: LoomAppDataAccountHooks
    private weak var host: (any LoomShareHost)?
    private var filtersById: [Int32: ChatListFilter] = [0: .allChats]
    private var communityChildPeerIds: [PeerId: Set<PeerId>] = [:]
    private let actionDisposable = MetaDisposable()

    init(engine: TelegramEngine, hooks: LoomAppDataAccountHooks, host: any LoomShareHost) {
        (self.engine, self.hooks, self.host) = (engine, hooks, host)
    }
    deinit { actionDisposable.dispose() }

    private static func renderedPeer(_ enginePeer: EngineRenderedPeer) -> RenderedPeer {
        var peers = SimpleDictionary<PeerId, Peer>()
        for (id, peer) in enginePeer.peers { peers[id] = peer._asPeer() }
        return RenderedPeer(peerId: enginePeer.peerId, peers: peers, associatedMedia: enginePeer.associatedMedia)
    }

    private static func parsePeerId(_ value: Value) -> PeerId? { Int64(value.text).map(PeerId.init) }
    private static func parsePeerIds(_ value: Value) -> [PeerId] { (value.asList ?? []).compactMap(parsePeerId) }
    private static func makeRow(
        id: String, kind: String, peerId: String = "", threadId: String = "", aiId: Int = 0, avatar: String = "", topicMedia: String = "",
        title: String = "", tokenTitle: String = "", status: String = "", statusActive: Bool = false, autoDeletion: Int32? = nil,
        isScam: Bool = false, isFake: Bool = false, isPremium: Bool = false, hasEmojiStatus: Bool = false, hasVerificationIcon: Bool = false,
        isSelf: Bool = false, isVerified: Bool = false, photoBadge: String = "", paidStars: Int = 0,
        section: String = "", selectable: Bool = true, separator: Bool = true, isCommunity: Bool = false, isForum: Bool = false,
        isMonoforum: Bool = false, premiumRequired: Bool = false, countsTowardLimit: Bool = true
    ) -> Value {
        rowShape.make([
            .int(aiId), autoDeletion.map { .int(Int($0)) } ?? .null, .string(avatar), .bool(countsTowardLimit), .bool(hasEmojiStatus), .bool(hasVerificationIcon), .string(id), .bool(isCommunity), .bool(isFake), .bool(isForum), .bool(isMonoforum), .bool(isPremium), .bool(isScam), .bool(isSelf), .bool(isVerified),
            .string(kind), .int(paidStars), .string(peerId), .string(photoBadge), .bool(premiumRequired), .string(section), .bool(selectable), .bool(separator), .string(status), .bool(statusActive), .string(threadId), .string(title), .string(tokenTitle), .string(topicMedia),
        ])
    }

    private func aiTargetsSignal() -> Signal<[AITarget], NoError> {
        guard let host else { return .single([]) }
        return Signal { [weak host] sub in
            guard let host else { sub.putNext([]); sub.putCompletion(); return EmptyDisposable }
            let cancel = host.shareObserveAITargets { raw in
                sub.putNext(raw.compactMap { item in (item.peer as? Peer).map { (item.id, item.title, item.status, $0, item.date, item.badge) } })
            }
            return ActionDisposable(action: cancel)
        }
    }

    private func matchingAI(_ targets: [AITarget], query: String) -> [AITarget] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let sorted = targets.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
        return trimmed.isEmpty ? sorted : sorted.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
    }

    private func itemsPayload(rows: [Value], ready: Bool = true) -> Value {
        let childrenMap = Dictionary(uniqueKeysWithValues: communityChildPeerIds.map { (String($0.key.toInt64()), Value.list($0.value.map { .string(String($0.toInt64())) })) })
        return .record(["ready": .bool(ready || !rows.isEmpty), "rows": .list(rows), "communityChildren": .record(childrenMap)])
    }

    private func aiRow(_ target: AITarget) -> Value {
        guard let host else { return .null }
        let info = host.sharePeerDisplay(target.peer, rendered: nil, presence: nil, autoDeletion: nil)
        return Self.makeRow(id: "ai:\(target.id)", kind: "ai", aiId: Int(target.id), avatar: hooks.avatarName(target.peer.id), title: info.title, tokenTitle: info.tokenTitle, status: target.status, photoBadge: target.badge ? "card" : "", selectable: false, separator: true)
    }

    private func secretRow(peer: Peer, secretPeerId: PeerId) -> Value {
        guard let host else { return .null }
        let info = host.sharePeerDisplay(peer, rendered: nil, presence: nil, autoDeletion: nil), idStr = String(secretPeerId.toInt64())
        return Self.makeRow(id: "secret:\(idStr)", kind: "secret", peerId: idStr, avatar: hooks.avatarName(peer.id), title: info.title, tokenTitle: info.tokenTitle, isSelf: peer.id == engine.account.peerId, selectable: true, countsTowardLimit: info.countsTowardLimit)
    }

    private func peerRow(peer: Peer, renderedPeer: RenderedPeer? = nil, presence: Any? = nil, autoDeletion: Int32? = nil, cachedData: CachedPeerData? = nil, section: String = "", selectable: Bool = true, premiumRequired: Bool = false) -> Value {
        guard let host else { return .null }
        let info = host.sharePeerDisplay(peer, rendered: renderedPeer, presence: presence, autoDeletion: autoDeletion)
        let idStr = String(peer.id.toInt64()), isSelf = peer.id == engine.account.peerId
        return Self.makeRow(
            id: "peer:\(idStr)", kind: "peer", peerId: idStr, avatar: hooks.avatarName(peer.id),
            title: info.title, tokenTitle: info.tokenTitle, status: info.status, statusActive: info.statusActive, autoDeletion: autoDeletion,
            isScam: peer.isScam, isFake: peer.isFake, isPremium: peer.isPremium, hasEmojiStatus: peer.emojiStatus != nil, hasVerificationIcon: peer.verificationIconFileId != nil,
            isSelf: isSelf, isVerified: peer.isVerified, paidStars: isSelf ? 0 : Int(paidMessagePrice(peer: peer, cachedData: cachedData, isSecretChat: false)?.value ?? 0),
            section: section, selectable: selectable, isCommunity: peer is TelegramCommunity,
            isForum: info.isForum, isMonoforum: peer.isMonoForum, premiumRequired: premiumRequired, countsTowardLimit: info.countsTowardLimit
        )
    }

    private func loadPresencesAndSelf(_ peerIds: [PeerId]) -> Signal<([PeerId: Any], Peer, [PeerId: CachedPeerData]), NoError> {
        let views = engine.account.postbox.combinedView(keys: peerIds.map { .peer(peerId: $0, components: .all) })
        let accountPeer = engine.account.postbox.loadedPeerWithId(engine.account.peerId)
        return combineLatest(views, accountPeer) |> take(1) |> map { [weak host] values, selfPeer in
            var presences: [PeerId: Any] = [:], cachedData: [PeerId: CachedPeerData] = [:]
            for case let view as PeerView in values.views.values {
                cachedData[view.peerId] = view.cachedData
                if let formatted = host?.shareFormatPresence(view) { presences[view.peerId] = formatted }
            }
            return (presences, selfPeer, cachedData)
        }
    }

    private func subscribeWithPremiumCheck<T>(_ signal: Signal<T, NoError>, update: @escaping (Value) -> Void, build: @escaping (LoomShareSession, T) -> (allPeers: [Peer], checkPremiumIds: [PeerId], isSelfPremium: Bool, ready: Bool, rows: (Set<PeerId>) -> [Value])) -> () -> Void {
        let premiumDisposable = MetaDisposable()
        let disposable = signal.start(next: { [weak self] value in
            guard let self else { return }
            let spec = build(self, value)
            self.host?.shareUpdateAvatars(spec.allPeers)
            update(self.itemsPayload(rows: spec.rows([]), ready: spec.ready))
            guard !spec.isSelfPremium, !spec.checkPremiumIds.isEmpty else { premiumDisposable.set(nil); return }
            premiumDisposable.set((self.engine.peers.isPremiumRequiredToContact(spec.checkPremiumIds) |> deliverOnMainQueue).startStrict(next: { [weak self] map in
                let required = Set(map.keys)
                if let self, !required.isEmpty { update(self.itemsPayload(rows: spec.rows(required), ready: spec.ready)) }
            }))
        })
        return { disposable.dispose(); premiumDisposable.dispose() }
    }

    private func collectEntries(from candidates: [(main: Peer, peer: Peer, rendered: RenderedPeer, mono: Peer?, autoDeletion: Int32?)], presences: [PeerId: Any], cachedData: [PeerId: CachedPeerData], seen: inout Set<PeerId>, allPeers: inout [Peer], checkPremiumIds: inout [PeerId]) -> [Entry] {
        guard let host else { return [] }
        var entries: [Entry] = []
        for c in candidates where !seen.contains(c.main.id) && host.shareCanDisplayPeer(c.main) {
            seen.insert(c.main.id)
            allPeers.append(c.peer)
            if let mono = c.mono { allPeers.append(mono) }
            if c.main.id.namespace != Namespaces.Peer.SecretChat && c.main.id != engine.account.peerId { checkPremiumIds.append(c.main.id) }
            entries.append(Entry(main: c.main, peer: c.peer, rendered: c.rendered, presence: presences[c.peer.id], autoDeletion: c.autoDeletion, cachedData: cachedData[c.main.id]))
        }
        return entries
    }

    private func renderEntry(_ item: Entry, premiumIds: Set<PeerId>) -> Value {
        item.isSecret ? secretRow(peer: item.peer, secretPeerId: item.main.id)
            : peerRow(peer: item.main, renderedPeer: item.rendered, presence: item.presence, autoDeletion: item.autoDeletion, cachedData: item.cachedData, premiumRequired: premiumIds.contains(item.main.id))
    }

    func observe(_ requestRead: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        guard let host else { return {} }
        switch requestRead.fields {
        case .shareFolders:
            guard host.shareHasFolders else { filtersById = [0: .allChats]; emit(.record(["ready": .bool(true), "folders": .list([])])); return {} }
            let aiId = host.shareAIFolderId, aiTitle = host.shareAIFolderTitle
            let aiFolder: ChatListFilter = .filter(id: aiId, title: ChatFolderTitle(text: aiTitle, entities: [], enableAnimations: false), emoticon: nil, data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: true, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil))
            return (combineLatest(chatListFilterPreferences(engine: engine), aiTargetsSignal() |> map { !$0.isEmpty } |> distinctUntilChanged) |> deliverOnMainQueue).start(next: { [weak self] filters, hasTargets in
                guard let self, let host = self.host else { return }
                let clean = filters.list.filter { if case let .filter(id, _, _, _) = $0 { return id != aiId }; return true }
                let tabs = hasTargets ? ((clean.contains(.allChats) ? clean : [.allChats] + clean) + [aiFolder]) : clean
                var map: [Int32: ChatListFilter] = [:]
                let records: [Value] = tabs.map { tab in
                    let id = host.shareFilterId(tab); map[id] = tab
                    guard case let .filter(_, title, _, _) = tab else { return .record(["id": .int(Int(id))]) }
                    return .record(["id": .int(Int(id)), "title": .string(title.text), "entities": self.hooks.entityRecords(title.entities, [:]), "animated": .bool(title.enableAnimations)])
                }
                if map[0] == nil { map[0] = .allChats }
                self.filtersById = map
                emit(.record(["ready": .bool(true), "folders": .list(records)]))
            }).dispose
        case .shareDefaults:
            let ids = host.shareDefaultSelectedIds.map(PeerId.init), selfPeerId = engine.account.peerId
            var seen = Set<PeerId>()
            let prefix = (host.shareTopItems?.items ?? []).compactMap { $0.peer as? Peer }.filter { ids.contains($0.id) && seen.insert($0.id).inserted }
            let missing = ids.filter { !seen.contains($0) }
            let lookup: Signal<[PeerId: EnginePeer?], NoError> = missing.isEmpty ? .single([:]) : engine.data.get(EngineDataMap(missing.map { EngineItem.Peer.Peer(id: $0) }))
            return (lookup |> deliverOnMainQueue).start(next: { [weak host] fetched in
                guard let host else { return }
                let peers = prefix + missing.compactMap { (fetched[$0] ?? nil)?._asPeer() }
                let list: [Value] = peers.map { peer in
                    let info = host.sharePeerDisplay(peer, rendered: nil, presence: nil, autoDeletion: nil)
                    return .record(["id": .string(String(peer.id.toInt64())), "isSelf": .bool(peer.id == selfPeerId), "title": .string(info.tokenTitle), "countsTowardLimit": .bool(info.countsTowardLimit)])
                }
                emit(.record(["ready": .bool(true), "selected": .list(list)]))
            }).dispose
        case .shareItems(let inputQuery, let inputFocused, let inputFolderId, let inputDestinationKind, let inputDestinationPeerId, let inputDestinationMonoforum, let inputMultiple):
            let query = inputQuery, focused = inputFocused, folderId = Int32(inputFolderId)
            let kind = inputDestinationKind, peerId = Self.parsePeerId(Value.string(inputDestinationPeerId)), mono = inputDestinationMonoforum, multiple = inputMultiple
            if !query.isEmpty { host.shareSearchUsed() }
            let scope = peerId.map { "\(kind):\($0.toInt64())" } ?? ""
            let update: (Value) -> Void = { payload in
                guard case var .record(fields) = payload else { emit(payload); return }
                fields["scope"] = .string(scope); emit(.record(fields))
            }
            if kind == "forum", let peerId { return subscribeForumTopics(peerId: peerId, isMonoforum: mono, call: call, update: update) }
            if kind == "community", let peerId { return subscribeCommunityChats(peerId: peerId, call: call, update: update) }
            if query.isEmpty { return (!multiple && focused) ? subscribeFocusedPeers(update: update) : subscribeChatList(folderId: folderId, call: call, update: update) }
            return subscribeSearch(query: query, folderId: folderId, update: update)
        default: return {}
        }
    }

    private func subscribeForumTopics(peerId: PeerId, isMonoforum: Bool, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        let held = hooks.analytics(call)()
        if isMonoforum {
            let key: PostboxViewKey = .savedMessagesIndex(peerId: peerId)
            return (engine.account.postbox.combinedView(keys: [key]) |> map { $0.views[key] as? MessageHistorySavedMessagesIndexView } |> filter { $0?.isLoading == false } |> take(1) |> deliverOnMainQueue |> afterDisposed { withExtendedLifetime(held) {} }).start(next: { [weak self] view in
                guard let self, let view else { return }
                var peerUpdates: [Peer] = []
                let rows: [Value] = view.items.reversed().compactMap { item in
                    guard let peer = item.peer, self.hooks.canSend(peer, true, nil) else { return nil }
                    peerUpdates.append(peer)
                    let title = self.host?.sharePeerDisplay(peer, rendered: nil, presence: nil, autoDeletion: nil).title ?? ""
                    return Self.makeRow(id: "topic:\(item.id)", kind: "topic", peerId: String(peerId.toInt64()), threadId: String(item.id), avatar: self.hooks.avatarName(peer.id), title: title, tokenTitle: title, selectable: false, separator: true)
                }
                if !peerUpdates.isEmpty { self.host?.shareUpdateAvatars(peerUpdates) }
                update(self.itemsPayload(rows: rows))
            }).dispose
        }
        let key: PostboxViewKey = .messageHistoryThreadIndex(id: peerId, summaryComponents: ChatListEntrySummaryComponents(counterKinds: [.mention, .reaction, .pollVote]))
        return (engine.account.postbox.combinedView(keys: [key]) |> map { $0.views[key] as? MessageHistoryThreadIndexView } |> filter { $0?.isLoading == false } |> take(1) |> deliverOnMainQueue |> afterDisposed { withExtendedLifetime(held) {} }).start(next: { [weak self] view in
            guard let self, let view, let peer = view.peer else { return }
            let rows: [Value] = view.items.reversed().compactMap { item in
                guard let data = item.info.get(MessageHistoryThreadData.self), self.hooks.canSend(peer, true, data) else { return nil }
                let info = data.info, iconKey = "\(peerId.toInt64())_\(item.id)_\(info.icon ?? 0)_\(info.iconColor)"
                self.host?.shareRegisterTopicIcon(key: iconKey, fileId: info.icon, title: info.title, iconColor: info.iconColor, isGeneral: item.id == 1)
                return Self.makeRow(id: "topic:\(item.id)", kind: "topic", peerId: String(peerId.toInt64()), threadId: String(item.id), topicMedia: "share:topic:\(iconKey)", title: info.title, tokenTitle: info.title, selectable: false, separator: true)
            }
            update(self.itemsPayload(rows: rows))
        }).dispose
    }

    private func subscribeCommunityChats(peerId: PeerId, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        let held = hooks.analytics(call)()
        engine.account.viewTracker.forceUpdateCachedPeerData(peerId: peerId)
        let linkedIds = engine.data.subscribe(EngineItem.Peer.CachedData(id: peerId))
            |> mapToSignal { ($0 as? CachedCommunityData).map { .single($0.linkedPeers.compactMap { $0.peerId == peerId ? nil : $0.peerId }) } ?? .never() } |> distinctUntilChanged
        let childPeers: Signal<[Peer], NoError> = linkedIds |> mapToSignal { [engine] ids in
            ids.isEmpty ? .single([]) : engine.data.subscribe(EngineDataMap(ids.map { EngineItem.Peer.Peer(id: $0) })) |> map { peers in ids.compactMap { (peers[$0] ?? nil)?._asPeer() } }
        } |> take(1)
        return (childPeers |> deliverOnMainQueue |> afterDisposed { withExtendedLifetime(held) {} }).start(next: { [weak self] peers in
            guard let self, let host = self.host else { return }
            let allowed = peers.filter { !($0 is TelegramCommunity) && host.shareCanPerformToCommunityChild($0) }
            self.communityChildPeerIds[peerId] = Set(allowed.map(\.id))
            host.shareUpdateAvatars(allowed)
            update(self.itemsPayload(rows: allowed.map { self.peerRow(peer: $0) }))
        }).dispose
    }

    private func subscribeFocusedPeers(update: @escaping (Value) -> Void) -> () -> Void {
        let signal = combineLatest(engine.account.postbox.loadedPeerWithId(engine.account.peerId), engine.peers.recentPeers(), engine.peers.recentlySearchedPeers(), hooks.visibility) |> take(1)
            |> mapToSignal { [weak self] user, top, recent, visibility -> Signal<(Peer, RecentPeers, [RecentlySearchedPeer], LoomTelegramReadVisibility, [PeerId: CachedPeerData]), NoError> in
                guard let self else { return .complete() }
                let topIds: [PeerId] = if case let .peers(peers) = top { peers.map(\.id) } else { [] }
                return self.loadPresencesAndSelf(topIds + recent.map(\.peer.peerId)) |> map { (user, top, recent, visibility, $0.2) }
            } |> deliverOnMainQueue
        return subscribeWithPremiumCheck(signal, update: update) { session, values in
            let (user, rawTop, rawRecent, visibility, cachedData) = values
            let recent = rawRecent.filter { visibility.allowsActivity(from: $0.peer.peerId) }
            let top: [Peer] = if case let .peers(peers) = rawTop { peers.filter { visibility.allowsActivity(from: $0.id) } } else { [] }
            var seen: Set<PeerId> = [user.id], entries: [(peer: Peer, rendered: RenderedPeer, section: String)] = []
            if session.host?.shareExcludedPeerIds.contains(user.id.toInt64()) != true { entries.append((user, RenderedPeer(peer: user), "")) }
            for peer in top where session.host?.shareCanDisplayPeer(peer) == true && seen.insert(peer.id).inserted { entries.append((peer, RenderedPeer(peer: peer), "popular")) }
            var recentIds: Set<PeerId> = [user.id]
            for rendered in recent {
                if let peer = rendered.peer.chatMainPeer, session.host?.shareCanDisplayPeer(peer) == true, recentIds.insert(peer.id).inserted { entries.append((peer, rendered.peer, "recent")) }
            }
            return (entries.map(\.peer), Array(seen.union(recentIds)), user.isPremium, true, { premiumIds in
                entries.map { session.peerRow(peer: $0.peer, renderedPeer: $0.rendered, cachedData: cachedData[$0.peer.id], section: $0.section, premiumRequired: premiumIds.contains($0.peer.id)) }
            })
        }
    }

    private func subscribeChatList(folderId: Int32, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        let filter = filtersById[folderId] ?? .allChats
        if case let .filter(id, _, _, _) = filter, id == host?.shareAIFolderId {
            return (aiTargetsSignal() |> deliverOnMainQueue).start(next: { [weak self] targets in
                guard let self else { return }
                let sorted = self.matchingAI(targets, query: "")
                self.host?.shareUpdateAvatars(sorted.map(\.peer))
                update(self.itemsPayload(rows: sorted.map(self.aiRow)))
            }).dispose
        }
        let predicateSig: Signal<ChatListFilterPredicate?, NoError> = (hooks.foldersHost()?.filterPredicates(call) ?? .single({ _ in nil })) |> take(1) |> map { $0(filter) }
        let topIds = (host?.shareTopItems?.items ?? []).compactMap { ($0.peer as? Peer)?.id }
        let fullSignal = combineLatest(predicateSig, hooks.visibility |> take(1))
            |> mapToSignal { [engine] predicate, visibility in
                engine.loomReadTailChatList(groupId: .root, filterPredicate: predicate, count: 50) |> map { (EngineChatList($0.0, accountPeerId: engine.account.peerId), visibility) }
            }
            |> mapToSignal { [weak self] list, visibility -> Signal<(EngineChatList, [PeerId: Any], Peer, LoomTelegramReadVisibility, [PeerId: CachedPeerData]), NoError> in
                guard let self else { return .complete() }
                return self.loadPresencesAndSelf(list.items.map(\.renderedPeer.peerId) + topIds) |> map { (list, $0.0, $0.1, visibility, $0.2) }
            } |> onMainQueue(until: { list, _, _, _, _ in !list.isLoading || !list.items.isEmpty })
        return subscribeWithPremiumCheck(fullSignal, update: update) { session, values in
            guard let host = session.host else { return ([], [], false, true, { _ in [] }) }
            let (list, presences, selfPeer, visibility, cachedData) = values
            var prefixRows: [Value] = [], allPeers: [Peer] = [selfPeer], checkPremiumIds: [PeerId] = [], seen = Set<PeerId>(), sepIndex = 0
            if let addition = host.shareTopItems {
                if !addition.topSeparator.isEmpty { sepIndex += 1; prefixRows.append(Self.makeRow(id: "sep:top:\(sepIndex)", kind: "separator", title: addition.topSeparator, selectable: false, separator: false)) }
                for item in addition.items {
                    guard let peer = item.peer as? Peer else { continue }
                    allPeers.append(peer)
                    prefixRows.append(session.peerRow(peer: peer, presence: item.status ?? "", cachedData: cachedData[peer.id], selectable: addition.selectable))
                }
                if !addition.bottomSeparator.isEmpty { sepIndex += 1; prefixRows.append(Self.makeRow(id: "sep:bot:\(sepIndex)", kind: "separator", title: addition.bottomSeparator, selectable: false, separator: false)) }
            }
            if !host.shareExcludedPeerIds.contains(selfPeer.id.toInt64()), filter == .allChats { seen.insert(selfPeer.id); prefixRows.append(session.peerRow(peer: selfPeer)) }
            let candidates = list.items.reversed().compactMap { item -> (Peer, Peer, RenderedPeer, Peer?, Int32?)? in
                guard let main = item.renderedPeer.peer?._asPeer(), visibility.allowsActivity(from: main.id), let peer = item.renderedPeer.chatMainPeer?._asPeer() else { return nil }
                return (main, peer, Self.renderedPeer(item.renderedPeer), item.renderedPeer.chatOrMonoforumMainPeer?._asPeer(), item.autoremoveTimeout)
            }
            let visibleItems = session.collectEntries(from: candidates, presences: presences, cachedData: cachedData, seen: &seen, allPeers: &allPeers, checkPremiumIds: &checkPremiumIds)
            return (allPeers, checkPremiumIds, selfPeer.isPremium, !list.isLoading, { premiumIds in prefixRows + visibleItems.map { session.renderEntry($0, premiumIds: premiumIds) } })
        }
    }

    private func subscribeSearch(query: String, folderId: Int32, update: @escaping (Value) -> Void) -> () -> Void {
        let isAIFolder: Bool = if case let .filter(id, _, _, _) = (filtersById[folderId] ?? .allChats) { id == host?.shareAIFolderId } else { false }
        let localPeers = engine.contacts.searchTypedPeers(query) |> map { $0.map(Self.renderedPeer) }
        let remotePeers = Signal<([RenderedPeer], Bool), NoError>.single(([], false))
            |> then(Signal<Void, NoError>.single(()) |> delay(0.2, queue: .concurrentDefaultQueue()) |> mapToSignal { [engine] _ in
                engine.contacts.searchRemotePeers(query: query.lowercased()) |> map { ($0.0.map { RenderedPeer(peer: $0.peer) } + $0.1.map { RenderedPeer(peer: $0.peer) }, true) }
            })
        let searchSignal = combineLatest(localPeers, remotePeers, hooks.visibility |> take(1)) |> map { [weak host] local, remoteValue, visibility -> ([RenderedPeer], Bool) in
            let (remote, completed) = remoteValue
            let strangers = (host?.shareFilterStrangers(remote, query: query) ?? []).compactMap { $0 as? RenderedPeer }
            return ((local + remote).filter { visibility.allowsActivity(from: $0.peerId) } + strangers, completed)
        } |> mapToSignal { [weak self] peers, completed -> Signal<([RenderedPeer], [PeerId: Any], Peer, Bool, [PeerId: CachedPeerData]), NoError> in
            guard let self else { return .complete() }
            return self.loadPresencesAndSelf(peers.map(\.peerId)) |> map { (peers, $0.0, $0.1, completed, $0.2) }
        }
        return subscribeWithPremiumCheck(combineLatest(searchSignal, aiTargetsSignal()) |> deliverOnMainQueue, update: update) { session, values in
            guard let host = session.host else { return ([], [], false, true, { _ in [] }) }
            let ((peers, presences, selfPeer, completed, cachedData), aiTargets) = values
            var seen = Set<PeerId>(), allPeers: [Peer] = [selfPeer], checkPremiumIds: [PeerId] = [], prefixRows: [Value] = []
            if (host.shareIsSavedMessagesQuery(query) || peers.contains(where: { $0.peerId == selfPeer.id })), !host.shareExcludedPeerIds.contains(selfPeer.id.toInt64()) {
                seen.insert(selfPeer.id); prefixRows.append(session.peerRow(peer: selfPeer))
            }
            if isAIFolder {
                let matchingAI = session.matchingAI(aiTargets, query: query)
                allPeers.append(contentsOf: matchingAI.map(\.peer))
                prefixRows.append(contentsOf: matchingAI.map(session.aiRow))
            }
            let candidates = peers.compactMap { r -> (Peer, Peer, RenderedPeer, Peer?, Int32?)? in
                guard let main = r.peer, let peer = r.chatMainPeer else { return nil }
                return (main, peer, r, r.chatOrMonoforumMainPeer, nil)
            }
            let foundPeers = session.collectEntries(from: candidates, presences: presences, cachedData: cachedData, seen: &seen, allPeers: &allPeers, checkPremiumIds: &checkPremiumIds)
            return (allPeers, checkPremiumIds, selfPeer.isPremium, completed, { premiumIds in prefixRows + foundPeers.map { session.renderEntry($0, premiumIds: premiumIds) } })
        }
    }

    private func paidMessageStars(_ ids: [PeerId]) -> Signal<[Int64: Int64], NoError> {
        let account = engine.account
        return account.postbox.transaction { tx -> ([Int64: Int64], [PeerId]) in
            var prices: [Int64: Int64] = [:], unresolved: [PeerId] = []
            for id in ids where id != account.peerId {
                guard let peer = tx.getPeer(id) else { continue }
                let cachedData = tx.getPeerCachedData(peerId: id)
                if let price = paidMessagePrice(peer: peer, cachedData: cachedData, isSecretChat: id.namespace == Namespaces.Peer.SecretChat) {
                    prices[id.toInt64()] = price.value
                } else if case .stars(.none)? = localRequirementToContact(peer: peer, cachedData: cachedData), peer.isPremium {
                    unresolved.append(id)
                }
            }
            return (prices, unresolved)
        } |> mapToSignal { [engine] prices, unresolved in
            guard !unresolved.isEmpty else { return .single(prices) }
            return engine.peers.isPremiumRequiredToContact(unresolved) |> take(1) |> timeout(15, queue: .mainQueue(), alternate: .single([:])) |> map { req in
                var prices = prices
                for (id, r) in req { if case let .stars(price) = r, price.value > 0 { prices[id.toInt64()] = price.value } }
                return prices
            }
        }
    }

    static func shareTimestamp(_ local: TimeInterval, _ timeDifference: TimeInterval) -> Int32 {
        Int32(local + timeDifference)
    }

    private func restrictions(_ ids: [PeerId]) -> Signal<([(TelegramChannel, CachedChannelData?)], Set<PeerId>), NoError> {
        let channels = engine.account.postbox.transaction { tx in ids.compactMap { id in (tx.getPeer(id) as? TelegramChannel).map { ($0, tx.getPeerCachedData(peerId: id) as? CachedChannelData) } } }
        return combineLatest(channels, engine.account.postbox.unsentMessageIdsView() |> take(1) |> map { Set($0.ids.map(\.peerId)) })
    }

    static func slowModeFailure(_ peerAndData: [(TelegramChannel, CachedChannelData?)], unsentIds: Set<PeerId>, hasComment: Bool, timestamp: Int32) -> (failedIds: [String], target: String, targetId: String, waitSeconds: Int32?, blocker: String)? {
        var failed: [(peerId: PeerId, waitSeconds: Int32?, target: String, blocker: String)] = []
        for (peer, cached) in peerAndData {
            guard case let .group(info) = peer.info, info.flags.contains(.slowModeEnabled), peer.adminRights == nil, !peer.flags.contains(.isCreator) else { continue }
            if let required = cached?.boostsToUnrestrict, required > 0, let applied = cached?.appliedBoosts, applied >= required { continue }
            if let validUntil = cached?.slowModeValidUntilTimestamp, validUntil > timestamp { failed.append((peer.id, validUntil - timestamp, "token", "slowModeWait")) }
            if hasComment { failed.append((peer.id, nil, "comment", "slowModeComment")) }
            if unsentIds.contains(peer.id) { failed.append((peer.id, nil, "token", "pendingMessages")) }
        }
        guard let last = failed.last else { return nil }
        return (failed.map { String($0.peerId.toInt64()) }, last.target, String(last.peerId.toInt64()), last.waitSeconds, last.blocker)
    }

    func perform(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard let host else { return }
        switch requestAction.fields {
        case .shareCopyLink: if host.shareHasLink { host.shareCopyLink() }
        case .shareLimitReached: host.shareLimitReached()
        case .shareNavigated(let inputKind): host.shareNavigated(inputKind)
        case .shareResetPending: actionDisposable.set(nil); host.shareResetPending()
        case .sharePremiumRequired(let inputPeerId, let inputText, let inputButton):
            if let peerId = Int64(inputPeerId) { host.sharePremiumRequired(peerId: peerId, text: inputText, button: inputButton) }
        case .shareSendToAI(let event, let inputTargetId, let inputComment):
            let ok = Int32(exactly: inputTargetId).map { host.shareSendToAI(targetId: $0, comment: inputComment) } ?? false
            call.send(event, [.string(ok ? "done" : "failed")])
        case .sharePickScheduleDate(let event):
            host.sharePickScheduleDate { call.send(event, [.int($0)]) }
        case .shareShowEmoji(let event, let inputAnchorId):
            host.shareShowEmoji(elementId: inputAnchorId, call: call) { call.send(event, [.string($0), .string($1 ?? "")]) }
        case .shareTooltip(let inputAnchorId, let inputText, let inputTokenId):
            host.shareTooltip(elementId: inputAnchorId, text: inputText, target: inputTokenId, call: call)
        case .shareUpdateMentions(let inputEvent, let inputComment, let inputEntities, let inputSelectedIds, let inputAnchorId):
            let event = inputEvent, peerIds = Self.parsePeerIds(Value.list(inputSelectedIds)).map { $0.toInt64() }
            host.shareUpdateMentions(text: inputComment, entities: Value.list(inputEntities), peerIds: peerIds, anchorId: inputAnchorId, call: call) { call.send(event, [.string($0), $1]) }
        case .shareSelectRecipient(let event, let inputPeerId, let inputThreadId, let inputComment, let inputEntities, let inputActivation):
            guard let peerId = Self.parsePeerId(Value.string(inputPeerId)) else { call.send(event, [.string("failed")]); return }
            let threadId = Int64(inputThreadId), comment = inputComment, entities = Value.list(inputEntities), activation = inputActivation
            guard host.shareIsDelivery else {
                host.shareSelectRecipient(peerId: peerId.toInt64(), threadId: threadId, comment: comment, entities: entities, activation: activation, paidStars: [:], balance: nil) { call.send(event, [.string($0)]) }
                return
            }
            actionDisposable.set((combineLatest(queue: .mainQueue(), paidMessageStars([peerId]), LoomAppDataAccountHooks.balance(hooks.context?.starsContext) |> take(1)) |> take(1)).start(next: { [weak host] paid, stars in
                host?.shareSelectRecipient(peerId: peerId.toInt64(), threadId: threadId, comment: comment, entities: entities, activation: activation, paidStars: paid, balance: stars?.balance.value) { call.send(event, [.string($0)]) }
            }))
        case .shareSubmit(let inputEvent, let inputPeerIds, let inputThreadIds, let inputComment, let inputEntities, let inputMode, let inputScheduleDate, let inputActivation):
            let event = inputEvent, peerIds = Self.parsePeerIds(Value.list(inputPeerIds)), comment = inputComment, entities = Value.list(inputEntities), mode = inputMode, schedule = inputScheduleDate ?? 0, activation = inputActivation
            var threadMap: [Int64: Int64] = [:]
            for (k, v) in inputThreadIds { if let p = Int64(k), let t = Int64(v.text) { threadMap[p] = t } }
            let prices: Signal<[Int64: Int64], NoError> = host.shareIsSelectCallback ? .single([:]) : paidMessageStars(peerIds)
            let now = Self.shareTimestamp(Date().timeIntervalSince1970, hooks.context?.timeDifference ?? 0)
            actionDisposable.set((combineLatest(queue: .mainQueue(), restrictions(peerIds), LoomAppDataAccountHooks.balance(hooks.context?.starsContext) |> take(1), prices) |> take(1)).start(next: { [weak host] rest, stars, paid in
                guard let host else { return }
                let blocked = host.shareIsSelectCallback ? nil : Self.slowModeFailure(rest.0, unsentIds: rest.1, hasComment: !comment.isEmpty, timestamp: now)
                host.shareSubmit(peerIds: peerIds.map { $0.toInt64() }, threadIds: threadMap, comment: comment, entities: entities, mode: mode, scheduleTimestamp: schedule, activation: activation, paidStars: paid, blocked: blocked, restrictionPeerIds: rest.0.map { $0.0.id.toInt64() }, balance: stars?.balance.value) { call.send(event, [$0]) }
            }))
        default: break
        }
    }
}

extension LoomAppDataAccountBackend {
    private func shareSession(_ call: LoomCall) -> LoomShareSession? {
        guard let host = hooks.hostObject("share.host", call) as? any LoomShareHost else { return nil }
        return shareSessions.object(forKey: host) ?? { let s = LoomShareSession(engine: engine, hooks: hooks, host: host); shareSessions.setObject(s, forKey: host); return s }()
    }
    func startShare(_ requestRead: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        shareSession(call)?.observe(requestRead, call, emit) ?? {}
    }
    func performShare(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        shareSession(call)?.perform(requestAction, call)
    }
}
