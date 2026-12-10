import AppKit
import AppAnalytics
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import MediaFetchPolicy
import MediaFileSaving
import MediaSenderTypes
import TelegramUtils
import TGUIKit

struct SelectStoryState: Equatable {
    var folderId: Int64
    var peerId: PeerId
    var listState: PeerStoryListContext.State?
    var albumState: PeerStoryListContext.State?
    var perRowCount: Int = 3
    var desiredMembership: [Int32: Bool] = [:]
    var selectionOrder: [Int32] = []
    var isSubmitted = false
    var isClosed = false

    var isReady: Bool {
        guard folderId > 0, Int32(exactly: folderId) != nil, let listState, let albumState else { return false }
        return !listState.isCached && !albumState.isCached && albumState.loadMoreToken == nil
            && listState.peerReference?.id == peerId && albumState.peerReference?.id == peerId
    }

    func isMember(_ id: Int32) -> Bool {
        return self.albumState?.items.contains(where: { $0.id.peerId == peerId && $0.id.id == id }) == true
    }

    func selected(_ story: EngineStoryItem) -> Bool {
        return self.desiredMembership[story.id] ?? self.isMember(story.id)
    }

    var selectedCount: Int {
        var count = max(0, self.albumState?.totalCount ?? 0)
        for (id, selected) in self.desiredMembership {
            let member = self.isMember(id)
            if selected && !member { count += 1 }
            if !selected && member { count -= 1 }
        }
        return max(0, count)
    }

    mutating func toggle(_ storyId: StoryId, limit: Int) -> Bool {
        guard self.isReady, !self.isSubmitted, !self.isClosed, storyId.peerId == self.peerId,
              let story = self.listState?.items.first(where: { $0.id == storyId })?.storyItem,
              story.id == storyId.id, story.id > 0, !story.isPending else { return false }
        let selected = !self.selected(story)
        if selected && self.selectedCount >= max(0, limit) { return true }
        self.desiredMembership[story.id] = selected
        if !self.selectionOrder.contains(story.id) { self.selectionOrder.append(story.id) }
        return false
    }

    func currentStory(_ id: Int32) -> EngineStoryItem? {
        return self.listState?.items.first(where: { $0.id.peerId == peerId && $0.id.id == id })?.storyItem
            ?? self.albumState?.items.first(where: { $0.id.peerId == peerId && $0.id.id == id })?.storyItem
    }

    var needsSelectionPage: Bool {
        guard self.isReady, self.listState?.loadMoreToken != nil else { return false }
        return self.selectionOrder.contains(where: { id in
            self.desiredMembership[id] != self.isMember(id) && self.currentStory(id) == nil
        })
    }

    mutating func reconcileSelection() {
        guard self.isReady else { return }
        self.selectionOrder = self.selectionOrder.filter { id in
            if let story = self.currentStory(id) {
                return story.id == id && story.id > 0 && !story.isPending
            }
            return self.listState?.loadMoreToken != nil
        }
        let retainedIds = Set(self.selectionOrder)
        self.desiredMembership = self.desiredMembership.filter { retainedIds.contains($0.key) }
    }

    func changes() -> (added: [EngineStoryItem], removed: [EngineStoryItem])? {
        guard self.isReady, !self.isSubmitted, !self.isClosed else { return nil }
        var added: [EngineStoryItem] = []
        var removed: [EngineStoryItem] = []
        for id in self.selectionOrder {
            guard let selected = self.desiredMembership[id], selected != self.isMember(id) else { continue }
            guard let story = self.currentStory(id), story.id == id, story.id > 0, !story.isPending else { return nil }
            if selected { added.append(story) } else { removed.append(story) }
        }
        return (added, removed)
    }
}

enum SelectStoryLoomLibrary {
    private final class Session {
        let disposables = DisposableSet()
        var listRequestedTokens = Set<AnyHashable>()
        var albumRequestedTokens = Set<AnyHashable>()
        var listWasCached = true
        var albumWasCached = true
        var publish: (() -> Void)?

        deinit {
            disposables.dispose()
        }
    }

