import Foundation
import HiddenChats
import InAppSettings
import InputView
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

func onMainQueue<T, E>(until isLast: @escaping (T) -> Bool) -> (Signal<T, E>) -> Signal<T, E> {
    { $0 |> take(until: { SignalTakeAction(passthrough: true, complete: isLast($0)) }) |> deliverOnMainQueue }
}

extension ShareHost {
    typealias Blocked = (failedIds: [String], target: String, targetId: String, waitSeconds: Int32?, blocker: String)
    private struct Entry {
        let main: EngineRawPeer, peer: EngineRawPeer, monoforumTitle: String?, presence: PeerStatusStringResult?, autoDeletion: Int32?, cachedData: EngineCachedPeerData?
        var isSecret: Bool { main.id.namespace == Namespaces.Peer.SecretChat }
    }
    private typealias Item = TelegramEngine.EngineData.Item

    private static let rowShape = LoomShape.builder([
        "aiId", "autoDeletion", "avatar", "countsTowardLimit", "hasEmojiStatus", "hasVerificationIcon", "id", "isCommunity", "isFake", "isForum", "isMonoforum", "isPremium", "isScam", "isSelf", "isVerified",
        "kind", "paidStars", "peerId", "photoBadge", "premiumRequired", "section", "selectable", "separator", "status", "statusActive", "threadId", "title", "tokenTitle", "topicMedia",
    ])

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

    private var aiTargets: Signal<[ShareAITarget], NoError> { shareAIContent(share) != nil ? ShareAITargets.list?(context) ?? .single([]) : .single([]) }
    private var visibility: Signal<HiddenChatsVisibility, NoError> { HiddenChatsContext.context(for: context.account).visibility }

    private func itemsPayload(rows: [Value], ready: Bool = true) -> Value {
        let childrenMap = Dictionary(uniqueKeysWithValues: communityChildPeerIds.map { (String($0.key.toInt64()), Value.list($0.value.map { .string(String($0.toInt64())) })) })
        return .record(["ready": .bool(ready || !rows.isEmpty), "rows": .list(rows), "communityChildren": .record(childrenMap)])
    }

    private func aiRow(_ target: ShareAITarget) -> Value {
        let info = display(target.peer._asPeer())
        return Self.makeRow(id: "ai:\(target.id)", kind: "ai", aiId: Int(target.id), avatar: target.peer.id.avatarName, title: info.title, tokenTitle: info.tokenTitle, status: target.status, photoBadge: target.badge ? "card" : "", selectable: false, separator: true)
    }

    private func secretRow(peer: EngineRawPeer, secretPeerId: EnginePeer.Id) -> Value {
        let info = display(peer), idStr = String(secretPeerId.toInt64())
        return Self.makeRow(id: "secret:\(idStr)", kind: "secret", peerId: idStr, avatar: peer.id.avatarName, title: info.title, tokenTitle: info.tokenTitle, isSelf: peer.id == context.peerId, selectable: true, countsTowardLimit: info.countsTowardLimit)
    }

    private func peerRow(peer: EngineRawPeer, monoforumTitle: String? = nil, presence: PeerStatusStringResult? = nil, autoDeletion: Int32? = nil, cachedData: EngineCachedPeerData? = nil, section: String = "", selectable: Bool = true, premiumRequired: Bool = false) -> Value {
        let info = display(peer, monoforumTitle: monoforumTitle, presence: presence, autoDeletion: autoDeletion)
        let idStr = String(peer.id.toInt64()), isSelf = peer.id == context.peerId
        return Self.makeRow(
            id: "peer:\(idStr)", kind: "peer", peerId: idStr, avatar: peer.id.avatarName,
            title: info.title, tokenTitle: info.tokenTitle, status: info.status, statusActive: info.statusActive, autoDeletion: autoDeletion,
            isScam: peer.isScam, isFake: peer.isFake, isPremium: peer.isPremium, hasEmojiStatus: peer.emojiStatus != nil, hasVerificationIcon: peer.verificationIconFileId != nil,
            isSelf: isSelf, isVerified: peer.isVerified, paidStars: isSelf ? 0 : Int(paidMessagePrice(peer: peer, cachedData: cachedData, isSecretChat: false)?.value ?? 0),
            section: section, selectable: selectable, isCommunity: peer is TelegramCommunity,
            isForum: info.isForum, isMonoforum: peer.isMonoForum, premiumRequired: premiumRequired, countsTowardLimit: info.countsTowardLimit
        )
    }

