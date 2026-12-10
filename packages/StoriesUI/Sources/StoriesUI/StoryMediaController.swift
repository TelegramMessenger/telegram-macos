import Cocoa
import FoundationUtils
import IdentifiedEquatable
import TGUIKit
import TelegramCore
import SwiftSignalKit
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils
import Localization
import InputDataUI
import ModalAlerts
import InlineStickerLayer
import AppAnalytics
import LoomCore
import LoomUI



private final class Arguments {
    let context: any AccountContextProtocol
    let standalone: Bool
    let isArchive: Bool
    let isMy: Bool
    let openStory:(StoryInitialIndex?)->Void
    let toggleSelected:(StoryId)->Void
    let showArchive:()->Void
    let archiveSelected:()->Void
    let toggleStory: (EngineStoryItem)->Void
    let deleteStory:(EngineStoryItem)->Void
    let togglePinned:(EngineStoryItem)->Void
    let deleteSelected:([Int32], String, String)->Void
    let togglePinSelected:()->Void
    let collection:(State.Collection, StoryListContextState.Item?)->Void
    let addToCollection:(State.Collection, StoryListContextState.Item?)->Void
    let renameCollection:(State.Collection)->Void
    let shareCollection:(State.Collection)->Void
    let state:()->State?
    init(context: any AccountContextProtocol, standalone: Bool, isArchive: Bool, isMy: Bool, openStory: @escaping(StoryInitialIndex?)->Void, toggleSelected:@escaping(StoryId)->Void, showArchive:@escaping()->Void, archiveSelected:@escaping()->Void, toggleStory: @escaping(EngineStoryItem)->Void, deleteStory:@escaping(EngineStoryItem)->Void, deleteSelected:@escaping([Int32], String, String)->Void, togglePinned:@escaping(EngineStoryItem)->Void, togglePinSelected:@escaping()->Void, collection:@escaping(State.Collection, StoryListContextState.Item?)->Void, addToCollection: @escaping(State.Collection, StoryListContextState.Item?)->Void, renameCollection:@escaping(State.Collection)->Void, shareCollection:@escaping(State.Collection)->Void, state:@escaping()->State?) {
        self.context = context
        self.standalone = standalone
        self.isArchive = isArchive
        self.isMy = isMy
        self.openStory = openStory
        self.showArchive = showArchive
        self.toggleSelected = toggleSelected
        self.archiveSelected = archiveSelected
        self.toggleStory = toggleStory
        self.deleteStory = deleteStory
        self.deleteSelected = deleteSelected
        self.togglePinned = togglePinned
        self.togglePinSelected = togglePinSelected
        self.collection = collection
        self.addToCollection = addToCollection
        self.renameCollection = renameCollection
        self.shareCollection = shareCollection
        self.state = state
    }
}

private struct State : Equatable {
    
    enum Collection : Equatable {
        case all
        case collection(value: PeerStoryListContext.State.Folder)
        case add
        
        var stableId: Int64 {
            switch self {
            case .all:
                return -1
            case let .collection(value):
                return value.id
            case .add:
                return .max
            }
        }
    }
    
    struct Preview: Equatable {
        struct Folder : Equatable {
            var folder: StoryListContext.State.Folder
            var item: EngineStoryItem?
        }
        var peer: PeerReference
        var folder: [Folder]
    }
    
    var state:PeerStoryListContext.State? {
        return collectionStates[selectedCollection] ?? collectionStates[Collection.all.stableId]
    }
    
    var mainState: PeerStoryListContext.State? {
        return collectionStates[Collection.all.stableId]
    }
    
    func contains(collectionId: Int64, story: EngineStoryItem) -> Bool {
        if let album = collectionStates[collectionId] {
            if album.items.contains(where: { $0.id.id == story.id }) { return true }
            if !album.isCached, album.loadMoreToken == nil { return false }
        }
        let currentStory = mainState?.items.first(where: { $0.id.id == story.id })?.storyItem ?? story
        return currentStory.folderIds?.contains(collectionId) == true
    }
    

    var selected:Set<StoryId>? = nil
    var perRowCount: Int
    var width: CGFloat = 0
    var peer: EnginePeer?
    var collectionStates:[Int64: PeerStoryListContext.State] = [:]
    var onStage: Bool = false
    var profileTheme: StoryMediaColors?
    
    var previews: Preview?
    
    func access(_ accountPeerId: PeerId) -> Bool {
        return peer?.id == accountPeerId || peer?._asPeer().groupAccess.canManageStories == true
    }
    
    var collections: [Collection] = []
    var selectedCollection: Int64 = Collection.all.stableId
    
    var collection: Collection {
        return self.collections.first(where: { $0.stableId == selectedCollection}) ?? .all
    }
    
    var folderCount: Int {
        return collections.reduce(0, { current, value in
            switch value {
            case .collection:
                return current + 1
            default:
                return current
            }
        })
    }

    init(state: PeerStoryListContext.State?, selected:Set<StoryId>?, perRowCount: Int) {
        self.collectionStates[Collection.all.stableId] = state
        self.selected = selected
        self.perRowCount = perRowCount
    }
}

public final class StoryMediaView : View {
    
    fileprivate var willMove: ((NSWindow?)->Void)? = nil

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        
        self.willMove?(newWindow)
    }
    
    public private(set) var tableView: PageScrollable?
    private var gridView: NSView?
    private var panel: NSView?
    private var panelVisible = false
    private var panelGeneration = 0

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static let panelHeight: CGFloat = 50

    private var panelFrame: NSRect {
        return NSMakeRect(0, frame.height - StoryMediaView.panelHeight, frame.width, StoryMediaView.panelHeight)
    }

    func set(grid controller: LoomScreenController) {
        self.gridView?.removeFromSuperview()
        controller.view.frame = bounds
        addSubview(controller.view, positioned: .below, relativeTo: nil)
        self.gridView = controller.view
        self.tableView = controller
    }

    func set(panel: NSView) {
        self.panel?.removeFromSuperview()
        self.panel = panel
        panel.autoresizingMask = []
        panel.frame = panelFrame
        panelVisible = false
    }

    func showPanel(_ visible: Bool, animated: Bool) {
        guard let panel, visible != panelVisible else {
            return
        }
        panelVisible = visible
        panelGeneration += 1
        let generation = panelGeneration
        panel.layer?.removeAllAnimations()
        if visible {
            panel.frame = panelFrame
            addSubview(panel)
            if animated {
                panel.layer?.animatePosition(from: NSMakePoint(0, frame.height), to: panel.frame.origin)
            }
        } else if animated {
            panel.layer?.animatePosition(from: panel.frame.origin, to: NSMakePoint(0, frame.height + panel.frame.height), duration: 0.2, timingFunction: .easeInEaseOut, removeOnCompletion: false, completion: { [weak self, weak panel] _ in
                guard let self, self.panelGeneration == generation else {
                    return
                }
                panel?.removeFromSuperview()
                panel?.layer?.removeAllAnimations()
            })
        } else {
            panel.removeFromSuperview()
        }
        let bottomInset = visible ? StoryMediaView.panelHeight + 10 : 0
        if let page = tableView, page.pageInsets.bottom != bottomInset {
            var insets = page.pageInsets
            insets.bottom = bottomInset
            page.pageInsets = insets
        }
    }

    public override func layout() {
        super.layout()
        self.updateLayout(size: self.frame.size, transition: .immediate)
    }

    public func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        if let panel = self.panel, panelVisible {
            transition.updateFrame(view: panel, frame: NSMakeRect(0, size.height - StoryMediaView.panelHeight, size.width, StoryMediaView.panelHeight))
        }
        if let gridView {
            transition.updateFrame(view: gridView, frame: size.bounds)
        }
    }
}