    static func make(context: any AccountContextProtocol, window: NSWindow, folderId: Int64, peerId: PeerId, listContext: PeerStoryListContext?, albumContext: PeerStoryListContext?, callback: @escaping ([EngineStoryItem], [EngineStoryItem]) -> Void) -> (libraries: LoomLibraries, images: LoomImageSource) {
        let libraries = LoomLibraries([LoomTelegramLibraries.storySelect])
        let thumbnails = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        let images = StoryFoundListLoomLibrary.TileThumbnails(thumbnails)
        let listContext = listContext ?? PeerStoryListContext(account: context.account, peerId: peerId, isArchived: false, folderId: nil)
        let albumContext = albumContext ?? PeerStoryListContext(account: context.account, peerId: peerId, isArchived: false, folderId: folderId)
        let limit = max(0, Int(context.appConfiguration.getGeneralValue("stories_album_stories_limit", orElse: 1000)))
        let stateValue = Atomic(value: SelectStoryState(folderId: folderId, peerId: peerId))
        let session = Session()

        let updateState: ((SelectStoryState) -> SelectStoryState) -> Void = { f in
            _ = stateValue.modify(f)
            session.publish?()
        }

        let loadSelectionPage: () -> Void = { [weak listContext] in
            let state = stateValue.with { $0 }
            if !state.isClosed, !state.isSubmitted, state.needsSelectionPage, state.listState?.isLoading == false,
               let token = state.listState?.loadMoreToken, session.listRequestedTokens.insert(token).inserted {
                listContext?.loadMore()
            }
        }

        let retry: () -> Void = { [weak listContext, weak albumContext] in
            let state = stateValue.with { $0 }
            guard !state.isClosed, !state.isSubmitted else { return }
            if state.listState?.isCached != false || state.needsSelectionPage, state.listState?.isLoading != true {
                if let token = state.listState?.loadMoreToken { session.listRequestedTokens.insert(token) }
                listContext?.loadMore()
            }
            let current = stateValue.with { $0 }
            if !current.isClosed, !current.isSubmitted, let albumState = current.albumState, !albumState.isLoading, let token = albumState.loadMoreToken {
                session.albumRequestedTokens.insert(token)
                albumContext?.loadMore()
            }
        }

        libraries.implementSource("storySelect.state") { [weak window] _, _, update in
            session.publish = {
                let state = stateValue.with { $0 }
                update(record(state, account: context.account, thumbnails: thumbnails, backingScale: window?.backingScaleFactor))
            }
            if let window {
                let observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeBackingPropertiesNotification, object: window, queue: .main) { [weak session = session] _ in
                    session?.publish?()
                }
                session.disposables.add(ActionDisposable { NotificationCenter.default.removeObserver(observer) })
            }
            session.disposables.add((listContext.state |> deliverOnMainQueue).start(next: { listState in
                guard !stateValue.with({ $0.isClosed || $0.isSubmitted }) else { return }
                if listState.isCached && !session.listWasCached { session.listRequestedTokens.removeAll() }
                session.listWasCached = listState.isCached
                updateState { current in
                    var current = current
                    current.listState = listState
                    current.reconcileSelection()
                    return current
                }
                loadSelectionPage()
            }))
            session.disposables.add((albumContext.state |> deliverOnMainQueue).start(next: { [weak albumContext = albumContext] albumState in
                guard !stateValue.with({ $0.isClosed || $0.isSubmitted }) else { return }
                if albumState.isCached && !session.albumWasCached { session.albumRequestedTokens.removeAll() }
                session.albumWasCached = albumState.isCached
                updateState { current in
                    var current = current
                    current.albumState = albumState
                    current.reconcileSelection()
                    return current
                }
                if !stateValue.with({ $0.isClosed || $0.isSubmitted || $0.albumState != albumState }), !albumState.isCached, !albumState.isLoading,
                   let token = albumState.loadMoreToken, session.albumRequestedTokens.insert(token).inserted {
                    albumContext?.loadMore()
                }
                loadSelectionPage()
            }))
            session.publish?()
            return {
                _ = stateValue.modify { current in
                    var current = current
                    current.isClosed = true
                    return current
                }
                session.publish = nil
                session.disposables.dispose()
            }
        }

        libraries.implementAction("storySelect.toggle") { args, call in
            guard args.count > 1, let storyId = storyId(args[1].text, peerId: peerId) else { return }
            var failedToAdd = false
            updateState { current in
                var current = current
                failedToAdd = current.toggle(storyId, limit: limit)
                return current
            }
            if failedToAdd { call.send(args[0].text, []) }
        }

