import Foundation
import HiddenChats
import InputDataUI
import LoomCore; import LoomTelegramAPI; import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages

final class StoryAlbumPicker: LoomAppDataHost, LoomScreenLibrary {
    private let context: any AccountContextProtocol, peerId: PeerId, folderId: Int64, list: PeerStoryListContext, album: PeerStoryListContext
    private let apply: ([EngineStoryItem], [EngineStoryItem]) -> Void
    private let tiles: StoryTileImages, images: LoomImageSource, lifetime = StorySourceLifetime()
    private weak var window: PlatformWindow?
    private var listState: StoryListContextState?, albumState: StoryListContextState?
    private var requested = Set<AnyHashable>(), submitted = false

    init(context: any AccountContextProtocol, window: PlatformWindow, folderId: Int64, peerId: PeerId, listContext: PeerStoryListContext?, albumContext: PeerStoryListContext?, callback: @escaping ([EngineStoryItem], [EngineStoryItem]) -> Void) {
        let thumbnails = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        (self.context, self.window, self.folderId, self.peerId, apply) = (context, window, folderId, peerId, callback)
        list = listContext ?? PeerStoryListContext(account: context.account, peerId: peerId, isArchived: false, folderId: nil)
        album = albumContext ?? PeerStoryListContext(account: context.account, peerId: peerId, isArchived: false, folderId: folderId)
        (tiles, images) = (StoryTileImages(account: context.account, thumbnails: thumbnails), StoryTiles.TileThumbnails(thumbnails))
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.images = images
        if let window { screen.state["backingScale"] = .double(Double(window.backingScaleFactor)) }
    }

    func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("storyAlbum") { self }
        lifetime.observer = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.windowDidChangeBacking), object: window, queue: .main) { [weak window, weak screen] _ in
            if let window { screen?.set("backingScale", .double(Double(window.backingScaleFactor))) }
        }
    }

    func close() { lifetime.stop() }

    private var ready: Bool {
        guard folderId > 0, Int32(exactly: folderId) != nil, let listState, let albumState else { return false }
        return !listState.isCached && !albumState.isCached && albumState.loadMoreToken == nil
            && listState.peerReference?.id == peerId && albumState.peerReference?.id == peerId
    }

    func observe(_: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        let work = DisposableSet()
        var visible = true
        let publish = { [weak self] in if let self, !self.submitted { update(visible ? self.record : .null) } }
        work.add((HiddenChatsContext.context(for: context.account).visibility |> deliverOnMainQueue).start(next: { [peerId, own = context.peerId] visibility in
            visible = peerId == own || visibility.isVisible(peerId)
            publish()
        }))
        work.add((list.state |> deliverOnMainQueue).start(next: { [weak self] state in
            self?.listState = state
            publish()
        }))
        work.add((album.state |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self, !self.submitted else { return }
            if state.isCached && self.albumState?.isCached == false { self.requested.removeAll() }
            self.albumState = state
            publish()
            if !self.submitted, self.albumState == state, !state.isCached, !state.isLoading,
               let token = state.loadMoreToken, self.requested.insert(token).inserted { self.album.loadMore() }
        }))
        return work.dispose
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        switch request.fields {
        case .loadAlbumStories: if !submitted { list.loadMore() }
        case .retryAlbumStories: retry()
        case let .submitAlbumStories(add, remove): call.send("submitted", [submit(add, remove) ? "done" : "wait"])
        default: break
        }
    }

    private func retry(missing: Bool = false) {
        guard !submitted else { return }
        if listState?.isCached != false || (missing && listState?.loadMoreToken != nil), listState?.isLoading != true { list.loadMore() }
        if !submitted, let albumState, !albumState.isLoading, let token = albumState.loadMoreToken {
            requested.insert(token)
            album.loadMore()
        }
    }

    private func key(_ item: StoryListContextState.Item) -> String { StoryTiles.key(item.id.peerId, item.id.id) }

    private func submit(_ add: [String], _ remove: [String]) -> Bool {
        guard !submitted else { return false }
        var available: [String: EngineStoryItem] = [:]
        for item in (albumState?.items ?? []) + (listState?.items ?? []) where item.id.peerId == peerId { available[key(item)] = item.storyItem }
        func story(_ id: String) -> EngineStoryItem? {
            guard let item = available[id], item.id > 0, !item.isPending, id == StoryTiles.key(peerId, item.id) else { return nil }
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
            return ["peerId": value.peerReference.map { .int(Int($0.id.toInt64())) } ?? .null,
                    "isCached": .bool(value.isCached), "isLoading": .bool(value.isLoading), "hasMore": .bool(value.loadMoreToken != nil)]
        }
        var data: LoomRecord = ["folderId": .int(Int(folderId)), "peerId": .int(Int(peerId.toInt64())), "list": page(listState), "album": page(albumState), "items": []]
        if ready, let listState, let albumState {
            if let peer = listState.peerReference { data["items"] = tiles.rows(listState.items, album: peer) }
            data["albumIds"] = .list(albumState.items.filter { $0.id.peerId == peerId }.map { .string(key($0)) })
            data["albumTotal"] = .int(max(0, albumState.totalCount))
        }
        return .record(data)
    }
}