private struct StoryReferenceEntry : ValueComparable, Identifiable {
    var index: Int
    var story: EngineStoryItem
    
    var stableId: AnyHashable {
        return story.id
    }
    func isValueLess(than rhs: StoryReferenceEntry) -> Bool {
        return self.index < rhs.index
    }
}


public final class StoryMediaController<Context: AccountContextProtocol> : TelegramGenericViewController<StoryMediaView, Context> {
    private let isEmbeddedInProfile: Bool

    public override var defaultBarTitle: String {
        return localizedString("Telegram.StoryMediaController")
    }
    
    private let actionsDisposable = DisposableSet()
    private let deleteStoriesDisposable = MetaDisposable()
    private var deleteStoriesOperationId: UUID?
    private var deleteStoriesConfirmationGeneration = UUID()
    private var acceptsStoryDeletion = true
    private let pinStoriesDisposable = MetaDisposable()
    private var pinStoriesOperationId: UUID?
    private var acceptsStoryPinning = true
    private let profileStoriesDisposable = MetaDisposable()
    private var profileStoriesOperationId: UUID?
    private var acceptsStoryProfileChanges = true
    private let collectionMutationDisposable = MetaDisposable()
    private var collectionMutationOperationId: UUID?
    private var acceptsCollectionMutation = true
    private var collectionMutationGeneration = UUID()
    private let collectionsDisposable = DisposableDict<Int64>()
    private var collectionsContexts:[Int64: PeerStoryListContext] = [:]

    private let peerId: EnginePeer.Id
    private let standalone: Bool
    private let isArchived: Bool
    private var statePromise: ValuePromise<State> = ValuePromise(ignoreRepeated: true)
    private var stateValue: Atomic<State> = Atomic(value: State(state: nil, selected: nil, perRowCount: 4))
    private let listContext: StoryListContext
    private let archiveContext: PeerStoryListContext?
    
    public weak var parentController: (any StoryMediaParentController)?
    
    private var peerListContext: PeerStoryListContext? {
        return listContext as? PeerStoryListContext
    }
    
    public var currentContext: StoryListContext {
        let folderId = self.stateValue.with { $0.selectedCollection }
        if folderId == State.Collection.all.stableId {
            return self.listContext
        } else {
            return collectionsContexts[folderId] ?? self.listContext
        }
    }

    
    public var parentToggleSelection: (()->Void)?
    public var onSelectionChanged: ((Bool) -> Void)?

    private func updateState(_ f:(State) -> State) {
        statePromise.set(stateValue.modify (f))
    }

    
    private var panelController: LoomScreenController?
    private var barController: LoomScreenController?
    private var albumsController: LoomScreenController?
    private var gridController: LoomScreenController?
    private let grid: StoryMediaGrid
    private var libraries: LoomLibraries?
    private var panelArguments: Arguments?
    private var panelAnimated = false

