import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    public typealias StoryImages = ([(String, StoryListContextState.Item, PeerReference)]) -> [(thumbnail: Bool, duration: Double?, streamable: Bool, author: String)]
    static func storyItems(_ items: [StoryListContextState.Item], album: PeerReference? = nil, grid: (owner: PeerId, pinned: Set<Int32>)? = nil, images: StoryImages) -> Value {
        var revisions: [StoryId: [StoryListContextState.Item]] = [:], seen = Set<String>()
        let rows = items.compactMap { item -> (String, StoryListContextState.Item, PeerReference)? in
            let id = "\(item.id.peerId.toInt64())_0_\(item.id.id)"
            let reference = item.peer.flatMap { $0.id == item.id.peerId ? PeerReference($0._asPeer()) : nil }
            guard let peer = reference ?? album, album != nil || seen.insert(id).inserted else { return nil }
            if grid != nil {
                if revisions[item.id]?.contains(item) == true { return nil }
                revisions[item.id, default: []].append(item)
            }
            return (id, item, peer)
        }
        let media = images(rows)
        return .list(rows.enumerated().map { index, row in
            let (id, item, _) = row, story = item.storyItem, details = media.indices.contains(index) ? media[index] : nil
            let live = Value.bool((story.media._asMedia() as? TelegramMediaImage)?.video != nil)
            let views = story.views.map { Value.int($0.seenCount) } ?? .null
            if let grid {
                let audience: Value = switch story.privacy?.base {
                case .closeFriends?: "closeFriends"
                case .contacts?: "contacts"
                case .nobody?: "nobody"
                case .everyone?: "everyone"
                case nil: .null
                }
                return [ "id": .string(id), "storyId": .integer(story.id), "art": .string(details?.thumbnail == true ? "storyTile:" + id : ""),
                    "seconds": details?.duration.map { .int(Int($0)) } ?? .null,
                    "own": .bool(grid.owner == item.id.peerId), "audience": audience, "pinned": .bool(grid.pinned.contains(story.id)),
                    "streamable": .bool(details?.streamable == true), "live": live, "timestamp": .integer(story.timestamp), "seenCount": views]
            }
            var data: LoomRecord = ["id": .string(id), "hasThumbnail": .bool(details?.thumbnail ?? false),
                "duration": details?.duration.map(Value.double) ?? .null, "streamable": .bool(details?.streamable ?? false), "timestamp": .integer(story.timestamp)]
            if let album {
                data["live"] = live
                data["seenCount"] = views
                data["selectable"] = .bool(item.id.peerId == album.id && story.id > 0 && !story.isPending)
            } else {
                data["peerId"] = .peerKey(item.id.peerId)
                data["author"] = .string(details?.author ?? "")
                data["views"] = views
                data["privacyBase"] = story.privacy.map { .integer($0.base.rawValue) } ?? .null
                data["livePhoto"] = live
            }
            return .record(data)
        })
    }

    struct StorySearch {
        let list: SearchStoryListContext, tiles: StoryImages
        func records(_ items: [StoryListContextState.Item]) -> Value { LoomAppDataAccountBackend.storyItems(items, images: tiles) }
    }
    public func storySearch(source: SearchStoryListContext.Source, existing: SearchStoryListContext?, tiles: @escaping StoryImages) -> (key: String, list: SearchStoryListContext, close: () -> Void) {
        let list = existing ?? SearchStoryListContext(account: engine.account, source: source)
        let (key, close) = register(\.storySearches, StorySearch(list: list, tiles: tiles))
        return (key, list, close)
    }
    public func storyAlbum(peerId: PeerId, folderId: Int64, list: PeerStoryListContext?, album: PeerStoryListContext?, tiles: @escaping StoryImages, submit: @escaping ([EngineStoryItem], [EngineStoryItem]) -> Void) -> (key: String, close: () -> Void) {
        let key = UUID().uuidString
        storyAlbums[key] = StoryAlbum(
            peerId: peerId, folderId: folderId, list: list ?? PeerStoryListContext(account: engine.account, peerId: peerId, isArchived: false, folderId: nil),
            album: album ?? PeerStoryListContext(account: engine.account, peerId: peerId, isArchived: false, folderId: folderId), tiles: tiles, apply: submit)
        return (key, { [weak self] in self?.storyAlbums.removeValue(forKey: key) })
    }

    final class StoryAlbum {
        let peerId: PeerId
        private let folderId: Int64, list: PeerStoryListContext, album: PeerStoryListContext, tiles: StoryImages
        private let apply: ([EngineStoryItem], [EngineStoryItem]) -> Void
        private var listState: StoryListContextState?, albumState: StoryListContextState?
        private var requested = Set<AnyHashable>(), submitted = false
        init(peerId: PeerId, folderId: Int64, list: PeerStoryListContext, album: PeerStoryListContext, tiles: @escaping StoryImages, apply: @escaping ([EngineStoryItem], [EngineStoryItem]) -> Void) {
            (self.peerId, self.folderId, self.list, self.album) = (peerId, folderId, list, album)
            (self.tiles, self.apply) = (tiles, apply)
        }
        private var ready: Bool {
            guard folderId > 0, Int32(exactly: folderId) != nil, let listState, let albumState else { return false }
            return !listState.isCached && !albumState.isCached && albumState.loadMoreToken == nil
                && listState.peerReference?.id == peerId && albumState.peerReference?.id == peerId
        }
        var updates: AppDataSignal {
            Signal { [weak self] subscriber in
                guard let self else { return EmptyDisposable }
                let work = DisposableSet()
                let publish = { [weak self] in if let self, !self.submitted { subscriber.putNext(LoomAppDataUpdate(self.record)) } }
                work.add((self.list.state |> deliverOnMainQueue).start(next: { [weak self] state in
                    self?.listState = state
                    publish()
                }))
                work.add((self.album.state |> deliverOnMainQueue).start(next: { [weak self] state in
                    guard let self, !self.submitted else { return }
                    if state.isCached && self.albumState?.isCached == false { self.requested.removeAll() }
                    self.albumState = state
                    publish()
                    if !self.submitted, self.albumState == state, !state.isCached, !state.isLoading,
                       let token = state.loadMoreToken, self.requested.insert(token).inserted { self.album.loadMore() }
                }))
                publish()
                return work
            }
        }
        func loadMore() { if !submitted { list.loadMore() } }
        func retry(missing: Bool = false) {
            guard !submitted else { return }
            if listState?.isCached != false || (missing && listState?.loadMoreToken != nil), listState?.isLoading != true { list.loadMore() }
            if !submitted, let albumState, !albumState.isLoading, let token = albumState.loadMoreToken {
                requested.insert(token)
                album.loadMore()
            }
        }
        private func key(_ item: StoryListContextState.Item) -> String { "\(item.id.peerId.toInt64())_0_\(item.id.id)" }
        func submit(_ add: [String], _ remove: [String]) -> Bool {
            guard !submitted else { return false }
            var available: [String: EngineStoryItem] = [:]
            for item in (albumState?.items ?? []) + (listState?.items ?? []) where item.id.peerId == peerId { available[key(item)] = item.storyItem }
            func story(_ id: String) -> EngineStoryItem? {
                guard let item = available[id], item.id > 0, !item.isPending, id == "\(peerId.toInt64())_0_\(item.id)" else { return nil }
                return item
            }
            let added = add.compactMap(story), removed = remove.compactMap(story)
            guard ready, added.count == add.count, removed.count == remove.count else {
                retry(missing: true)
                return false
            }
            submitted = true
            apply(added, removed)
            return true
        }
        private var record: Value {
            func page(_ value: StoryListContextState?) -> Value {
                guard let value else { return .null }
                return [ "peerId": value.peerReference.map { .int(Int($0.id.toInt64())) } ?? .null,
                    "isCached": .bool(value.isCached), "isLoading": .bool(value.isLoading), "hasMore": .bool(value.loadMoreToken != nil)]
            }
            var data: LoomRecord = ["folderId": .int(Int(folderId)), "peerId": .int(Int(peerId.toInt64())), "list": page(listState), "album": page(albumState), "items": []]
            if ready, let listState, let albumState {
                if let peer = listState.peerReference { data["items"] = LoomAppDataAccountBackend.storyItems(listState.items, album: peer, images: tiles) }
                data["albumIds"] = .list(albumState.items.filter { $0.id.peerId == peerId }.map { .string(key($0)) })
                data["albumTotal"] = .int(max(0, albumState.totalCount))
            }
            return .record(data)
        }
    }

    struct StoryEditor { let state: (@escaping (Value) -> Void) -> () -> Void, peers: ([Peer]) -> Void }
    public func storyEditor(state: @escaping (@escaping (Value) -> Void) -> () -> Void, peers: @escaping ([Peer]) -> Void) -> (String, () -> Void) {
        return register(\.storyEditors, StoryEditor(state: state, peers: peers))
    }
    func storyMentions(_ editor: StoryEditor, query: String?) -> AppDataSignal {
        guard let query else { return .single(.emptyUpdate) }
        let source: Signal<[Peer], NoError>
        if query.isEmpty {
            source = engine.peers.recentPeers() |> map { recent in
                guard case let .peers(peers) = recent else { return [] }
                return peers
            }
        } else { source = engine.contacts.searchTypedPeers(query) |> map { $0.compactMap { $0.peer?._asPeer() } } }
        return combineLatest(source, hooks.visibility) |> deliverOnMainQueue |> map { peers, visibility in
            let visible = peers.filter { visibility.isVisible($0.id) }
            editor.peers(visible)
            let rows: [Value] = visible.map { ["id": .peerKey($0.id), "username": .string($0.addressName ?? ""), "user": .bool($0 is TelegramUser)] }
            return LoomAppDataUpdate(["query": .string(query), "peers": .list(rows)], native: visible)
        }
    }
    public typealias StoryMediaData = (key: String, close: () -> Void, peer: Signal<EnginePeer?, NoError>, pin: ([Int32]) -> Signal<Never, UpdatePinnedToTopStoriesError>,
        archive: ([Int32: EngineStoryItem], Bool) -> Signal<Never, UpdateStoriesArePinnedError>, delete: ([Int32]) -> Signal<Never, DeleteStoriesError>,
        addFolder: (PeerStoryListContext, String, [EngineStoryItem], @escaping (Int64?) -> Void) -> Disposable,
        renameFolder: (PeerStoryListContext, Int64, String, @escaping (Bool) -> Void) -> Disposable,
        removeFolder: (PeerStoryListContext, Int64, @escaping (Bool) -> Void) -> Disposable,
        updateFolder: (PeerStoryListContext, Int64, [EngineStoryItem], [Int32], @escaping (Bool) -> Void) -> Disposable,
        reorder: (PeerStoryListContext, [Int64], @escaping (Bool) -> Void) -> Disposable,
        previews: () -> Signal<(peer: PeerReference, [(folder: StoryListContext.State.Folder, item: EngineStoryItem?)]), NoError>,
        folder: (Int64) -> PeerStoryListContext)
    public func storyMedia(peerId: PeerId, archived: Bool, panel: AppValueSignal, bar: AppValueSignal, albums: AppValueSignal,
        grid: Signal<(LoomRecord, [StoryListContextState.Item], PeerReference?, Set<Int32>), NoError>, tiles: @escaping StoryImages,
        pending: AppValueSignal, setPinned: @escaping ([Int32], [Int32], @escaping () -> Void) -> Void,
        archiveSelected: @escaping (@escaping () -> Void) -> Void, deleteToken: @escaping () -> String?,
        deleteSelection: @escaping ([Int32], String) -> Void, mutationToken: @escaping () -> String?,
        deleteAlbum: @escaping (Int64, String) -> Void, reorderAlbums: @escaping (Int64, Int64) -> Void,
        storyAction: @escaping (String, String, @escaping () -> Void) -> Void, list: @escaping () -> StoryListContext?
    ) -> StoryMediaData {
        let engine = self.engine, key = UUID().uuidString
        let records = grid |> map { metadata, items, peer, pinned -> Value in
            var data = metadata
            data["items"] = Self.storyItems(peer == nil ? [] : items, album: peer, grid: (engine.account.peerId, pinned), images: tiles)
            return .record(data)
        }
        let signals: [LoomAppDataRead: AppValueSignal] = [.mediaPanel: panel, .mediaBar: bar, .mediaGrid: records, .mediaAlbums: albums, .mediaPending: pending]
        storyMediaSources[key] = StoryMediaSource(signals: signals) { request, call in
            func ids(_ values: [Int]) -> [Int32] { values.compactMap(Int32.init(exactly:)) }
            switch request.fields {
            case .mediaSetPinned(_, let event, let pinned, let deselect): setPinned(ids(pinned), ids(deselect)) { call.send(event, []) }
            case .mediaArchiveSelected(_, let event): archiveSelected { call.send(event, []) }
            case .mediaPrepareDeleteStories(_, let event, let selection): if let token = deleteToken() { call.send(event, [.list(selection.map(Value.int)), .string(token)]) }
            case .mediaDeleteStories(_, let selection, let token): deleteSelection(ids(selection), token)
            case .mediaPrepareDelete(_, let event, let id): if let token = mutationToken() { call.send(event, [.int(id), .string(token)]) }
            case .mediaDeleteAlbum(_, let id, let token): deleteAlbum(Int64(id), token)
            case .mediaReorderAlbums(_, let from, let to): reorderAlbums(Int64(from), Int64(to))
            case .mediaStoryAction(_, let action, let id): storyAction(action, id) { call.send("archived", []) }
            default: break
            }
        }
        return (key, { [weak self] in self?.storyMediaSources.removeValue(forKey: key) }, engine.data.subscribe(EngineItem.Peer.Peer(id: peerId)),
                { engine.messages.updatePinnedToTopStories(peerId: peerId, ids: $0) }, { engine.messages.updateStoriesArePinned(peerId: peerId, ids: $0, isPinned: $1) },
                { engine.messages.deleteStories(peerId: peerId, ids: $0) }, { $0.addFolder(title: $1, items: $2, completion: $3) },
                { $0.renameFolder(id: $1, title: $2, completion: $3) }, { $0.removeFolder(id: $1, completion: $2) },
                { $0.updateFolderStories(id: $1, added: $2, removed: $3, completion: $4) }, { $0.reorderFolders(ids: $1, completion: $2) },
                { PeerStoryListContext.folderPreviews(peerId: peerId, account: engine.account) },
                { PeerStoryListContext(account: engine.account, peerId: peerId, isArchived: archived, folderId: $0) })
    }

    struct StoryMediaSource { let signals: [LoomAppDataRead: AppValueSignal], perform: (LoomActionRequest, LoomCall) -> Void }
    public func resolveStory(_ id: StoryId) -> Signal<StoryId?, NoError> {
        engine.storedStoryId(id) |> mapToSignal { [engine] existing in
            if let existing { return .single(existing) }
            return engine.messages.refreshStories(peerId: id.peerId, ids: [id.id]) |> map { _ -> StoryId? in } |> then(engine.storedStoryId(id))
        }
    }
    public typealias StoryPlayback = (
        key: String, close: () -> Void, viewers: (PeerId, EngineStoryItem) -> EngineStoryViewListContext,
        message: (MessageId) -> Signal<Bool, GetMessagesError>, peer: (PeerId) -> Signal<(EnginePeer, String), NoError>,
        link: (PeerId, Int32) -> Signal<String?, NoError>, delete: (PeerId, Int32) -> Signal<Never, DeleteStoriesError>,
        pin: (PeerId, EngineStoryItem) -> Signal<Never, UpdateStoriesArePinnedError>, react: (PeerId, EngineStoryItem, MessageReaction.Reaction?) -> Void,
        stealth: () -> Void, archive: (PeerId, Bool) -> Void, opened: (MessageId) -> Void)
    public func storyViewer(state: @escaping (@escaping (Value) -> Void) -> () -> Void, dispatch: @escaping (String, String) -> Void) -> StoryPlayback {
        let session = LiveSession(state: state, dispatch: dispatch)
        let (key, close) = register(\.openStories, session), engine = engine
        return (key, close, { peerId, story in
            let views = story.views ?? .init(seenCount: 0, reactedCount: 0, forwardCount: 0, seenPeers: [], reactions: [], hasList: false)
            let list = engine.messages.storyViewList(peerId: peerId, id: story.id, views: views, listMode: .everyone, sortMode: peerId.namespace == Namespaces.Peer.CloudChannel ? .repostsFirst : .reactionsFirst)
            list.loadMore()
            return list
        }, { id in
            session.run(.viewerMessage, engine.messages.getMessagesLoadIfNecessary([id]) |> mapToSignal { result -> Signal<Bool, GetMessagesError> in
                if case let .result(messages) = result { return .single(!messages.isEmpty) }
                return .never()
            })
        }, { id in
            session.run(.viewerPeer, engine.data.subscribe(EngineItem.Peer.Peer(id: id), EngineItem.Peer.AboutText(id: id))
            |> take(1) |> mapToSignal { peer, about -> Signal<(EnginePeer, String), NoError> in
                guard let peer else { return .complete() }
                if case let .known(text) = about { return .single((peer, text ?? "")) }
                return .single((peer, ""))
            })
        }, { session.run(.viewerLink, engine.messages.exportStoryLink(peerId: $0, id: $1)) },
        { session.run(.viewerDelete, engine.messages.deleteStories(peerId: $0, ids: [$1])) },
        { session.run(.viewerPin, engine.messages.updateStoriesArePinned(peerId: $0, ids: [$1.id: $1], isPinned: !$1.isPinned)) }, { id, story, reaction in
            session.send(.viewerReact) { _ = engine.messages.setStoryReaction(peerId: id, id: story.id, reaction: reaction, previousReaction: story.myReaction).start() }
        }, { session.send(.viewerStealth) { _ = engine.messages.enableStoryStealthMode().start() } },
        { id, hidden in session.send(.viewerArchive) { engine.peers.updatePeerStoriesHidden(id: id, isHidden: hidden) } },
        { id in session.send(.viewerOpenPost) { engine.feed.reportEvent(peerId: id.peerId, messageId: id.id, action: .openPost, surface: .story) } })
    }
}
