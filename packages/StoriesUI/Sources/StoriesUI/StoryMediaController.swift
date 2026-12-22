import Foundation
import FoundationUtils
import FeatureNavigation
import LoomAppKit; import ColorEquality
import TelegramCore
import SwiftSignalKit
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils
import InputDataUI
import AppAnalytics
import LoomCore
import LoomUI



private struct State: Equatable {
    static let allStories: Int64 = -1

    struct Preview: Equatable {
        struct Folder: Equatable {
            var folder: StoryListContext.State.Folder
            var item: EngineStoryItem?
        }
        var peer: PeerReference
        var folder: [Folder]
    }

    var state: PeerStoryListContext.State? { collectionStates[selectedCollection] ?? mainState }
    var mainState: PeerStoryListContext.State? { collectionStates[State.allStories] }

    func contains(collectionId: Int64, story: EngineStoryItem) -> Bool {
        if let album = collectionStates[collectionId] {
            if album.items.contains(where: { $0.id.id == story.id }) { return true }
            if !album.isCached, album.loadMoreToken == nil { return false }
        }
        let currentStory = mainState?.items.first(where: { $0.id.id == story.id })?.storyItem ?? story
        return currentStory.folderIds?.contains(collectionId) == true
    }

    var selected: Set<StoryId>? = nil
    var peer: EnginePeer?
    var collectionStates: [Int64: PeerStoryListContext.State] = [:]
    var onStage: Bool = false
    var profileTheme: StoryMediaColors?
    var previews: Preview?
    var folders: [PeerStoryListContext.State.Folder] = []
    var selectedCollection: Int64 = State.allStories

    func access(_ accountPeerId: PeerId) -> Bool {
        peer?.id == accountPeerId || peer?._asPeer().groupAccess.canManageStories == true
    }

    var selectedFolder: PeerStoryListContext.State.Folder? {
        folders.first { $0.id == selectedCollection }
    }
}

public final class StoryMediaSession<Context: AccountContextProtocol> {
    private let context: Context
    private let isEmbeddedInProfile: Bool
    private weak var screen: LoomScreenController?
    private var window: Window? { screen?.window }
    private var panel: LoomScreenController?

    private let actionsDisposable = DisposableSet()
    private let storyMutation = StoryMutation()
    private let pendingStory = ValuePromise<Value>(.null, ignoreRepeated: true)

    private func pendingAction(_ action: String, story: Int32? = nil, album: Int64? = nil) -> (Bool) -> Void {
        { [pendingStory] active in
            pendingStory.set(active ? .record(["action": .string(action), "story": story.map { .int(Int($0)) } ?? .null, "album": album.map { .int(Int($0)) } ?? .null]) : .null)
        }
    }
    private var deleteStoriesConfirmationGeneration = UUID()
    private let collectionMutation = StoryMutation()
    private var collectionMutationGeneration = UUID()
    private let collectionsDisposable = DisposableDict<Int64>()
    private var collectionsContexts:[Int64: PeerStoryListContext] = [:]

    private let peerId: EnginePeer.Id
    private let standalone: Bool
    private let isArchived: Bool
    private var statePromise: ValuePromise<State> = ValuePromise(ignoreRepeated: true)
    private var stateValue: Atomic<State> = Atomic(value: State())
    private let listContext: StoryListContext
    private let archiveContext: PeerStoryListContext?
    
    public var onRefreshParent: (() -> Void)?
    
    private var peerListContext: PeerStoryListContext? {
        return listContext as? PeerStoryListContext
    }
    
    public var currentContext: StoryListContext {
        let folderId = self.stateValue.with { $0.selectedCollection }
        if folderId == State.allStories {
            return self.listContext
        } else {
            return collectionsContexts[folderId] ?? self.listContext
        }
    }

    
    public var parentToggleSelection: (()->Void)?
    public var onSelectionChanged: ((Bool) -> Void)?

    private func updateState(_ update: (inout State) -> Void) {
        statePromise.set(stateValue.modify { state in
            var updated = state
            update(&updated)
            return updated
        })
    }

    
    private var barController: LoomScreenController?
    private var albumsController: LoomScreenController?
    private let grid: StoryGridImages
    private var source: StoryMediaData?