        libraries.implementAction("storySelect.submit") { args, call in
            let event = args.first?.text ?? ""
            let state = stateValue.with { $0 }
            guard !state.isClosed, !state.isSubmitted else { return }
            guard let changes = state.changes() else {
                retry()
                call.send(event, [.string("wait")])
                return
            }
            guard changes.added.isEmpty || state.selectedCount <= limit else {
                call.send(event, [.string("limit")])
                return
            }
            updateState { current in
                var current = current
                current.isSubmitted = true
                return current
            }
            callback(changes.added, changes.removed)
            call.send(event, [.string("done")])
        }

        libraries.implementAction("storySelect.retry") { _, _ in
            retry()
        }

        libraries.implementAction("storySelect.loadMore") { [weak listContext] _, _ in
            if !stateValue.with({ $0.isClosed || $0.isSubmitted }) { listContext?.loadMore() }
        }

        return (libraries, images)
    }

    static func record(_ state: SelectStoryState, account: Account?, thumbnails: LoomMediaImages?, backingScale: CGFloat?) -> Value {
        func page(_ value: PeerStoryListContext.State?) -> Value {
            guard let value else { return .null }
            return .record([
                "peerId": value.peerReference.map { .int(Int($0.id.toInt64())) } ?? .null,
                "isCached": .bool(value.isCached),
                "isLoading": .bool(value.isLoading),
                "hasMore": .bool(value.loadMoreToken != nil),
            ])
        }

        var data: [String: Value] = [
            "folderId": .int(Int(state.folderId)),
            "peerId": .int(Int(state.peerId.toInt64())),
            "list": page(state.listState),
            "album": page(state.albumState),
            "items": .list([]),
        ]
        guard state.isReady, let listState = state.listState, let albumState = state.albumState, let peerReference = listState.peerReference else {
            return .record(data)
        }

        let albumStoryIds = Set(albumState.items.lazy.filter { $0.id.peerId == state.peerId }.map { $0.id.id })
        var images: [String: LoomMediaImages.Item] = [:]
        let items: [Value] = listState.items.map { item in
            let story = item.storyItem
            let id = key(item.id)
            let media = story.media._asMedia()
            let file = media as? TelegramMediaFile
            let image = media as? TelegramMediaImage
            let reference = item.peer.flatMap { peer -> PeerReference? in
                peer.id == item.id.peerId ? PeerReference(peer._asPeer()) : nil
            } ?? peerReference
            if let account, let thumbnail = StoryFoundListLoomLibrary.thumbnail(account: account, storyId: story.id, peer: reference, image: image, file: file) {
                images[id] = thumbnail
            }
            return .record([
                "id": .string(id),
                "hasThumbnail": .bool(images[id] != nil || account == nil),
                "duration": file.map { .double($0.videoDuration) } ?? .null,
                "streamable": .bool(file?.isStreamable == true),
                "date": .string(stringForFullDate(timestamp: story.timestamp)),
                "live": .bool(image?.video != nil),
                "views": .string(story.views.map { $0.seenCount.prettyNumber } ?? ""),
                "spokenDuration": StoryMediaGrid.accessibilityDuration(story).map(Value.string) ?? .null,
                "seenCount": story.views.map { .int($0.seenCount) } ?? .null,
                "albumMember": .bool(albumStoryIds.contains(story.id)),
                "membershipOverride": state.desiredMembership[story.id].map(Value.bool) ?? .null,
            ])
        }
        thumbnails?.update(images)
        data["items"] = .list(items)
        data["backingScale"] = backingScale.map { .double(Double($0)) } ?? .null
        return .record(data)
    }

    static func key(_ id: StoryId) -> String {
        LoomMediaImages.key(MessageId(peerId: id.peerId, namespace: 0, id: id.id))
    }

    private static func storyId(_ key: String, peerId: PeerId) -> StoryId? {
        let parts = key.split(separator: "_")
        guard parts.count == 3, let raw = Int64(parts[0]), parts[1] == "0", let id = Int32(parts[2]), PeerId(raw) == peerId else { return nil }
        return StoryId(peerId: peerId, id: id)
    }
}