    private func loomLibraries() -> LoomLibraries? {
        if let libraries = self.libraries {
            return libraries
        }
        let isArchived = self.isArchived
        let accountPeerId = context.peerId
        let panel = statePromise.get() |> map { state in
            let selection = state.selected?.map(\.id) ?? []
            return StoryMediaLoomLibrary.panelRecord(selection: selection, archived: isArchived, onStage: state.onStage, access: state.access(accountPeerId), selectedCollection: state.selectedCollection, itemCount: state.state?.items.count, ink: state.profileTheme?.textColor, tint: state.profileTheme?.backgroundColor)
        } |> distinctUntilChanged
        let bar = statePromise.get() |> map { state in
            return StoryMediaLoomLibrary.barRecord(selecting: state.selected != nil, archived: isArchived, itemCount: state.state?.items.count)
        } |> distinctUntilChanged
        let albums = statePromise.get() |> map { state in
            let collections: [StoryMediaLoomLibrary.Collection] = state.collections.map { collection in
                switch collection {
                case .all:
                    return .all(selected: state.selectedCollection == collection.stableId)
                case let .collection(value):
                    return .album(id: value.id, title: value.title, selected: state.selectedCollection == value.id)
                case .add:
                    return .add
                }
            }
            return StoryMediaLoomLibrary.albumsRecord(collections: collections, access: state.access(accountPeerId), hasAddress: state.peer?.addressName != nil, ink: state.profileTheme?.textColor)
        } |> distinctUntilChanged
        var actions = StoryMediaLoomLibrary.Actions(showPanel: { [weak self] visible in
            guard let self else { return }
            self.genericView.showPanel(visible, animated: self.panelAnimated)
        }, pinSelected: { [weak self] in
            self?.panelArguments?.togglePinSelected()
        }, archiveSelected: { [weak self] in
            self?.panelArguments?.archiveSelected()
        }, confirmDeleteSelection: { [weak self] ids, message, button in
            self?.panelArguments?.deleteSelected(ids, message, button)
        }, addStories: { [weak self] in
            guard let self, let arguments = self.panelArguments else { return }
            arguments.addToCollection(self.stateValue.with { $0.collection }, nil)
        }, openArchive: { [weak self] in
            self?.openArchive()
        }, toggleSelection: { [weak self] in
            self?.toggleSelection()
        })
        actions.selectAlbum = { [weak self] id in
            guard let self, let collection = self.stateValue.with({ $0.collections.first(where: { $0.stableId == id }) }), collection != .add else { return }
            self.panelArguments?.collection(collection, nil)
        }
        actions.newAlbum = { [weak self] in
            self?.panelArguments?.collection(.add, nil)
        }
        actions.addToAlbum = { [weak self] id in
            guard let self, let collection = self.album(id) else { return }
            self.panelArguments?.addToCollection(collection, nil)
        }
        actions.shareAlbum = { [weak self] id in
            guard let self, let collection = self.album(id) else { return }
            self.panelArguments?.shareCollection(collection)
        }
        actions.renameAlbum = { [weak self] id in
            guard let self, let collection = self.album(id) else { return }
            self.panelArguments?.renameCollection(collection)
        }
        actions.mutationToken = { [weak self] in
            guard let self, self.acceptsCollectionMutation, self.collectionMutationOperationId == nil, self.window != nil else { return nil }
            return self.collectionMutationGeneration.uuidString
        }
        actions.deleteAlbum = { [weak self] id, token in
            guard let self, self.collectionMutationGeneration.uuidString == token, self.album(id) != nil else { return }
            self.updateCollection(id: id, title: nil)
        }
        actions.reorderAlbums = { [weak self] from, to in
            self?.reorderCollections(from: from, to: to)
        }
        actions.openStory = { [weak self] key, _ in
            self?.openStory(key)
        }
        actions.toggleStory = { [weak self] key in
            guard let self, let item = self.grid.stories[key] else { return }
            self.panelArguments?.toggleSelected(StoryId(peerId: item.id.peerId, id: item.storyItem.id))
        }
        actions.storyMenu = { [weak self] key, origin in
            guard let self, let item = self.grid.stories[key], let view = origin as? LoomView, let menu = self.storyMenuRecord(item, key: key) else { return }
            var options = LoomMenuOptions(event: NSApp.currentEvent)
            options.images = self.grid.menuImages
            DispatchQueue.main.async { [weak view] in
                guard let view else { return }
                view.withMenu(options) {
                    _ = view.handle("storyMenu", [menu])
                }
            }
        }
        actions.storyAction = { [weak self] action, key, album in
            guard let self, let item = self.grid.stories[key], let arguments = self.panelArguments else { return }
            switch action {
            case "new":
                arguments.collection(.add, item)
            case "album":
                guard let album, let collection = self.album(album) else { return }
                arguments.addToCollection(collection, item)
            case "archive":
                arguments.toggleStory(item.storyItem)
            case "pin":
                arguments.togglePinned(item.storyItem)
            case "select":
                arguments.toggleSelected(StoryId(peerId: item.id.peerId, id: item.storyItem.id))
            case "delete":
                arguments.deleteStory(item.storyItem)
            default:
                break
            }
        }
        actions.loadMore = { [weak self] in
            self?.loadMore()
        }
        let standalone = self.standalone
        let isMy = peerId == context.peerId || isArchived
        let isEmbeddedInProfile = self.isEmbeddedInProfile
        let grid = self.grid
        let gridSignal = combineLatest(queue: .mainQueue(), statePromise.get(), appearanceSignal) |> map { state, _ -> Value in
            let list = state.state
            var input = StoryMediaGrid.Input(accountPeerId: accountPeerId)
            input.items = list?.items ?? []
            input.pinnedIds = list?.pinnedIds ?? []
            input.peerReference = list?.peerReference
            input.selected = state.selected
            input.standalone = standalone
            input.archive = isArchived
            input.isMy = isMy
            input.albums = !standalone && !state.collections.isEmpty
            input.album = state.collection != .all
            input.width = state.width
            input.rowCount = state.perRowCount
            input.transparent = !standalone && (isEmbeddedInProfile || state.profileTheme != nil)
            input.plain = theme.colors.listBackground == theme.colors.background
            input.theme = state.profileTheme
            input.loading = list.map { !$0.isCacheRead || ($0.items.isEmpty && $0.isLoading) } ?? true
            return grid.record(input)
        }
        let libraries = StoryMediaLoomLibrary.make(panel: panel, bar: bar, albums: albums, grid: gridSignal, actions: actions)
        self.libraries = libraries
        return libraries
    }
    
    private func openStory(_ key: String) {
        guard let item = self.grid.stories[key], let arguments = self.panelArguments else { return }
        weak var page = self.gridController
        let stateValue = self.stateValue
        arguments.openStory(.init(peerId: item.id.peerId, id: item.storyItem.id, messageId: nil, takeControl: { peerId, _, storyId in
            guard let view = page?.loomView else { return nil }
            let id: StoryId
            if let storyId {
                id = StoryId(peerId: peerId, id: storyId)
            } else if let first = stateValue.with({ $0.state?.items.first(where: { $0.id.peerId == peerId }) }) {
                id = first.id
            } else {
                return nil
            }
            let key = StoryMediaGrid.key(id)
            if let source = view.interactionView(id: key), StoryMorphEndpoint.visibleFraction(of: source) >= 0.5 {
                return source
            }
            _ = view.reveal(id: key, animated: false, flash: false)
            return view.interactionView(id: key)
        }))
    }

    private func loadMore() {
        let selected = self.stateValue.with { $0.selectedCollection }
        if selected == State.Collection.all.stableId {
            listContext.loadMore(completion: {})
        } else {
            collectionsContexts[selected]?.loadMore(completion: {})
        }
    }

    private func storyMenuRecord(_ story: StoryListContextState.Item, key: String) -> Value? {
        guard let arguments = self.panelArguments, let state = arguments.state(), state.selected == nil, arguments.isMy else {
            return nil
        }
        let foldersLimit = arguments.context.appConfiguration.getGeneralValue("stories_albums_limit", orElse: 16)
        var previews: [Int64: (peer: PeerReference, story: EngineStoryItem)] = [:]
        var albums: [(id: Int64, title: String, contains: Bool)] = []
        for collection in state.collections {
            guard case let .collection(value) = collection else { continue }
            albums.append((value.id, value.title, state.contains(collectionId: value.id, story: story.storyItem)))
            if let preview = state.previews, let folder = preview.folder.first(where: { $0.folder.id == collection.stableId }), let previewStory = folder.item {
                previews[value.id] = (preview.peer, previewStory)
            }
        }
        let images = grid.menuImages.set(previews)
        return .record([
            "id": .string(key),
            "newAlbum": .bool(foldersLimit > state.folderCount),
            "albums": .list(albums.map { album in
                .record([
                    "id": .int(Int(album.id)),
                    "title": .string(album.title),
                    "contains": .bool(album.contains),
                    "image": .string(images[album.id] ?? ""),
                ])
            }),
            "inProfile": .bool(story.storyItem.isPinned),
            "pinned": .bool((state.state?.pinnedIds ?? []).contains(story.storyItem.id)),
        ])
    }