    private var isMy: Bool { peerId == context.peerId || isArchived }
    private var maxPinLimit: Int32 { context.appConfiguration.getGeneralValue("stories_pinned_to_top_count_max", orElse: 3) }
    private var foldersLimit: Int32 { context.appConfiguration.getGeneralValue("stories_albums_limit", orElse: 16) }

    private func makeEmbeddedLoom(id: String, frame: NSRect, session: String) -> LoomScreenController? {
        guard let controller = StoryMediaLoomController(id: id, context: context, session: session) else { return nil }
        bind(controller)
        controller.isEmbeddedPage = true
        controller.loadViewIfNeeded(frame)
        return controller
    }

    private func mediaSession() -> String? {
        if let source { return source.key }
        let isArchived = self.isArchived
        let accountPeerId = context.peerId
        let isChannel = peerId.namespace == Namespaces.Peer.CloudChannel
        let pinLimit = self.maxPinLimit
        let albumsLimit = Int(foldersLimit)
        let panel = statePromise.get() |> map { state in
            StoryMediaInput.panelRecord(selection: state.selected?.map(\.id) ?? [], archived: isArchived, onStage: state.onStage, access: state.access(accountPeerId), selectedCollection: state.selectedCollection, itemCount: state.state?.items.count, pinnedIds: state.mainState?.pinnedIds ?? [], pinLimit: Int(pinLimit), isChannel: isChannel, ink: state.profileTheme?.text, tint: state.profileTheme?.background)
        } |> distinctUntilChanged
        let bar = statePromise.get() |> map {
            StoryMediaInput.barRecord(selecting: $0.selected != nil, archived: isArchived, itemCount: $0.state?.items.count)
        } |> distinctUntilChanged
        let albums = statePromise.get() |> map { state in
            var collections: [StoryMediaInput.Collection] = []
            if !state.folders.isEmpty {
                collections.append(.all(selected: state.selectedCollection == State.allStories))
                for folder in state.folders {
                    collections.append(.album(id: folder.id, title: folder.title, selected: state.selectedCollection == folder.id))
                }
            }
            return StoryMediaInput.albumsRecord(collections: collections, access: state.access(accountPeerId), albumsLimit: albumsLimit, hasAddress: state.peer?.addressName != nil, ink: state.profileTheme?.text)
        } |> distinctUntilChanged

        let standalone = self.standalone
        let isMy = self.isMy
        let isEmbeddedInProfile = self.isEmbeddedInProfile
        let grid = self.grid
        let gridSignal = combineLatest(queue: .mainQueue(), statePromise.get(), appearanceSignal) |> map { state, appearance -> StoryMediaInput.Grid in
            let list = state.state
            var input = StoryMediaInput.Grid()
            input.items = list?.items ?? []
            input.pinnedIds = list?.pinnedIds ?? []
            input.mainPinnedIds = state.mainState?.pinnedIds ?? []
            input.pinLimit = Int(pinLimit)
            input.isChannel = isChannel
            input.peerReference = list?.peerReference
            input.selected = state.selected
            input.standalone = standalone
            input.archive = isArchived
            input.isMy = isMy
            input.albums = !standalone && !state.folders.isEmpty
            input.album = state.selectedFolder != nil
            input.transparent = !standalone && (isEmbeddedInProfile || state.profileTheme != nil)
            input.plain = theme.colors.listBackground == theme.colors.background
            input.theme = state.profileTheme
            input.loading = list.map { !$0.isCacheRead || ($0.items.isEmpty && $0.isLoading) } ?? true
            return input
        } |> distinctUntilChanged |> map { $0.record(grid.selection($0.theme)) }
        let input = StoryMediaInput(peerId: peerId, archived: isArchived, panel: panel, bar: bar, albums: albums, grid: gridSignal, tiles: grid.tiles.update,
            pending: pendingStory.get(), setPinned: { [weak self] in self?.applyPinStories($0, deselect: $1, done: $2) },
            archiveSelected: { [weak self] in self?.archiveSelectedStories(done: $0) },
            deleteToken: { [weak self] in
                guard let self, self.storyMutation.acceptsRequests else { return nil }
                return self.deleteStoriesConfirmationGeneration.uuidString
            }, deleteSelection: { [weak self] ids, token in
                guard let self, self.deleteStoriesConfirmationGeneration.uuidString == token else { return }
                self.deleteSelectedStories(ids: ids)
            }, mutationToken: { [weak self] in
                guard let self, self.collectionMutation.canStart, self.window != nil else { return nil }
                return self.collectionMutationGeneration.uuidString
            }, deleteAlbum: { [weak self] id, token in
                guard let self, self.collectionMutationGeneration.uuidString == token, self.album(id) != nil else { return }
                self.removeCollection(id: id)
            }, reorderAlbums: { [weak self] in self?.reorderCollections(from: $0, to: $1) },
            storyAction: { [weak self] action, key, done in
                guard let self, let item = self.grid.tiles.items[key] else { return }
                switch action {
                case "archive": self.applyProfileStories([item.storyItem.id: item.storyItem], selected: nil, done: done)
                case "delete": self.applyDeleteStories([item.storyItem.id], completion: nil)
                default: break
                }
            }, list: { [weak self] in
                guard let self else { return nil }
                let selected = self.stateValue.with { $0.selectedCollection }
                return selected == State.allStories ? self.listContext : self.collectionsContexts[selected]
            })
        source = StoriesHooks.shared.storyMedia?(context, input)
        return source?.key
    }