    private func loadPresencesAndSelf(_ peerIds: [EnginePeer.Id]) -> Signal<([EnginePeer.Id: PeerStatusStringResult], EngineRawPeer, [EnginePeer.Id: EngineCachedPeerData]), NoError> {
        let engine = context.engine, statusTheme = PeerStatusStringTheme(activeTheme.colors), unique = Array(Set(peerIds))
        let facts = engine.data.get(EngineDataMap(unique.map { Item.Peer.RenderedPeer(id: $0) }), EngineDataMap(unique.map { Item.Peer.Presence(id: $0) }), EngineDataMap(unique.map { Item.Peer.CachedData(id: $0) })) |> mapToSignal { values in
            engine.data.get(EngineDataMap(values.2.values.flatMap { (($0 as? CachedGroupData)?.participants?.participants ?? []).map { Item.Peer.Presence(id: $0.peerId) } })) |> map { (values.0, values.1, values.2, $0) }
        }
        return combineLatest(facts, engine.loadedPeer(context.peerId) |> map { $0._asPeer() }) |> take(1) |> map { [context] values, selfPeer in
            var presences: [EnginePeer.Id: PeerStatusStringResult] = [:]
            for case let (id, rendered?) in values.0 {
                let cached = values.2[id] ?? nil
                let main = rendered.chatMainPeer, peer = (main?._asPeer() as? TelegramChannel)?.isMonoForum == true ? rendered.chatOrMonoforumMainPeer : main
                presences[id] = stringStatus(peer: peer, presence: values.1[id] ?? nil, participantPresences: ((cached as? CachedGroupData)?.participants?.participants ?? []).compactMap { values.3[$0.peerId] ?? nil }, memberCount: (cached as? CachedChannelData)?.participantsSummary.memberCount, timeDifference: context.timeDifference, theme: statusTheme)
            }
            return (presences, selfPeer, values.2.compactMapValues { $0 })
        }
    }

    private func subscribeWithPremiumCheck<T>(_ signal: Signal<T, NoError>, update: @escaping (Value) -> Void, build: @escaping (ShareHost, T) -> (allPeers: [EngineRawPeer], checkPremiumIds: [EnginePeer.Id], isSelfPremium: Bool, ready: Bool, rows: (Set<EnginePeer.Id>) -> [Value])) -> () -> Void {
        let premiumDisposable = MetaDisposable()
        let disposable = signal.start(next: { [weak self] value in
            guard let self else { return }
            let spec = build(self, value)
            self.avatars.update(spec.allPeers)
            update(self.itemsPayload(rows: spec.rows([]), ready: spec.ready))
            guard !spec.isSelfPremium, !spec.checkPremiumIds.isEmpty else { premiumDisposable.set(nil); return }
            premiumDisposable.set((self.context.engine.peers.isPremiumRequiredToContact(spec.checkPremiumIds) |> deliverOnMainQueue).startStrict(next: { [weak self] map in
                let required = Set(map.keys)
                if let self, !required.isEmpty { update(self.itemsPayload(rows: spec.rows(required), ready: spec.ready)) }
            }))
        })
        return { disposable.dispose(); premiumDisposable.dispose() }
    }

    private func collectEntries(from candidates: [(main: EngineRawPeer, peer: EngineRawPeer, monoforumTitle: String?, mono: EngineRawPeer?, autoDeletion: Int32?)], presences: [EnginePeer.Id: PeerStatusStringResult], cachedData: [EnginePeer.Id: EngineCachedPeerData], seen: inout Set<EnginePeer.Id>, allPeers: inout [EngineRawPeer], checkPremiumIds: inout [EnginePeer.Id]) -> [Entry] {
        var entries: [Entry] = []
        for c in candidates where !seen.contains(c.main.id) && canDisplaySharePeer(c.main, share: share) {
            seen.insert(c.main.id)
            allPeers.append(c.peer)
            if let mono = c.mono { allPeers.append(mono) }
            if c.main.id.namespace != Namespaces.Peer.SecretChat && c.main.id != context.peerId { checkPremiumIds.append(c.main.id) }
            entries.append(Entry(main: c.main, peer: c.peer, monoforumTitle: c.monoforumTitle, presence: presences[c.peer.id], autoDeletion: c.autoDeletion, cachedData: cachedData[c.main.id]))
        }
        return entries
    }