    private func album(_ id: Int64) -> State.Collection? {
        return self.stateValue.with { state in
            state.collections.first(where: { collection in
                if case let .collection(value) = collection { return value.id == id }
                return false
            })
        }
    }

    private func addCollection(_ story: PeerStoryListContext.State.Item?) {
        guard self.acceptsCollectionMutation, self.collectionMutationOperationId == nil, let window = self.window else { return }
        let generation = self.collectionMutationGeneration
        guard let environment = (context as? LoomUIContextProviding)?.loomUI, let controller = StoryAlbumNamePrompt.controller(StoryAlbumNamePrompt.create, text: "", environment: environment, account: context, completion: { [weak self] text in
            guard let self, self.collectionMutationGeneration == generation else { return }
            self.createCollection(title: text, story: story)
        }) else { return }
        showModal(with: controller, for: window, animationType: .scaleCenter)
    }

    private func createCollection(title: String, story: PeerStoryListContext.State.Item?) {
        guard self.acceptsCollectionMutation, self.collectionMutationOperationId == nil,
              let peerListContext = self.peerListContext, let window = self.window else { return }
        if let story, story.id.peerId != self.peerId || story.id.id != story.storyItem.id {
            alert(for: window, info: L.unscoped.unknownError)
            return
        }
        guard !title.isEmpty else { return }
        let operationId = UUID()
        self.collectionMutationOperationId = operationId
        let requestDisposable = MetaDisposable()
        self.collectionMutationDisposable.set(requestDisposable)
        let signal = Signal<Int64?, NoError> { subscriber in
            return peerListContext.addFolder(title: title, items: story.map { [$0.storyItem] } ?? [], completion: { id in
                subscriber.putNext(id)
                subscriber.putCompletion()
            })
        }
        |> deliverOnMainQueue
        |> afterDisposed { [weak self] in
            if self?.collectionMutationOperationId == operationId {
                self?.collectionMutationOperationId = nil
            }
        }
        requestDisposable.set(showModalProgress(signal: signal, for: window).start(next: { [weak self] id in
            guard let self, self.acceptsCollectionMutation, self.collectionMutationOperationId == operationId else { return }
            if let id {
                self.updateState { current in
                    var current = current
                    current.selectedCollection = id
                    return current
                }
            } else {
                alert(for: window, info: L.unscoped.unknownError)
            }
        }))
    }

    private func updateCollection(id: Int64, title: String?) {
        guard self.acceptsCollectionMutation, self.collectionMutationOperationId == nil,
              let peerListContext = self.peerListContext, let window = self.window else { return }
        let operationId = UUID()
        self.collectionMutationOperationId = operationId
        let requestDisposable = MetaDisposable()
        self.collectionMutationDisposable.set(requestDisposable)
        let signal = Signal<Bool, NoError> { subscriber in
            let completion: (Bool) -> Void = { success in
                subscriber.putNext(success)
                subscriber.putCompletion()
            }
            if let title {
                return peerListContext.renameFolder(id: id, title: title, completion: completion)
            } else {
                return peerListContext.removeFolder(id: id, completion: completion)
            }
        }
        |> deliverOnMainQueue
        |> afterDisposed { [weak self] in
            if self?.collectionMutationOperationId == operationId {
                self?.collectionMutationOperationId = nil
            }
        }
        requestDisposable.set(showModalProgress(signal: signal, for: window).start(next: { [weak self] success in
            guard let self, self.acceptsCollectionMutation, self.collectionMutationOperationId == operationId else { return }
            if success {
                if title != nil {
                    showModalText(for: window, text: L.storyMedia.albumUpdateSuccess)
                }
            } else {
                alert(for: window, info: L.unscoped.unknownError)
            }
        }))
    }

    private func updateCollectionStories(id: Int64, added: [EngineStoryItem], removed: [Int32], successText: String?) {
        guard self.acceptsCollectionMutation, self.collectionMutationOperationId == nil,
              let folderContext = self.collectionsContexts[id], let window = self.window,
              !added.isEmpty || !removed.isEmpty else { return }
        let operationId = UUID()
        self.collectionMutationOperationId = operationId
        let requestDisposable = MetaDisposable()
        self.collectionMutationDisposable.set(requestDisposable)
        let signal = Signal<Bool, NoError> { subscriber in
            return folderContext.updateFolderStories(id: id, added: added, removed: removed, completion: { success in
                subscriber.putNext(success)
                subscriber.putCompletion()
            })
        }
        |> deliverOnMainQueue
        |> afterDisposed { [weak self] in
            if self?.collectionMutationOperationId == operationId {
                self?.collectionMutationOperationId = nil
            }
        }
        requestDisposable.set(showModalProgress(signal: signal, for: window).start(next: { [weak self] success in
            guard let self, self.acceptsCollectionMutation, self.collectionMutationOperationId == operationId else { return }
            if success {
                if let successText { showModalText(for: window, text: successText) }
            } else {
                alert(for: window, info: L.unscoped.unknownError)
            }
        }))
    }

    private func reorderCollections(from: Int64, to: Int64) {
        guard self.acceptsCollectionMutation, self.collectionMutationOperationId == nil,
              let peerListContext = self.peerListContext, let window = self.window else { return }
        let state = self.stateValue.with { $0 }
        guard state.access(self.context.peerId), from != to else { return }
        var ids = state.collections.compactMap { collection -> Int64? in
            if case let .collection(value) = collection { return value.id }
            return nil
        }
        guard let source = ids.firstIndex(of: from), let target = ids.firstIndex(of: to) else { return }
        ids.move(at: source, to: target)
        let operationId = UUID()
        self.collectionMutationOperationId = operationId
        let requestDisposable = MetaDisposable()
        self.collectionMutationDisposable.set(requestDisposable)
        let signal = Signal<Bool, NoError> { subscriber in
            return peerListContext.reorderFolders(ids: ids, completion: { success in
                subscriber.putNext(success)
                subscriber.putCompletion()
            })
        }
        |> deliverOnMainQueue
        |> afterDisposed { [weak self] in
            if self?.collectionMutationOperationId == operationId {
                self?.collectionMutationOperationId = nil
            }
        }
        requestDisposable.set(showModalProgress(signal: signal, for: window).start(next: { [weak self] success in
            guard let self, self.acceptsCollectionMutation, self.collectionMutationOperationId == operationId else { return }
            if !success { alert(for: window, info: L.unscoped.unknownError) }
        }))
    }