    private func bind(_ controller: LoomScreenController) {
        controller.onPublish = { [weak self, weak controller] value in
            guard let self, case let .record(fields) = value, let action = fields["action"]?.asString else { return }
            let id = fields["id"]?.asInt.map(Int64.init)
            let key = fields["key"]?.asString ?? ""
            switch action {
            case "showPanel": self.screen?.handle("panelVisibility", [fields["visible"] ?? .bool(false)])
            case "addStories":
                guard let folder = self.stateValue.with({ $0.selectedFolder }) else { return }
                self.handleAddToCollection(folder, story: nil, origin: "addStories")
            case "addStory" where self.peerId == self.context.peerId && !self.isArchived:
                AppActions.perform(.featureShowStoryCreator, self.context, (self.context.window, nil))
            case "openArchive": self.openArchive()
            case "toggleSelection": self.toggleSelection()
            case "selectAlbum":
                guard let id, self.stateValue.with({ state in
                    !state.folders.isEmpty && (id == State.allStories || state.folders.contains { $0.id == id })
                }) else { return }
                self.updateState { $0.selectedCollection = id }
                self.onRefreshParent?()
            case "newAlbum": self.createAlbumFromPage(nil)
            case "addToAlbum", "shareAlbum", "renameAlbum", "album":
                guard let id, let collection = self.album(id) else { return }
                switch action {
                case "addToAlbum": self.handleAddToCollection(collection, story: nil, origin: "addToAlbum")
                case "shareAlbum": self.handleShareCollection(collection)
                case "renameAlbum": self.handleRenameCollection(collection) { [weak controller] in controller?.handle("albumRenamed") }
                default:
                    guard let item = self.grid.tiles.items[key] else { return }
                    self.handleAddToCollection(collection, story: item, reply: { [weak controller] in controller?.handle($0, $1) })
                }
            case "openStory": self.openStory(key)
            case "new", "select", "toggleStory":
                guard let item = self.grid.tiles.items[key] else { return }
                if action == "new" { self.createAlbumFromPage(item) }
                else { self.toggleSelectedStory(StoryId(peerId: item.id.peerId, id: item.storyItem.id)) }
            case "storyMenu":
                guard let item = self.grid.tiles.items[key], let view = controller?.loomView else { return }
                let menu = self.storyMenuRecord(item, key: key)
                var options = LoomMenuOptions(event: Platform.current.input.nativeEvent)
                options.images = self.grid.menuImages
                DispatchQueue.main.async { [weak view] in
                    view?.withMenu(options) { _ = view?.handle("storyMenu", [menu]) }
                }
            default: break
            }
        }
    }