    private func renderEntry(_ item: Entry, premiumIds: Set<EnginePeer.Id>) -> Value {
        item.isSecret ? secretRow(peer: item.peer, secretPeerId: item.main.id)
            : peerRow(peer: item.main, monoforumTitle: item.monoforumTitle, presence: item.presence, autoDeletion: item.autoDeletion, cachedData: item.cachedData, premiumRequired: premiumIds.contains(item.main.id))
    }

    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ send: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        let engine = context.engine, emit = { (value: Value) in send(LoomAppDataUpdate(value)) }
        switch read.fields {
        case .shareFolders:
            guard share.hasFolders else { filtersById = [0: .allChats]; emit(.record(["ready": .bool(true), "folders": .list([])])); return {} }
            return (combineLatest(chatListFilterPreferences(engine: engine), aiTargets |> map { !$0.isEmpty } |> distinctUntilChanged) |> deliverOnMainQueue).start(next: { [weak self] filters, hasTargets in
                guard let self else { return }
                filtersById = [0: .allChats]
                let records: [Value] = ShareAITargets.tabs(filters.list, hasTargets: hasTargets).map { tab in
                    self.filtersById[tab.folderId] = tab
                    guard case let .filter(_, title, _, _) = tab else { return .record(["id": .int(Int(tab.folderId))]) }
                    return .record(["id": .int(Int(tab.folderId)), "title": .string(title.text), "entities": ChatTextRecords.records(title.entities, associatedMedia: [:]), "animated": .bool(title.enableAnimations)])
                }
                emit(.record(["ready": .bool(true), "folders": .list(records)]))
            }).dispose
        case .shareDefaults:
            let ids = share.defaultSelectedIds, selfPeerId = context.peerId
            var seen = Set<EnginePeer.Id>()
            let prefix = (share.additionTopItems?.items ?? []).map(\.peer).filter { ids.contains($0.id) && seen.insert($0.id).inserted }
            let missing = ids.filter { !seen.contains($0) }
            let lookup: Signal<[EnginePeer.Id: EnginePeer?], NoError> = missing.isEmpty ? .single([:]) : engine.data.get(EngineDataMap(missing.map { Item.Peer.Peer(id: $0) }))
            return (lookup |> deliverOnMainQueue).start(next: { [weak self] fetched in
                guard let self else { return }
                let peers = prefix + missing.compactMap { (fetched[$0] ?? nil)?._asPeer() }
                let list: [Value] = peers.map { peer in
                    let info = self.display(peer)
                    return .record(["id": .string(String(peer.id.toInt64())), "isSelf": .bool(peer.id == selfPeerId), "title": .string(info.tokenTitle), "countsTowardLimit": .bool(info.countsTowardLimit)])
                }
                emit(.record(["ready": .bool(true), "selected": .list(list)]))
            }).dispose
        case .shareItems(let query, let focused, let inputFolderId, let kind, let inputDestinationPeerId, let mono, let multiple, let chatLimit):
            let folderId = Int32(inputFolderId), peerId = Int64(inputDestinationPeerId).map(EnginePeer.Id.init)
            if !query.isEmpty { analyticsForwardJourney?.searchUsed(if: true) }
            let scope = peerId.map { "\(kind):\($0.toInt64())" } ?? ""
            let update: (Value) -> Void = { payload in
                guard case var .record(fields) = payload else { emit(payload); return }
                fields["query"] = .string(query)
                fields["scope"] = .string(scope); emit(.record(fields))
            }
            if kind == "forum", let peerId { return subscribeForumTopics(peerId: peerId, isMonoforum: mono, update: update) }
            if kind == "community", let peerId { return subscribeCommunityChats(peerId: peerId, update: update) }
            if query.isEmpty { return (!multiple && focused) ? subscribeFocusedPeers(update: update) : subscribeChatList(folderId: folderId, limit: Int(chatLimit), update: update) }
            return subscribeSearch(query: query, folderId: folderId, update: update)
        default: return nil
        }
    }

    private func subscribeForumTopics(peerId: EnginePeer.Id, isMonoforum: Bool, update: @escaping (Value) -> Void) -> () -> Void {
        let signal = context.engine.messages.threadList(peerId: peerId, isMonoforum: isMonoforum) |> filter { !$0.isLoading } |> take(1) |> deliverOnMainQueue
        return origin.preservingPresentation(signal).start(next: { [weak self] list in
            guard let self else { return }
            var peerUpdates: [EngineRawPeer] = []
            let rows: [Value] = list.items.reversed().compactMap { item in
                guard let peer = item.renderedPeer.peer?._asPeer() else { return nil }
                if isMonoforum {
                    guard case let .chatList(threadPeerId) = item.id, peer.canSendMessage(true) else { return nil }
                    peerUpdates.append(peer)
                    let title = self.display(peer).title, threadId = threadPeerId.toInt64()
                    return Self.makeRow(id: "topic:\(threadId)", kind: "topic", peerId: String(peerId.toInt64()), threadId: String(threadId), avatar: peer.id.avatarName, title: title, tokenTitle: title, selectable: false, separator: true)
                }
                guard case let .forum(threadId) = item.id, let data = item.threadData, peer.canSendMessage(true, threadData: data) else { return nil }
                let info = data.info, iconKey = "\(peerId.toInt64())_\(threadId)_\(info.icon ?? 0)_\(info.iconColor)"
                self.topicIcons[iconKey] = TopicIcon(fileId: info.icon, title: info.title, iconColor: info.iconColor, isGeneral: threadId == 1)
                return Self.makeRow(id: "topic:\(threadId)", kind: "topic", peerId: String(peerId.toInt64()), threadId: String(threadId), topicMedia: "share:topic:\(iconKey)", title: info.title, tokenTitle: info.title, selectable: false, separator: true)
            }
            if !peerUpdates.isEmpty { self.avatars.update(peerUpdates) }
            update(self.itemsPayload(rows: rows))
        }).dispose
    }

    private func subscribeCommunityChats(peerId: EnginePeer.Id, update: @escaping (Value) -> Void) -> () -> Void {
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
            update(self.itemsPayload(rows: allowed.map { self.peerRow(peer: $0) }))
        }).dispose
    }

    private func subscribeFocusedPeers(update: @escaping (Value) -> Void) -> () -> Void {
        let engine = context.engine
        let signal = combineLatest(engine.loadedPeer(context.peerId) |> map { $0._asPeer() }, engine.peers.recentPeers(), engine.peers.recentlySearchedPeers(), visibility) |> take(1)
            |> mapToSignal { [weak self] user, top, recent, visibility -> Signal<(EngineRawPeer, RecentPeers, [RecentlySearchedPeer], HiddenChatsVisibility, [EnginePeer.Id: EngineCachedPeerData]), NoError> in
                guard let self else { return .complete() }
                let topIds: [EnginePeer.Id] = if case let .peers(peers) = top { peers.map(\.id) } else { [] }
                return self.loadPresencesAndSelf(topIds + recent.map(\.peer.peerId)) |> map { (user, top, recent, visibility, $0.2) }
            } |> deliverOnMainQueue
        return subscribeWithPremiumCheck(signal, update: update) { session, values in
            let (user, rawTop, rawRecent, visibility, cachedData) = values
            let recent = rawRecent.filter { visibility.allowsActivity(from: $0.peer.peerId) }
            let top: [EngineRawPeer] = if case let .peers(peers) = rawTop { peers.filter { visibility.allowsActivity(from: $0.id) } } else { [] }
            var seen: Set<EnginePeer.Id> = [user.id], entries: [(peer: EngineRawPeer, monoforumTitle: String?, section: String)] = []
            if canDisplaySharePeer(user, share: session.share) { entries.append((user, nil, "")) }
            for peer in top where canDisplaySharePeer(peer, share: session.share) && seen.insert(peer.id).inserted { entries.append((peer, nil, "popular")) }
            var recentIds: Set<EnginePeer.Id> = [user.id]
            for rendered in recent {
                if let peer = rendered.peer.chatMainPeer, canDisplaySharePeer(peer, share: session.share), recentIds.insert(peer.id).inserted { entries.append((peer, rendered.peer.chatOrMonoforumMainPeer?.displayTitle, "recent")) }
            }
            return (entries.map(\.peer), Array(seen.union(recentIds)), user.isPremium, true, { premiumIds in
                entries.map { session.peerRow(peer: $0.peer, monoforumTitle: $0.monoforumTitle, cachedData: cachedData[$0.peer.id], section: $0.section, premiumRequired: premiumIds.contains($0.peer.id)) }
            })
        }
    }

    private func subscribeChatList(folderId: Int32, limit: Int, update output: @escaping (Value) -> Void) -> () -> Void {
        var moreAfter = 0
        let update: (Value) -> Void = {
            if case let .record(fields) = $0 { output(.record(fields.merging(["moreAfter": .int(moreAfter)]) { $1 })) }
        }
        let filter = filtersById[folderId] ?? .allChats
        if ShareAITargets.isFolder(filter) {
            return (aiTargets |> deliverOnMainQueue).start(next: { [weak self] targets in
                guard let self else { return }
                let sorted = ShareAITargets.matching(targets, query: "")
                self.avatars.update(sorted.map { $0.peer._asPeer() })
                update(self.itemsPayload(rows: sorted.map(self.aiRow)))
            }).dispose
        }
        let predicateSig = (context as? SidebarUIEnvironment).map { visibleFolders($0, account: context.account) |> take(1) |> map { chatListFilterPredicate(for: $0.shown(filter), communityCategories: $0.categories) } } ?? .single(nil)
        let topIds = (share.additionTopItems?.items ?? []).map(\.peer.id)
        let fullSignal = combineLatest(predicateSig, visibility |> take(1))
            |> mapToSignal { [engine = context.engine] predicate, visibility in
                engine.loomReadTailChatList(groupId: .root, filterPredicate: predicate, count: limit) |> map { (EngineChatList($0.0, accountPeerId: engine.account.peerId), visibility) }
            }
            |> mapToSignal { [weak self] list, visibility -> Signal<(EngineChatList, [EnginePeer.Id: PeerStatusStringResult], EngineRawPeer, HiddenChatsVisibility, [EnginePeer.Id: EngineCachedPeerData]), NoError> in
                guard let self else { return .complete() }
                return self.loadPresencesAndSelf(list.items.map(\.renderedPeer.peerId) + topIds) |> map { (list, $0.0, $0.1, visibility, $0.2) }
            } |> onMainQueue(until: { list, _, _, _, _ in !list.isLoading || !list.items.isEmpty })
        return subscribeWithPremiumCheck(fullSignal, update: update) { session, values in
            let (list, presences, selfPeer, visibility, cachedData) = values
            moreAfter = list.hasEarlier ? limit : 0
            var prefixRows: [Value] = [], allPeers: [EngineRawPeer] = [selfPeer], checkPremiumIds: [EnginePeer.Id] = [], seen = Set<EnginePeer.Id>(), sepIndex = 0
            if let addition = session.share.additionTopItems {
                let colors = session.activeTheme.colors
                if !addition.topSeparator.isEmpty { sepIndex += 1; prefixRows.append(Self.makeRow(id: "sep:top:\(sepIndex)", kind: "separator", title: addition.topSeparator, selectable: false, separator: false)) }
                for item in addition.items {
                    allPeers.append(item.peer)
                    prefixRows.append(session.peerRow(peer: item.peer, presence: PeerStatusStringResult(title: item.peer.displayTitle, status: item.status ?? "", theme: .init(titleColor: colors.text, statusColor: colors.grayText)), cachedData: cachedData[item.peer.id], selectable: addition.selectable))
                }
                if !addition.bottomSeparator.isEmpty { sepIndex += 1; prefixRows.append(Self.makeRow(id: "sep:bot:\(sepIndex)", kind: "separator", title: addition.bottomSeparator, selectable: false, separator: false)) }
            }
            if filter == .allChats, canDisplaySharePeer(selfPeer, share: session.share) { seen.insert(selfPeer.id); prefixRows.append(session.peerRow(peer: selfPeer)) }
            let candidates = list.items.reversed().compactMap { item -> (EngineRawPeer, EngineRawPeer, String?, EngineRawPeer?, Int32?)? in
                guard let main = item.renderedPeer.peer?._asPeer(), visibility.allowsActivity(from: main.id), let peer = item.renderedPeer.chatMainPeer?._asPeer() else { return nil }
                let mono = item.renderedPeer.chatOrMonoforumMainPeer?._asPeer()
                return (main, peer, mono?.displayTitle, mono, item.autoremoveTimeout)
            }
            let visibleItems = session.collectEntries(from: candidates, presences: presences, cachedData: cachedData, seen: &seen, allPeers: &allPeers, checkPremiumIds: &checkPremiumIds)
            return (allPeers, checkPremiumIds, selfPeer.isPremium, !list.isLoading, { premiumIds in prefixRows + visibleItems.map { session.renderEntry($0, premiumIds: premiumIds) } })
        }
    }

    private func subscribeSearch(query: String, folderId: Int32, update: @escaping (Value) -> Void) -> () -> Void {
        let isAIFolder = ShareAITargets.isFolder(filtersById[folderId] ?? .allChats), engine = context.engine
        let localPeers = engine.contacts.searchTypedPeers(query)
        let remotePeers = Signal<([EngineRenderedPeer], Bool), NoError>.single(([], false))
            |> then(Signal<Void, NoError>.single(()) |> delay(0.2, queue: .concurrentDefaultQueue()) |> mapToSignal { [engine] _ in
                engine.contacts.searchRemotePeers(query: query.lowercased()) |> map { ($0.0.map { EngineRenderedPeer(peer: $0.peer) } + $0.1.map { EngineRenderedPeer(peer: $0.peer) }, true) }
            })
        let searchSignal = combineLatest(localPeers, remotePeers, visibility |> take(1)) |> map { [weak self] local, remoteValue, visibility -> ([EngineRenderedPeer], Bool) in
            let (remote, completed) = remoteValue
            let strangers = self?.strangers(remote, query: query) ?? []
            return ((local + remote).filter { visibility.allowsActivity(from: $0.peerId) } + strangers, completed)
        } |> mapToSignal { [weak self] peers, completed -> Signal<([EngineRenderedPeer], [EnginePeer.Id: PeerStatusStringResult], EngineRawPeer, Bool, [EnginePeer.Id: EngineCachedPeerData]), NoError> in
            guard let self else { return .complete() }
            return self.loadPresencesAndSelf(peers.map(\.peerId)) |> map { (peers, $0.0, $0.1, completed, $0.2) }
        }
        return subscribeWithPremiumCheck(combineLatest(searchSignal, aiTargets) |> deliverOnMainQueue, update: update) { session, values in
            let ((peers, presences, selfPeer, completed, cachedData), aiTargets) = values
            var seen = Set<EnginePeer.Id>(), allPeers: [EngineRawPeer] = [selfPeer], checkPremiumIds: [EnginePeer.Id] = [], prefixRows: [Value] = []
            if (query.isSavedMessagesText || peers.contains(where: { $0.peerId == selfPeer.id })), canDisplaySharePeer(selfPeer, share: session.share) {
                seen.insert(selfPeer.id); prefixRows.append(session.peerRow(peer: selfPeer))
            }
            if isAIFolder {
                let matchingAI = ShareAITargets.matching(aiTargets, query: query)
                allPeers.append(contentsOf: matchingAI.map { $0.peer._asPeer() })
                prefixRows.append(contentsOf: matchingAI.map(session.aiRow))
            }
            let candidates = peers.compactMap { r -> (EngineRawPeer, EngineRawPeer, String?, EngineRawPeer?, Int32?)? in
                guard let main = r.peer?._asPeer(), let peer = r.chatMainPeer?._asPeer() else { return nil }
                let mono = r.chatOrMonoforumMainPeer?._asPeer()
                return (main, peer, mono?.displayTitle, mono, nil)
            }
            let foundPeers = session.collectEntries(from: candidates, presences: presences, cachedData: cachedData, seen: &seen, allPeers: &allPeers, checkPremiumIds: &checkPremiumIds)
            return (allPeers, checkPremiumIds, selfPeer.isPremium, completed, { premiumIds in prefixRows + foundPeers.map { session.renderEntry($0, premiumIds: premiumIds) } })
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
