import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    public typealias ViewerImages = ([(String, EngineStoryViewListContext.Item)]) -> [String: (title: String, short: String, avatar: String, ring: String?, preview: String?, mark: String?, width: Int)]
    public func storyViewers(peerId: PeerId, story: EngineStoryItem, isChannel: Bool, premium: Bool, timestamp: Int, list: EngineStoryViewListContext, images: @escaping ViewerImages, visible: @escaping () -> [PeerId], storyBlocks: @escaping () -> BlockedPeersContext?, name: @escaping (Peer) -> String) -> (key: String, close: () -> Void) {
        return register(\.viewerSources, StoryAudience(engine: engine, hooks: hooks, peerId: peerId, story: story, isChannel: isChannel, premium: premium, timestamp: timestamp, list: list, images: images, visible: visible, storyBlocks: storyBlocks, name: name))
    }

    final class StoryAudience {
        private let engine: TelegramEngine, hooks: LoomAppDataAccountHooks, peerId: PeerId
        private let story: EngineStoryItem, isChannel: Bool, list: EngineStoryViewListContext, images: ViewerImages, visible: () -> [PeerId]
        private let storyBlocks: () -> BlockedPeersContext?, name: (Peer) -> String
        private var active: EngineStoryViewListContext?, lastPage: EngineStoryViewListContext.State?
        private var peers = Set<PeerId>(), refreshed = Set<PeerId>()
        private let lookup = MetaDisposable()
        let stats: Value
        init(engine: TelegramEngine, hooks: LoomAppDataAccountHooks, peerId: PeerId, story: EngineStoryItem, isChannel: Bool, premium: Bool, timestamp: Int, list: EngineStoryViewListContext, images: @escaping ViewerImages, visible: @escaping () -> [PeerId], storyBlocks: @escaping () -> BlockedPeersContext?, name: @escaping (Peer) -> String) {
            (self.engine, self.hooks, self.peerId, self.story) = (engine, hooks, peerId, story)
            (self.isChannel, self.list, self.images, self.visible) = (isChannel, list, images, visible)
            (self.storyBlocks, self.name) = (storyBlocks, name)
            stats = .record(["channel": .bool(isChannel), "premium": .bool(premium), "timestamp": .int(timestamp), "expiresAt": .integer(story.expirationTimestamp),
                "audience": story.privacy.map { .integer($0.base.rawValue) } ?? .null, "views": story.views.map { views in
                    .record(["seen": .int(views.seenCount), "reacted": .int(views.reactedCount), "forwarded": .int(views.forwardCount)])
                } ?? .null])
        }
        deinit { lookup.dispose() }
        func loadMore() {
            refresh(peers.intersection(visible()))
            active?.loadMore()
        }
        private func refresh(_ ids: Set<PeerId>) {
            guard !ids.isEmpty else { return }
            engine.account.viewTracker.refreshStoryStatsForPeerIds(peerIds: Array(ids))
        }
        func page(mode filter: String, sort order: String, query: String) -> AppDataSignal {
            let mode: EngineStoryViewListContext.ListMode = filter == "contacts" ? .contacts : .everyone
            let defaultSort: EngineStoryViewListContext.SortMode = isChannel ? .repostsFirst : .reactionsFirst, sort: EngineStoryViewListContext.SortMode
            switch order {
            case "recent": sort = .recentFirst
            case "reposts": sort = .repostsFirst
            case "reactions": sort = .reactionsFirst
            default: sort = defaultSort
            }
            let active: EngineStoryViewListContext
            if mode == .everyone && sort == defaultSort && query.isEmpty { active = list } else {
                let views = story.views ?? .init(seenCount: 0, reactedCount: 0, forwardCount: 0, seenPeers: [], reactions: [], hasList: false)
                active = engine.messages.storyViewList(peerId: peerId, id: story.id, views: views, listMode: mode, sortMode: sort, searchQuery: query.isEmpty ? nil : query, parentSource: query.isEmpty ? list : (self.active ?? list))
            }
            self.active = active
            let previous = lastPage
            let pages = active.state |> deliverOnMainQueue |> map { [weak self] state -> (EngineStoryViewListContext.State, Bool)? in
                guard let self else { return nil }
                if state.loadMoreToken != nil { self.active?.loadMore() }
                let pending = state.items.isEmpty && state.loadMoreToken != nil
                if !pending || state.totalCount == 0 { lastPage = state; return (state, pending) }
                return previous.map { ($0, true) }
            }
            return combineLatest(pages, hooks.visibility) |> deliverOnMainQueue |> mapToSignal { [weak self] page, visibility -> AppDataSignal in
                guard let self, let (state, pending) = page else { return .single(.emptyUpdate) }
                let items = state.items.filter { visibility.allowsActivity(from: $0.peer.id) }, keys = Set(items.map { self.menuKey($0.peer.id) })
                guard !keys.isEmpty else { return .single(self.records([], state: state, pending: pending, views: nil)) }
                return engine.loomProfileViews(keys: Array(keys)) |> deliverOnMainQueue
                |> map { [weak self] views in self?.records(items, state: state, pending: pending, views: views) ?? .emptyUpdate }
            }
        }
        private func menuKey(_ peerId: PeerId) -> PostboxViewKey { .peer(peerId: peerId, components: [.cachedData]) }
        private func records(_ items: [EngineStoryViewListContext.Item], state: EngineStoryViewListContext.State, pending: Bool, views: CombinedView?) -> LoomAppDataUpdate {
            var kinds: [String: String] = [:], entries: [(String, EngineStoryViewListContext.Item)] = [], records: [Value] = []
            for item in items {
                let peer = item.peer._asPeer(), peerId = String(peer.id.toInt64())
                let kind: String, suffix: String
                switch item {
                case .view: (kind, suffix) = ("view", "")
                case let .repost(repost): (kind, suffix) = ("repost", "-\(repost.story.id)")
                case let .forward(forward): (kind, suffix) = ("forward", "-\(forward.message.id.namespace)-\(forward.message.id.id)")
                }
                let id = "\(kind)-\(peerId)\(suffix)"
                if kinds.updateValue(kind, forKey: id) == nil { entries.append((id, item)) }
            }
            let details = images(entries)
            for (id, item) in entries {
                let peer = item.peer, info = details[id], view = views?.views[menuKey(peer.id)] as? PeerView, cached = view?.cachedData as? CachedUserData
                let reaction: Value, builtinReaction: Bool
                switch item.reaction {
                case .builtin(let text): (reaction, builtinReaction) = (.string(text), true)
                case let .custom(fileId): (reaction, builtinReaction) = (.string(String(fileId)), false)
                case .stars: (reaction, builtinReaction) = ("stars", false)
                case nil: (reaction, builtinReaction) = (.null, false)
                }
                records.append(.record(["id": .string(id), "kind": .string(kinds[id] ?? ""), "peerId": .peerKey(peer.id),
                    "name": .string(info?.title ?? ""), "shortName": .string(info?.short ?? ""),
                    "timestamp": .integer(item.timestamp), "avatar": .string(info?.avatar ?? ""),
                    "ringImage": info?.ring.map(Value.string) ?? .null, "preview": info?.preview.map(Value.string) ?? .null,
                    "reaction": reaction, "builtinReaction": .bool(builtinReaction), "premium": .bool(peer.isPremium),
                    "mark": info?.mark.map(Value.string) ?? .null, "markWidth": .int(info?.width ?? 0), "menu": cached.map { cached in
                        .record(["hidesStories": .bool(cached.flags.contains(.isBlockedFromStories)), "blocked": .bool(cached.isBlocked),
                                 "contact": .bool(view?.peerIsContact == true)])
                    } ?? .null]))
            }
            peers = Set(items.map { $0.peer.id })
            let missing = peers.subtracting(refreshed)
            refreshed.formUnion(missing)
            refresh(missing)
            return LoomAppDataUpdate(["rows": .list(records), "total": .int(state.totalCount), "loaded": .int(state.items.count), "pending": .bool(pending)])
        }
        func update(_ id: PeerId, action: String, event: String, call: LoomCall) {
            guard peers.contains(id) else { return }
            let signal = engine.loomProfileView(peerId: id) |> take(1) |> deliverOnMainQueue
            lookup.set(signal.start(next: { [weak self] view in
                guard let self, peers.contains(id), let peer = view.peers[id], let cached = view.cachedData as? CachedUserData else { return }
                switch action {
                case "show" where cached.flags.contains(.isBlockedFromStories): _ = storyBlocks()?.remove(peerId: id).start()
                case "hide" where !cached.flags.contains(.isBlockedFromStories): _ = storyBlocks()?.add(peerId: id).start()
                case "delete" where view.peerIsContact: _ = engine.contacts.deleteContactPeerInteractively(peerId: id).start()
                case "unblock" where !view.peerIsContact && cached.isBlocked: _ = hooks.context?.blockedPeersContext.remove(peerId: id).start()
                case "block" where !view.peerIsContact && !cached.isBlocked: _ = hooks.context?.blockedPeersContext.add(peerId: id).start()
                default: return
                }
                call.send(event, [.string(action), .string(name(peer))])
            }))
        }
    }
}