    private func openStory(_ key: String) {
        guard let item = self.grid.tiles.items[key] else { return }
        weak var page = self.screen
        let stateValue = self.stateValue
        let initialId = StoryInitialIndex(peerId: item.id.peerId, id: item.storyItem.id, messageId: nil, transitionSlot: { peerId, _, storyId in
            guard let view = page?.loomView else { return nil }
            guard let id = storyId ?? stateValue.with({ $0.state?.items.first(where: { $0.id.peerId == peerId })?.id.id }) else { return nil }
            return StoryTiles.transitionSlot(view, peerId, id)
        })
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: self.screen?.analyticsContext ?? Analytics.shared.unresolvedContext())
        StoriesAppActions.showListStoryObserved(context, self.currentContext, peerId, initialId, analyticsContext: origin)
    }

    private func storyMenuRecord(_ story: StoryListContextState.Item, key: String) -> Value {
        let state = stateValue.with { $0 }
        var previews: [Int64: (peer: PeerReference, story: EngineStoryItem)] = [:]
        var albums: [(id: Int64, title: String, contains: Bool)] = []
        for value in state.folders {
            albums.append((value.id, value.title, state.contains(collectionId: value.id, story: story.storyItem)))
            if let preview = state.previews, let previewStory = preview.folder.first(where: { $0.folder.id == value.id })?.item {
                previews[value.id] = (preview.peer, previewStory)
            }
        }
        let images = grid.albumPreviews(previews)
        return .record([
            "id": .string(key),
            "storyId": .int(Int(story.storyItem.id)),
            "albumsLimit": .int(Int(foldersLimit)),
            "albums": .list(albums.map {
                .record(["id": .int(Int($0.id)), "title": .string($0.title), "contains": .bool($0.contains), "image": .string(images[$0.id] ?? "")])
            }),
            "inProfile": .bool(story.storyItem.isPinned),
            "pinned": .bool((state.mainState?.pinnedIds ?? []).contains(story.storyItem.id)),
        ])
    }

    private func album(_ id: Int64) -> PeerStoryListContext.State.Folder? { stateValue.with { $0.folders.first { $0.id == id } } }

    private func presentAlbumPrompt(renaming: Bool, text: String, save: @escaping (String) -> Signal<Bool, NoError>?) {
        guard collectionMutation.canStart, let window, let environment = (context as? LoomUIContextProviding)?.loomUI else { return }
        let generation = collectionMutationGeneration
        let pending = MetaDisposable()
        guard let controller = LoomScreens.make(.bundled(id: "stories.media.albumname", bundle: .module), environment: environment, account: context, state: [
            "renaming": .bool(renaming),
            "monochrome": .bool(theme.colors.parent.isMonochrome),
            "dark": .bool(theme.colors.isDark),
            "name": .string(text)
        ], onClose: { pending.dispose() }) as? LoomScreenModal else { return }
        controller.screen.onPublish = { [weak self, weak controller] value in
            guard let self, self.collectionMutationGeneration == generation, let request = save(value.text), let tracked = self.collectionMutation.tracked(request) else {
                controller?.screen.handle("failed")
                return
            }
            pending.set(tracked.start(next: { [weak controller] success in
                controller?.screen.handle(success ? "saved" : "failed")
            }))
        }
        LoomScreens.present(controller, for: window, style: .alert)
    }

    private func addCollection(_ story: PeerStoryListContext.State.Item?) {
        presentAlbumPrompt(renaming: false, text: "") { [weak self] in self?.createCollection(title: $0, story: story) }
    }

    private static func completion<T>(_ request: @escaping (@escaping (T) -> Void) -> Disposable) -> Signal<T, NoError> {
        Signal { subscriber in
            request { subscriber.putNext($0); subscriber.putCompletion() }
        }
    }

    private func runCollectionMutation<T>(pending: @escaping (Bool) -> Void, request: @escaping (@escaping (T) -> Void) -> Disposable, onNext: @escaping (T) -> Void) {
        collectionMutation.runValues(Self.completion(request), pending: pending) { [weak self] value in
            if self != nil { onNext(value) }
        }
    }

    private func runBoolCollectionMutation(pending: @escaping (Bool) -> Void, request: @escaping (@escaping (Bool) -> Void) -> Disposable, done: @escaping () -> Void = {}) {
        runCollectionMutation(pending: pending, request: request) { [weak self] success in
            if success {
                done()
            } else {
                self?.notice("error")
            }
        }
    }

    private func notice(_ kind: String) { _ = screen?.handle("notice", [.string(kind)]) }

    private func createCollection(title: String, story: PeerStoryListContext.State.Item?) -> Signal<Bool, NoError>? {
        guard let source, let peerListContext, window != nil, !title.isEmpty else { return nil }
        if let story, story.id.peerId != peerId || story.id.id != story.storyItem.id {
            return nil
        }
        return Self.completion { completion in
            source.addFolder(peerListContext, title, story.map { [$0.storyItem] } ?? [], completion)
        } |> deliverOnMainQueue |> map { [weak self] (id: Int64?) -> Bool in
            guard let id else { return false }
            self?.updateState { $0.selectedCollection = id }
            return true
        }
    }

    private func renameCollection(id: Int64, title: String, done: @escaping () -> Void) -> Signal<Bool, NoError>? {
        guard let source, let peerListContext, window != nil else { return nil }
        return Self.completion { completion in
            source.renameFolder(peerListContext, id, title, completion)
        } |> deliverOnMainQueue |> map { success -> Bool in
            if success { done() }
            return success
        }
    }

    private func removeCollection(id: Int64) {
        guard let source, collectionMutation.canStart, let peerListContext, window != nil else { return }
        runBoolCollectionMutation(pending: pendingAction("deleteAlbum", album: id), request: { completion in
            source.removeFolder(peerListContext, id, completion)
        })
    }

    private func updateCollectionStories(id: Int64, added: [EngineStoryItem], removed: [Int32], pending: @escaping (Bool) -> Void, done: @escaping () -> Void = {}) {
        guard let source, collectionMutation.canStart, let folderContext = collectionsContexts[id], window != nil, !added.isEmpty || !removed.isEmpty else { return }
        runBoolCollectionMutation(pending: pending, request: { completion in
            source.updateFolder(folderContext, id, added, removed, completion)
        }, done: done)
    }

    private func reorderCollections(from: Int64, to: Int64) {
        guard let source, collectionMutation.canStart, let peerListContext, window != nil else { return }
        let state = stateValue.with { $0 }
        guard state.access(context.peerId), from != to else { return }
        var ids = state.folders.map(\.id)
        guard let index = ids.firstIndex(of: from), let target = ids.firstIndex(of: to) else { return }
        ids.move(at: index, to: target)
        runBoolCollectionMutation(pending: pendingAction("reorderAlbums", album: from), request: { source.reorder(peerListContext, ids, $0) })
    }

    private func makeBar() -> LoomNativeControl? {
        guard let session = source?.key, let bar = StoryMediaLoomController(id: "stories.media.bar", context: context, session: session) else { return nil }
        bind(bar)
        bar.isEmbeddedPage = true
        bar.loadViewIfNeeded(CGRect(x: 0, y: 0, width: bar.meta["width"]?.asDouble ?? 0, height: bar.meta["height"]?.asDouble ?? 0))
        barController = bar
        return LoomDocumentModalView.HostedControl(view: bar.view)
    }

    public func profileMenuItems(select: @escaping () -> Void) -> [ContextMenuItem] {
        let state = stateValue.with { $0 }
        var items = [ContextMenuItem(L.chat.contextEdit1, handler: select, itemImage: "menu_edit")]
        if state.access(context.peerId), !isArchived, foldersLimit > state.folders.count {
            items.append(ContextMenuItem.separator())
            items.append(ContextMenuItem(L.storyMedia.albumContextMenuAddFolder, handler: { [weak self] in self?.addCollection(nil) }, itemImage: "menu_add"))
        }
        return items
    }

    public func setProfileTheme(_ profileTheme: StoryMediaColors?) { updateState { $0.profileTheme = profileTheme } }
    public func toggleSelection() { updateState { $0.selected = $0.selected == nil ? [] : nil } }
    public func selectAlbum(_ album: Int32) { updateState { $0.selectedCollection = Int64(album) } }

    public func openArchive() {
        if let archiveContext, let page = Self.make(context: context, peerId: peerId, listContext: archiveContext, standalone: true, isArchived: true) {
            LoomScreens.open(page, in: screen?.navigationController ?? context.bindings.rootNavigation())
        }
    }

    public static func push(context: Context, peerId: PeerId, listContext: PeerStoryListContext, standalone: Bool = false, isArchived: Bool = false) {
        let root = context.bindings.rootNavigation()
        if let current: StoryMediaSession = (root.controller as? LoomScreenController)?.hostObject("stories.media.grid"),
           current.isArchived == isArchived, current.standalone == standalone { return }
        if let page = make(context: context, peerId: peerId, listContext: listContext, standalone: standalone, isArchived: isArchived) {
            LoomScreens.open(page, in: root)
        }
    }

    public static func make(context: Context, peerId: EnginePeer.Id, listContext: StoryListContext, standalone: Bool = false, isArchived: Bool = false, isEmbeddedInProfile: Bool = false) -> LoomScreenController? {
        let session = StoryMediaSession(context: context, peerId: peerId, listContext: listContext, standalone: standalone, isArchived: isArchived, isEmbeddedInProfile: isEmbeddedInProfile)
        return session.makeScreen()
    }

    private init(context: Context, peerId: EnginePeer.Id, listContext: StoryListContext, standalone: Bool, isArchived: Bool, isEmbeddedInProfile: Bool) {
        self.context = context
        self.isEmbeddedInProfile = isEmbeddedInProfile
        self.peerId = peerId
        self.isArchived = isArchived
        self.standalone = standalone
        self.listContext = listContext
        self.archiveContext = isArchived ? nil : .init(account: context.account, peerId: peerId, isArchived: true, folderId: nil)
        self.grid = StoryGridImages(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
    }

    private func makeScreen() -> LoomScreenController? {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI, let session = mediaSession() else { return nil }
        let media: LoomNativeControlFactory = { [weak self] element, _ in
            guard let self else { return nil }
            switch element.style.image {
            case "storyMedia:panel":
                return self.panel.map { LoomDocumentModalView.HostedControl(view: $0.view) }
            case "storyMedia:albums":
                if self.albumsController == nil {
                    self.albumsController = self.makeEmbeddedLoom(id: "stories.media.albums", frame: element.frame, session: session)
                }
                return self.albumsController.map { LoomDocumentModalView.HostedControl(view: $0.view) }
            default: return nil
            }
        }
        guard let page = StoryMediaLoomController(id: "stories.media.grid", context: context, environment: grid.environment(environment), session: session, media: media, images: grid.source) else { return nil }
        bind(page)
        screen = page
        _ = page.hostObject("stories.media.grid") { self }
        page.isEmbeddedPage = !standalone
        page.scrollElasticity = .none
        page.set("own", .bool(peerId == context.peerId))
        page.set("archived", .bool(isArchived))
        page.analyticsScreen = isArchived ? (standalone ? .storiesArchive : .peerInfoMediaArchivedStories) : .peerInfoMediaStories
        if standalone { page.trailingBarFactory = { [weak self] _ in self?.makeBar() } }
        page.onEvent = { [weak self, weak page] event, args in
            guard let self, let page else { return }
            switch event {
            case "attach": self.attach(page)
            case "resume":
                self.storyMutation.resume()
                self.collectionMutation.resume()
            case "suspend": self.suspend()
            case "status": page.barStatus = args.first?.asString
            case "bottomInset":
                if let inset = args.first?.asDouble, page.pageInsets.bottom != inset {
                    page.pageInsets.bottom = inset
                }
            default: break
            }
        }
        return page
    }

    private func attach(_ page: LoomScreenController) {
        guard panel == nil, let source else { return }
        let session = source.key
        page.loomView?.onWindowChange = { [weak self] change in
            if case let .attachment(window) = change { self?.updateState { $0.onStage = window != nil } }
        }
        panel = makeEmbeddedLoom(id: "stories.media.panel", frame: .zero, session: session)
        updateState { $0.onStage = page.view.window != nil }

        let combinedState = combineLatest(queue: .mainQueue(), listContext.state |> deliverOnMainQueue, source.peer)
        actionsDisposable.add(combinedState.start(next: { [weak self] state, peer in
            self?.applyStoryMediaListUpdate(state: state, peer: peer)
        }))

        var didReady = false
        actionsDisposable.add((statePromise.get() |> deliverOnMainQueue).start(next: { [weak self] state in
            if !didReady, state.state?.isCacheRead == true {
                didReady = true
                self?.screen?.set("cacheRead", .bool(true))
            }
            self?.onSelectionChanged?(state.selected != nil)
        }))
    }

    private func handleRenameCollection(_ value: PeerStoryListContext.State.Folder, done: @escaping () -> Void) {
        presentAlbumPrompt(renaming: true, text: value.title) { [weak self] in self?.renameCollection(id: value.id, title: $0, done: done) }
    }

    private func handleShareCollection(_ value: PeerStoryListContext.State.Folder) {
        if let address = stateValue.with({ $0.peer })?._asPeer().addressName, let window {
            AppActions.perform(.storiesShowShareLink, context, (context.meUrlPrefix + "\(address)/a/\(value.id)", window))
        }
    }

    private func handleAddToCollection(_ value: PeerStoryListContext.State.Folder, story: StoryListContextState.Item?, origin: String = "album", reply: @escaping (String, [Value]) -> Void = { _, _ in }) {
        let context = self.context
        let peerId = self.peerId
        guard self.collectionMutation.canStart, let window = self.window else { return }
        guard self.collectionsContexts[value.id] != nil else { return }
        if let story {
            guard story.id.peerId == peerId, story.id.id == story.storyItem.id else {
                self.notice("error")
                return
            }
            let contains = self.stateValue.with { $0.contains(collectionId: value.id, story: story.storyItem) }
            self.updateCollectionStories(id: value.id, added: contains ? [] : [story.storyItem], removed: contains ? [story.id.id] : [], pending: self.pendingAction("album", story: story.storyItem.id, album: value.id), done: {
                reply(contains ? "albumRemoved" : "albumAdded", [.string(value.title)])
            })
        } else {
            let generation = self.collectionMutationGeneration
            var submitted = false
            let callback: ([EngineStoryItem], [EngineStoryItem]) -> Void = { [weak self] selected, unselected in
                guard let self, self.collectionMutation.acceptsRequests, self.collectionMutationGeneration == generation, !submitted else { return }
                submitted = true
                self.updateCollectionStories(id: value.id, added: selected, removed: unselected.map(\.id), pending: self.pendingAction(origin, album: value.id))
            }
            LoomScreens.present("stories.select", context: context, native: [
                "window": window, "folderId": value.id, "peerId": peerId, "list": peerListContext as Any,
                "album": collectionsContexts[value.id] as Any, "callback": callback
            ], window: window)
        }
    }

    private func applyProfileStories(_ stories: [Int32: EngineStoryItem], selected: Set<StoryId>?, done: @escaping () -> Void) {
        guard let source, !stories.isEmpty else { return }
        let isArchived = self.isArchived
        storyMutation.run(source.archive(stories, isArchived), pending: pendingAction("archive", story: selected == nil ? stories.keys.first : nil), failed: { [weak self] in self?.notice("error") }) { [weak self] operation in
            guard let self else { return }
            if let selected {
                self.updateState { current in
                    if let currentSelection = current.selected {
                        current.selected = currentSelection.subtracting(selected)
                    }
                }
                guard self.storyMutation.isCurrent(operation) else { return }
                if self.stateValue.with({ $0.selected?.isEmpty == true }) {
                    self.toggleSelection()
                }
            }
            guard self.storyMutation.isCurrent(operation) else { return }
            done()
        }
    }

    private func applyPinStories(_ ids: [Int32], deselect: [Int32], done: @escaping () -> Void) {
        let peerId = self.peerId
        guard let source, storyMutation.canStart, self.stateValue.with({ $0.mainState }) != nil else { return }
        let selected: Set<StoryId>? = deselect.isEmpty ? nil : Set(deselect.map { StoryId(peerId: peerId, id: $0) })
        if let selected {
            guard let current = self.stateValue.with({ $0.selected }), current.allSatisfy({ $0.peerId == peerId }), selected.isSubset(of: current) else { return }
        }
        let previous = stateValue.with { $0.mainState?.pinnedIds ?? [] }
        let story = selected == nil ? Set(ids).symmetricDifference(previous).first : nil
        storyMutation.run(source.pin(ids), pending: pendingAction("pin", story: story), failed: { [weak self] in self?.notice("error") }) { [weak self] operation in
            guard let self else { return }
            self.updateState { current in
                for collectionId in current.collectionStates.keys {
                    current.collectionStates[collectionId]?.pinnedIds = ids
                }
                if let selected, let currentSelection = current.selected {
                    current.selected = currentSelection.subtracting(selected)
                }
            }
            guard self.storyMutation.isCurrent(operation) else { return }
            if selected != nil, self.stateValue.with({ $0.selected?.isEmpty == true }) {
                self.toggleSelection()
            }
            guard self.storyMutation.isCurrent(operation) else { return }
            done()
        }
    }

    private func applyDeleteStories(_ ids: [Int32], completion: (() -> Void)?) {
        guard let source, !ids.isEmpty else { return }
        storyMutation.run(source.delete(ids), pending: pendingAction("delete", story: completion == nil ? ids.first : nil), failed: { [weak self] in self?.notice("error") }) { [weak self] _ in
            self?.notice("deleted")
            completion?()
        }
    }

    private func archiveSelectedStories(done: @escaping () -> Void) {
        let peerId = self.peerId
        guard storyMutation.canStart else { return }
        let state = self.stateValue.with { $0 }
        guard let selected = state.selected, !selected.isEmpty else { return }
        let list = (state.state?.items ?? []) + (state.mainState?.items ?? [])
        var stories: [Int32: EngineStoryItem] = [:]
        for selectedId in selected {
            guard selectedId.peerId == peerId, let story = list.first(where: { $0.id == selectedId }) else {
                notice("error")
                return
            }
            stories[story.storyItem.id] = story.storyItem
        }
        self.applyProfileStories(stories, selected: selected, done: done)
    }

    private func toggleSelectedStory(_ storyId: StoryId) {
        if !stateValue.with({ $0.selected != nil }) {
            parentToggleSelection?()
        }
        updateState { current in
            if var selected = current.selected {
                if selected.contains(storyId) {
                    selected.remove(storyId)
                } else {
                    selected.insert(storyId)
                }
                current.selected = selected
            } else {
                current.selected = Set([storyId])
            }
        }
    }

    private func createAlbumFromPage(_ story: StoryListContextState.Item?) {
        addCollection(story)
        onRefreshParent?()
    }

    private func deleteSelectedStories(ids: [Int32]) {
        guard !ids.isEmpty else { return }
        self.applyDeleteStories(ids, completion: { [weak self] in
            guard let self else { return }
            self.updateState { current in
                if let selected = current.selected {
                    current.selected = Set(selected.filter { !ids.contains($0.id) })
                }
            }
            if self.stateValue.with({ $0.selected?.isEmpty == true }) {
                self.toggleSelection()
            }
        })
    }

    private func applyStoryMediaListUpdate(state: StoryListContextState, peer: EnginePeer?) {
        guard let source else { return }
        let isArchived = self.isArchived
        let previousFolders = self.stateValue.with { $0.folders }

        self.updateState { current in
            current.collectionStates[State.allStories] = state
            current.peer = peer
            if !isArchived {
                let validFolderIds = Set(state.availableFolders.map(\.id))
                current.collectionStates = current.collectionStates.filter { key, _ in
                    key == State.allStories || validFolderIds.contains(key)
                }
                current.folders = state.availableFolders
                if !validFolderIds.contains(current.selectedCollection) {
                    current.selectedCollection = State.allStories
                }
            }
        }
        if !isArchived, previousFolders != state.availableFolders {

            let previewsSignal = source.previews() |> deliverOnPrepareQueue
            self.actionsDisposable.add(previewsSignal.startStrict(next: { [weak self] value in
                self?.updateState { current in
                    current.previews = .init(peer: value.peer, folder: value.1.map {
                        .init(folder: $0.folder, item: $0.item)
                    })
                }
            }))
        }

        screen?.handle("total", [.int(state.totalCount)])

        var validKeys = Set<Int64>()
        for collection in state.availableFolders {
            if collectionsContexts[collection.id] == nil {
                let value = source.folder(collection.id)
                collectionsContexts[collection.id] = value
                collectionsDisposable.set(value.state.start(next: { [weak self] state in
                    self?.updateState { $0.collectionStates[collection.id] = state }
                }), forKey: collection.id)
            }
            validKeys.insert(collection.id)
        }
        for key in Set(collectionsContexts.keys).subtracting(validKeys) {
            collectionsContexts.removeValue(forKey: key)
            collectionsDisposable.set(nil, forKey: key)
        }
    }

    public func escapeKeyAction() -> KeyHandlerResult { screen?.escapeKeyAction() ?? .rejected }

    private func suspend() {
        storyMutation.suspend {
            deleteStoriesConfirmationGeneration = UUID()
            collectionMutation.suspend { collectionMutationGeneration = UUID() }
        }
    }

    deinit {
        source?.close()
        collectionMutation.dispose()
        collectionsDisposable.dispose()
        storyMutation.dispose()
        actionsDisposable.dispose()
    }
}