    public override func getRightBarViewOnce() -> BarView {
        let bar = BarView(70, controller: self)
        if standalone, let libraries = self.loomLibraries(), let controller = StoryMediaLoomController(id: "stories.media.bar", context: context, libraries: libraries) {
            controller.isEmbeddedPage = true
            controller.loadViewIfNeeded(NSMakeRect(0, 0, 70, 50))
            controller.view.autoresizingMask = [.width, .height]
            controller.view.frame = bar.bounds
            bar.addSubview(controller.view)
            self.barController = controller
        }
        return bar
    }

    public override func menuItems() -> [ContextMenuItem] {
        return profileMenuItems(select: { [weak self] in
            self?.parentController?.changeState()
        })
    }

    public func profileMenuItems(select: @escaping () -> Void) -> [ContextMenuItem] {
        let state = stateValue.with { $0 }
        
        var items: [ContextMenuItem] = []
        
        let foldersLimit = context.appConfiguration.getGeneralValue("stories_albums_limit", orElse: 16)
        
        items.append(ContextMenuItem(L.chat.contextEdit1, handler: select, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_edit")))
        
        if state.access(context.peerId), !self.isArchived, foldersLimit > state.folderCount {
            items.append(ContextSeparatorItem())
            items.append(ContextMenuItem(
                L.storyMedia.albumContextMenuAddFolder,
                handler: { [weak self] in
                    self?.addCollection(nil)
                },
                itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_add")
            ))
        }

                
        return items
    }
    
    public func setProfileTheme(_ profileTheme: StoryMediaColors?) {
        updateState { current in
            var current = current
            current.profileTheme = profileTheme
            return current
        }
    }

    public func toggleSelection() {
        
        let button = self.rightBarView as? TextButtonBarView
        
        
        updateState { current in
            var current = current
            if current.selected == nil {
                current.selected = []
            } else {
                current.selected = nil
            }
            return current
        }
        
        button?.set(text: stateValue.with { $0.selected != nil } ? L.storyMedia.done : L.storyMedia.select, for: .Normal)
    }
    
    public func openArchive() {
        if let archiveContext = self.archiveContext {
            let navigation = self.navigationController ?? context.bindings.rootNavigation()
            navigation.push(StoryMediaController(context: context, peerId: peerId, listContext: archiveContext, standalone: true, isArchived: true).analytics(.storiesArchive))
        }
    }
    
    public static func push(context: Context, peerId: PeerId, listContext: PeerStoryListContext, standalone: Bool = false, isArchived: Bool = false) {
        if let controller = context.bindings.rootNavigation().controller as? StoryMediaController {
            if controller.isArchived == isArchived && controller.standalone == standalone {
                return
            }
        }
        context.bindings.rootNavigation().push(StoryMediaController(context: context, peerId: peerId, listContext: listContext, standalone: standalone, isArchived: isArchived))
    }
    
    public init(context: Context, peerId: EnginePeer.Id, listContext: StoryListContext, standalone: Bool = false, isArchived: Bool = false, isEmbeddedInProfile: Bool = false) {
        self.isEmbeddedInProfile = isEmbeddedInProfile
        self.peerId = peerId
        self.isArchived = isArchived
        self.standalone = standalone
        self.listContext = listContext
        if !isArchived {
            self.archiveContext = .init(account: context.account, peerId: peerId, isArchived: true, folderId: nil)
        } else {
            self.archiveContext = nil
        }
        self.grid = StoryMediaGrid(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        super.init(context)
        self.bar = standalone ? .init(height: 50) : .init(height: 0)
        if isArchived {
            self.analyticsScreen = standalone ? AnalyticsScreen.storiesArchive : AnalyticsScreen.peerInfoMediaArchivedStories
        } else {
            self.analyticsScreen = .peerInfoMediaStories
        }
    }
    
    
    public override func viewDidResized(_ size: NSSize) {
        super.viewDidResized(size)
        
        updateState { current in
            var current = current
            current.width = size.width
            current.perRowCount = StoryMediaGrid.rowCount(width: size.width)
            return current
        }
    }
    
    public func selectAlbum(_ album: Int32) {
        updateState { current in
            var current = current
            current.selectedCollection = Int64(album)
            return current
        }
    }
    
    public override var removeAfterDisapper: Bool {
        return false
    }
    
    public override func viewDidLoad() {
        super.viewDidLoad()
        
        genericView.willMove = { [weak self] window in
            self?.updateState { current in
                var current = current
                current.onStage = window != nil
                return current
            }
        }
        
        let context = self.context
        let peerId = self.peerId
        let isArchived = self.isArchived
        let standalone = self.standalone

        let width = self.atomicSize.with { $0.width }
        updateState { current in
            var current = current
            current.width = width
            current.perRowCount = StoryMediaGrid.rowCount(width: width)
            return current
        }

        let maxPinLimit = context.appConfiguration.getGeneralValue("stories_pinned_to_top_count_max", orElse: 3)

        self.setCenterTitle(isArchived ? L.storyMedia.titleArchive : peerId == context.peerId ? L.storyMedia.titleMyStories : "")

        let setProfileStories: ([Int32: EngineStoryItem], Set<StoryId>?, Bool) -> Void = { [weak self] stories, selected, single in
            self?.applyProfileStories(stories, selected: selected, single: single)
        }
        let pinStories: ([Int32], String, Set<StoryId>?) -> Void = { [weak self] ids, text, selected in
            self?.applyPinStories(ids, text: text, selected: selected, maxPinLimit: maxPinLimit)
        }
        let deleteStories: ([Int32], (() -> Void)?) -> Void = { [weak self] ids, completion in
            self?.applyDeleteStories(ids, completion: completion)
        }

        let arguments = Arguments(context: context, standalone: standalone, isArchive: isArchived, isMy: peerId == context.peerId || isArchived, openStory: { [weak self] initialId in
            if let self {
                let list = self.currentContext
                let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: self.analyticsContext ?? Analytics.shared.unresolvedContext())
                StoriesAppActions.showListStoryObserved(context, list, peerId, initialId, analyticsContext: origin)
            }
        }, toggleSelected: { [weak self] storyId in
            let value = self?.stateValue.with { $0.selected != nil }
            if value == false {
                self?.parentToggleSelection?()
            }
            self?.updateState { current in
                var current = current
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
                return current
            }
        }, showArchive: { [weak self] in
            self?.openArchive()
        }, archiveSelected: { [weak self] in
            self?.archiveSelectedStories()
        }, toggleStory: { story in
            setProfileStories([story.id: story], nil, true)
        }, deleteStory: { story in
            verifyAlert_button(for: context.window, information: L.story.confirmDelete, ok: L.modal.delete, successHandler: { _ in
                deleteStories([story.id], nil)
            })
        }, deleteSelected: { [weak self] ids, message, button in
            self?.confirmDeleteSelectedStories(ids: ids, message: message, button: button, deleteStories: deleteStories)
        }, togglePinned: { [weak self] story in
            guard let self, let state = self.stateValue.with({ $0.mainState }) else { return }
            var pinned = state.pinnedIds
            let text: String
            if let index = pinned.firstIndex(of: story.id) {
                pinned.remove(at: index)
                text = L.storyMedia.tooltipUnpinned(1)
            } else {
                pinned.append(story.id)
                text = L.storyMedia.tooltipPinned(1)
            }
            pinStories(pinned, text, nil)
        }, togglePinSelected: { [weak self] in
            guard let self else { return }
            let state = self.stateValue.with { $0 }
            guard let list = state.mainState, let selected = state.selected, !selected.isEmpty,
                  selected.allSatisfy({ $0.peerId == peerId }) else { return }
            var pinned = list.pinnedIds
            for id in selected.map({ $0.id }).sorted() where !pinned.contains(id) {
                pinned.append(id)
            }
            pinStories(pinned, L.storyMedia.tooltipPinned(selected.count), selected)
        }, collection: { [weak self] collection, story in
            if collection == .add {
                self?.addCollection(story)
            } else {
                self?.updateState { current in
                    var current = current
                    current.selectedCollection = collection.stableId
                    return current
                }
            }
            self?.parentController?.currentMainPage?(self?.parentController?.genericView.mainTable, true, true)
        }, addToCollection: { [weak self] collection, story in
            self?.handleAddToCollection(collection, story: story)
        }, renameCollection: { [weak self] collection in
            self?.handleRenameCollection(collection)
        }, shareCollection: { [weak self] collection in
            self?.handleShareCollection(collection)
        }, state: { [weak self] in
            let state = self?.stateValue.with { $0 }
            return state
        })

        let foldersLimit = context.appConfiguration.getGeneralValue("stories_albums_limit", orElse: 16)

        let stateSignal: Signal<StoryListContextState, NoError> = listContext.state |> deliverOnMainQueue
        let peerSignal: Signal<EnginePeer?, NoError> = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        let combinedState = combineLatest(queue: .mainQueue(), stateSignal, peerSignal)

        actionsDisposable.add(combinedState.start(next: { [weak self] state, peer in
            self?.applyStoryMediaListUpdate(state: state, peer: peer, foldersLimit: foldersLimit)
        }))


        self.panelArguments = arguments
        if let libraries = self.loomLibraries(), let controller = StoryMediaLoomController(id: "stories.media.panel", context: context, libraries: libraries) {
            controller.isEmbeddedPage = true
            controller.loadViewIfNeeded(NSMakeRect(0, 0, genericView.frame.width, StoryMediaView.panelHeight))
            genericView.set(panel: controller.view)
            self.panelController = controller
        }
        if !standalone, let libraries = self.loomLibraries(), let controller = StoryMediaLoomController(id: "stories.media.albums", context: context, libraries: libraries) {
            controller.isEmbeddedPage = true
            controller.loadViewIfNeeded(NSMakeRect(0, 0, genericView.frame.width, 40))
            self.albumsController = controller
        }
        let media: LoomNativeControlFactory = { [weak self] element, _ in
            guard element.style.image == "storyMedia:albums", let view = self?.albumsController?.view else { return nil }
            return StoryMediaHostedView(view)
        }
        if let environment = (context as? LoomUIContextProviding)?.loomUI,
           let libraries = self.loomLibraries(),
           let controller = StoryMediaLoomController(id: "stories.media.grid", context: context, environment: grid.environment(environment), libraries: libraries, media: media, images: grid.source) {
            controller.isEmbeddedPage = true
            controller.pageElasticity = .none
            controller.loadViewIfNeeded(genericView.bounds)
            genericView.set(grid: controller)
            self.gridController = controller
        }

        let mainStatePromise: Signal<State, NoError> = statePromise.get() |> deliverOnMainQueue
        actionsDisposable.add(mainStatePromise.start(next: { [weak self] state in
            if state.state?.isCacheRead == true {
                self?.gridController?.loomView?.updateNow()
                self?.readyOnce()
            }
            self?.panelAnimated = true
            self?.onSelectionChanged?(state.selected != nil)
        }))
        
    }

    private func handleRenameCollection(_ collection: State.Collection) {
        let context = self.context
        switch collection {
        case let .collection(value):
            guard self.acceptsCollectionMutation, self.collectionMutationOperationId == nil, let window = self.window else { return }
            let generation = self.collectionMutationGeneration
            guard let environment = (context as? LoomUIContextProviding)?.loomUI, let controller = StoryAlbumNamePrompt.controller(StoryAlbumNamePrompt.rename, text: value.title, environment: environment, account: context, completion: { [weak self, weak window] text in
                guard let self, window != nil, self.collectionMutationGeneration == generation else {
                    return
                }
                self.updateCollection(id: value.id, title: text)
            }) else { return }
            showModal(with: controller, for: window, animationType: .scaleCenter)
        default:
            break
        }
    }

    private func handleShareCollection(_ collection: State.Collection) {
        let context = self.context
        switch collection {
        case let .collection(value):
            let peer = self.stateValue.with { $0.peer }
            if let address = peer?._asPeer().addressName, let window = self.window {
                AppActions.perform(.storiesShowShareLink, context, (context.meUrlPrefix + "\(address)/a/\(value.id)", window))
            }
        default:
            break
        }
    }

    private func handleAddToCollection(_ collection: State.Collection, story: StoryListContextState.Item?) {
        let context = self.context
        let peerId = self.peerId
        guard self.acceptsCollectionMutation, self.collectionMutationOperationId == nil, let window = self.window else { return }
        switch collection {
        case let .collection(value):
            guard self.collectionsContexts[value.id] != nil else { return }
            if let story {
                guard story.id.peerId == peerId, story.id.id == story.storyItem.id else {
                    alert(for: window, info: L.unscoped.unknownError)
                    return
                }
                let contains = self.stateValue.with { $0.contains(collectionId: value.id, story: story.storyItem) }
                self.updateCollectionStories(id: value.id, added: contains ? [] : [story.storyItem], removed: contains ? [story.id.id] : [], successText: contains ? L.storyMedia.albumAlertRemoved(value.title) : L.storyMedia.albumAlertAdded(value.title))
            } else {
                let generation = self.collectionMutationGeneration
                var submitted = false
                guard let controller = SelectStoryModalController(context: context, window: window, folderId: value.id, peerId: peerId, listContext: self.peerListContext, albumContext: self.collectionsContexts[value.id], callback: { [weak self] selected, unselected in
                    guard let self, self.acceptsCollectionMutation, self.collectionMutationGeneration == generation, !submitted else { return }
                    submitted = true
                    self.updateCollectionStories(id: value.id, added: selected, removed: unselected.map(\.id), successText: nil)
                }) else { return }
                showModal(with: controller, for: window)
            }
        default:
            break
        }
    }

    private func applyProfileStories(_ stories: [Int32: EngineStoryItem], selected: Set<StoryId>?, single: Bool) {
        let context = self.context
        let peerId = self.peerId
        let isArchived = self.isArchived
        guard self.acceptsStoryProfileChanges, self.profileStoriesOperationId == nil,
              self.pinStoriesOperationId == nil, self.deleteStoriesOperationId == nil, !stories.isEmpty else { return }
        let operationId = UUID()
        self.profileStoriesOperationId = operationId
        let requestDisposable = MetaDisposable()
        self.profileStoriesDisposable.set(requestDisposable)
        let updateSignal = context.engine.messages.updateStoriesArePinned(peerId: peerId, ids: stories, isPinned: isArchived)
        let mainSignal = updateSignal |> deliverOnMainQueue
        let signal = mainSignal |> afterDisposed { [weak self] in
            if self?.profileStoriesOperationId == operationId { self?.profileStoriesOperationId = nil }
        }
        requestDisposable.set(showModalProgress(signal: signal, for: context.window).start(error: { [weak self] _ in
            guard let self, self.acceptsStoryProfileChanges, self.profileStoriesOperationId == operationId else { return }
            alert(for: context.window, info: L.unscoped.unknownError)
        }, completed: { [weak self] in
            guard let self, self.acceptsStoryProfileChanges, self.profileStoriesOperationId == operationId else { return }
            if let selected {
                self.updateState { current in
                    var current = current
                    if let currentSelection = current.selected {
                        current.selected = currentSelection.subtracting(selected)
                    }
                    return current
                }
                guard self.acceptsStoryProfileChanges, self.profileStoriesOperationId == operationId else { return }
                if self.stateValue.with({ $0.selected?.isEmpty == true }) {
                    self.toggleSelection()
                }
            }
            guard self.acceptsStoryProfileChanges, self.profileStoriesOperationId == operationId else { return }
            let text: String
            let title: String?
            if isArchived {
                text = peerId.namespace == Namespaces.Peer.CloudChannel ? L.story.tooltipSavedToProfileChannel : L.story.tooltipSavedToProfile
                title = single ? L.story.tooltipSavedTitle : nil
            } else {
                text = peerId.namespace == Namespaces.Peer.CloudChannel ? L.story.tooltipRemovedFromProfileChannel : L.story.tooltipRemovedFromProfile
                title = single ? L.story.tooltipRemovedTitle : nil
            }
            showModalText(for: context.window, text: text, title: title)
        }))
    }

    private func applyPinStories(_ ids: [Int32], text: String, selected: Set<StoryId>?, maxPinLimit: Int32) {
        let context = self.context
        let peerId = self.peerId
        guard self.acceptsStoryPinning, self.pinStoriesOperationId == nil, self.profileStoriesOperationId == nil, self.deleteStoriesOperationId == nil else { return }
        guard ids.count <= maxPinLimit else {
            showModalText(for: context.window, text: L.storyMedia.tooltipLimit(Int(maxPinLimit)))
            return
        }
        let operationId = UUID()
        self.pinStoriesOperationId = operationId
        let requestDisposable = MetaDisposable()
        self.pinStoriesDisposable.set(requestDisposable)
        let updateSignal = context.engine.messages.updatePinnedToTopStories(peerId: peerId, ids: ids)
        let mainSignal = updateSignal |> deliverOnMainQueue
        let signal = mainSignal |> afterDisposed { [weak self] in
            if self?.pinStoriesOperationId == operationId { self?.pinStoriesOperationId = nil }
        }
        requestDisposable.set(showModalProgress(signal: signal, for: context.window).start(error: { [weak self] _ in
            guard let self, self.acceptsStoryPinning, self.pinStoriesOperationId == operationId else { return }
            alert(for: context.window, info: L.unscoped.unknownError)
        }, completed: { [weak self] in
            guard let self, self.acceptsStoryPinning, self.pinStoriesOperationId == operationId else { return }
            self.updateState { current in
                var current = current
                for collectionId in current.collectionStates.keys {
                    current.collectionStates[collectionId]?.pinnedIds = ids
                }
                if let selected, let currentSelection = current.selected {
                    current.selected = currentSelection.subtracting(selected)
                }
                return current
            }
            guard self.acceptsStoryPinning, self.pinStoriesOperationId == operationId else { return }
            if selected != nil, self.stateValue.with({ $0.selected?.isEmpty == true }) {
                self.toggleSelection()
            }
            guard self.acceptsStoryPinning, self.pinStoriesOperationId == operationId else { return }
            showModalText(for: context.window, text: text)
        }))
    }

    private func applyDeleteStories(_ ids: [Int32], completion: (() -> Void)?) {
        let context = self.context
        let peerId = self.peerId
        guard self.acceptsStoryDeletion, self.deleteStoriesOperationId == nil, self.profileStoriesOperationId == nil, self.pinStoriesOperationId == nil, !ids.isEmpty else { return }
        let operationId = UUID()
        self.deleteStoriesOperationId = operationId
        let requestDisposable = MetaDisposable()
        self.deleteStoriesDisposable.set(requestDisposable)
        let deleteSignal = context.engine.messages.deleteStories(peerId: peerId, ids: ids)
        let mainSignal = deleteSignal |> deliverOnMainQueue
        let signal = mainSignal |> afterDisposed { [weak self] in
            if self?.deleteStoriesOperationId == operationId { self?.deleteStoriesOperationId = nil }
        }
        requestDisposable.set(showModalProgress(signal: signal, for: context.window).start(error: { [weak self] _ in
            guard let self, self.acceptsStoryDeletion, self.deleteStoriesOperationId == operationId else { return }
            alert(for: context.window, info: L.unscoped.unknownError)
        }, completed: { [weak self] in
            guard let self, self.acceptsStoryDeletion, self.deleteStoriesOperationId == operationId else { return }
            _ = showModalSuccess(for: context.window, icon: theme.icons.successModalProgress, delay: 3).startStandalone()
            completion?()
        }))
    }

    private func archiveSelectedStories() {
        let context = self.context
        let peerId = self.peerId
        guard self.acceptsStoryProfileChanges, self.profileStoriesOperationId == nil,
              self.pinStoriesOperationId == nil, self.deleteStoriesOperationId == nil else { return }
        let state = self.stateValue.with { $0 }
        guard let selected = state.selected, !selected.isEmpty else { return }
        let list = (state.state?.items ?? []) + (state.mainState?.items ?? [])
        var stories: [Int32: EngineStoryItem] = [:]
        for selectedId in selected {
            guard selectedId.peerId == peerId, let story = list.first(where: { $0.id == selectedId }) else {
                alert(for: context.window, info: L.unscoped.unknownError)
                return
            }
            stories[story.storyItem.id] = story.storyItem
        }
        self.applyProfileStories(stories, selected: selected, single: false)
    }

    private func confirmDeleteSelectedStories(ids: [Int32], message: String, button: String, deleteStories: @escaping ([Int32], (() -> Void)?) -> Void) {
        let context = self.context
        guard self.acceptsStoryDeletion, !ids.isEmpty else { return }
        let generation = self.deleteStoriesConfirmationGeneration
        verifyAlert_button(for: context.window, information: message, ok: button, successHandler: { [weak self] _ in
            guard let self, self.deleteStoriesConfirmationGeneration == generation else { return }
            deleteStories(ids, { [weak self] in
                guard let self else { return }
                self.updateState { current in
                    var current = current
                    if let selected = current.selected {
                        current.selected = Set(selected.filter { !ids.contains($0.id) })
                    }
                    return current
                }
                if self.stateValue.with({ $0.selected?.isEmpty == true }) {
                    self.toggleSelection()
                }
            })
        })
    }

    private func applyStoryMediaListUpdate(state: StoryListContextState, peer: EnginePeer?, foldersLimit: Int32) {
        let context = self.context
        let peerId = self.peerId
        let isArchived = self.isArchived
        let prevCollections = self.stateValue.with { $0.collections }

        self.updateState { current in
            var current = current
            current.collectionStates[State.Collection.all.stableId] = state
            current.peer = peer
            if !isArchived {
                let validFolderIds = Set(state.availableFolders.map(\.id))
                current.collectionStates = current.collectionStates.filter { key, _ in
                    key == State.Collection.all.stableId || validFolderIds.contains(key)
                }
                current.collections = []
                if !state.availableFolders.isEmpty {
                    current.collections = [.all] + state.availableFolders.map { .collection(value: $0) }
                    if current.access(context.peerId), current.folderCount < foldersLimit {
                        current.collections.append(.add)
                    }
                }
                if !current.collections.contains(where: { $0.stableId == current.selectedCollection }) {
                    current.selectedCollection = State.Collection.all.stableId
                }
            }
            return current
        }
        let currentCollections = self.stateValue.with { $0.collections }

        if prevCollections != currentCollections {
            let previewsSignal = PeerStoryListContext.folderPreviews(peerId: peerId, account: context.account) |> deliverOnPrepareQueue
            self.actionsDisposable.add(previewsSignal.startStrict(next: { [weak self] value in
                self?.updateState { current in
                    var current = current
                    current.previews = .init(peer: value.peer, folder: value.1.map {
                        .init(folder: $0.folder, item: $0.item)
                    })
                    return current
                }
            }))
        }

        if state.totalCount > 0 {
            self.setCenterStatus(L.chatList.archiveStoryCount(state.totalCount).lowercased())
        } else {
            self.setCenterStatus(nil)
        }

        var validKeys: Set<Int64> = Set()
        for collection in state.availableFolders {
            if self.collectionsContexts[collection.id] == nil {
                let value = PeerStoryListContext(account: context.account, peerId: peerId, isArchived: self.isArchived, folderId: collection.id)
                self.collectionsContexts[collection.id] = value
                self.collectionsDisposable.set(value.state.start(next: { [weak self] state in
                    self?.updateState { current in
                        var current = current
                        current.collectionStates[collection.id] = state
                        return current
                    }
                }), forKey: collection.id)
            }
            validKeys.insert(collection.id)
        }

        var removeKeys: Set<Int64> = Set()
        for (key, _) in self.collectionsContexts {
            if !validKeys.contains(key) {
                removeKeys.insert(key)
            }
        }
        for key in removeKeys {
            self.collectionsContexts.removeValue(forKey: key)
            self.collectionsDisposable.set(nil, forKey: key)
        }
    }
    
    public override func escapeKeyAction() -> KeyHandlerResult {
        let selecting = self.stateValue.with({ $0.selected != nil })
        if selecting {
            self.toggleSelection()
            return .invoked
        } else {
            return super.escapeKeyAction()
        }
    }
    
    public override var enableBack: Bool {
        return true
    }
    
    public override func viewWillDisappear(_ animated: Bool) {
        self.acceptsStoryPinning = false
        self.pinStoriesOperationId = nil
        self.acceptsStoryProfileChanges = false
        self.profileStoriesOperationId = nil
        self.acceptsStoryDeletion = false
        self.deleteStoriesOperationId = nil
        self.deleteStoriesConfirmationGeneration = UUID()
        self.acceptsCollectionMutation = false
        self.collectionMutationGeneration = UUID()
        self.collectionMutationOperationId = nil
        self.collectionMutationDisposable.set(nil)
        self.pinStoriesDisposable.set(nil)
        self.profileStoriesDisposable.set(nil)
        self.deleteStoriesDisposable.set(nil)
        super.viewWillDisappear(animated)
    }
    
    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        self.acceptsStoryDeletion = true
        self.acceptsStoryPinning = true
        self.acceptsStoryProfileChanges = true
        self.acceptsCollectionMutation = true
    }
    
    deinit {
        collectionMutationDisposable.dispose()
        collectionsDisposable.dispose()
        deleteStoriesDisposable.dispose()
        pinStoriesDisposable.dispose()
        profileStoriesDisposable.dispose()
        actionsDisposable.dispose()
    }
}
