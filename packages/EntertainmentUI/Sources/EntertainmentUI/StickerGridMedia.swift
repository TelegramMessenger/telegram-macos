import AppAnalytics
import ChatModeTypes
import ChatPermissions
import EmojiCatalog
import Foundation
import FoundationUtils
import InAppSettings
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import LottiePlayer
import PickerHitTest
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils

public final class StickersPanelChat {
    public private(set) var interactions: EntertainmentInteractions?
    public private(set) weak var chatInteraction: (any ChatInteractionProtocol)?
    public private(set) var peerId = PeerId(0)
    fileprivate var onUpdate: (() -> Void)?

    public init() {}

    func bindPicker(peerId: PeerId, interaction: (any ChatInteractionProtocol)?) {
        interactions = EntertainmentInteractions(.stickers, peerId: peerId)
        chatInteraction = interaction
        self.peerId = peerId
    }
    public func update(interactions: EntertainmentInteractions, chatInteraction: any ChatInteractionProtocol) {
        self.interactions = interactions
        self.chatInteraction = chatInteraction
        self.peerId = chatInteraction.peerId
        onUpdate?()
    }
}

public final class StickerGridMedia: LoomMediaViewport, LoomBoundLibrary, LoomAppDataHost {
    static func collectionId(_ key: String) -> ItemCollectionId? {
        let parts = key.split(separator: "_")
        guard parts.count == 2, let namespace = Int32(parts[0]), let id = Int64(parts[1]) else { return nil }
        return ItemCollectionId(namespace: namespace, id: id)
    }

    typealias Source = StickerGridSource<TelegramMediaFile, EmojiSearchCategories.Group, Signal<TelegramMediaFile?, NoError>>
    private typealias Asset = (file: TelegramMediaFile?, emoji: Int64?, pending: Signal<TelegramMediaFile?, NoError>?)

    private final class Page {
        static let capacity = 64
        let center: ItemCollectionViewEntryIndex
        let ids: Set<Int64>
        var initial: [Int64: TelegramMediaFile]?

        init(_ position: Int, _ id: ItemCollectionId, _ items: ArraySlice<StickerPackItem>, warm: Bool) {
            center = .init(collectionIndex: Int32(position), collectionId: id, itemIndex: items[items.startIndex + items.count / 2].index)
            ids = Set(items.map { $0.file.fileId.id })
            if warm { initial = Dictionary(items.map { ($0.file.fileId.id, $0.file._parse()) }, uniquingKeysWith: { first, _ in first }) }
        }
    }

    private final class Loaded {
        let page: Page
        let result = Promise<[Int64: TelegramMediaFile]>()
        var files: [Int64: TelegramMediaFile]?

        init(_ page: Page, _ engine: TelegramEngine) {
            self.page = page
            if let initial = page.initial {
                files = initial
                page.initial = nil
                result.set(.single(initial))
            } else {
                result.set(engine.stickerPage(page.center, page.ids, Page.capacity) |> deliverOnMainQueue |> map { [weak self] files in
                    self?.files = files
                    return files
                })
            }
        }
    }

    private struct Pack {
        let entry: ItemCollectionInfoEntry, info: StickerPackCollectionInfo, value: Value
        let positions: [Int64: Int], pages: [Page]
    }

    private struct PageResult {
        var files: [TelegramMediaFile] = [], references: [String: StickerPackReference] = [:]
        mutating func add(_ file: TelegramMediaFile, animated: Bool = false) -> Value {
            let token = files.count
            files.append(file)
            return StickerGridMedia.item(file, token: token, animated: animated)
        }
    }

    let context: any AccountContextProtocol
    let chat: StickersPanelChat
    let lifecycle = EmojiesDataLifecycle()
    let featuredPacks = PanelFeaturedPacks<FeaturedStickerPackItem>(isUnread: { $0.unread }, id: { AnyHashable($0.info.id) })
    let onStage = ValuePromise<Bool>(true, ignoreRepeated: true)
    let peerId = ValuePromise<PeerId>(PeerId(0), ignoreRepeated: true)
    private let viewport = StickerViewport()
    lazy var avatars = LoomPeerAvatars.make(account: context.account, fallback: LoomClosureImageSource(prefix: "stickerPanel:g:") { [weak self] name in
        guard let id = name.split(separator: ":").dropFirst(2).first else { return nil }
        return self?.categories[String(id)]?.categoryIcon()
    })
    weak var view: LoomView? {
        didSet {
            guard view !== oldValue else { return }
            view?.pacesHostedStartsWhileScrolling = true
        }
    }
    var categories: [String: EmojiSearchCategories.Group] = [:]
    var chatUpdate: (() -> Void)?
    private let loaded = LoomMediaCache<ObjectIdentifier, Loaded>(capacity: 6)
    private var installedPacks: [String: Pack] = [:]
    private typealias PackItems = (hash: Int32, first: MediaId?, count: Int, items: [StickerPackItem]); private var packItems: [ItemCollectionId: PackItems] = [:]
    private var files: [Int64: TelegramMediaFile] = [:], searchFiles: [Int64: TelegramMediaFile] = [:]
    private var references: [String: StickerPackReference] = [:], searchReferences: [String: StickerPackReference] = [:]
    private let searchRequest = MetaDisposable(), prefetch = DisposableSet()
    private var staged: PageResult?, revision = 0, preloaded = Set<ItemCollectionId>()
    private let mode: EntertainmentViewControllerMode
    private let menuDisposable = MetaDisposable()
    private var menuSource: (name: String, source: Source)?
    private let dragDisposable = MetaDisposable()
    private var draggedSource: (name: String, source: Source)?
    private var cells: [String: Weak<StickersPanelCell>] = [:]
    private weak var observed: (any ChatInteractionProtocol)?
    private let chatDisposable = MetaDisposable()

    private var bindsPicker = false

    public convenience init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let mode = arguments.state["mode"]?.asString.flatMap(EntertainmentViewControllerMode.init(rawValue:)) else { return nil }
        let supplied: StickersPanelChat? = arguments.native("chat"), chat = supplied ?? StickersPanelChat()
        if supplied == nil {
            chat.bindPicker(peerId: arguments.state["peerId"]?.asInt.map { PeerId(Int64($0)) } ?? context.peerId, interaction: arguments.native("chatInteraction"))
        }
        self.init(context: context, mode: mode, chat: chat)
        bindsPicker = supplied == nil
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        let libraries = LoomLibraries([LoomTelegramLibraries.stickerPanel, LoomTelegramLibraries.ui])
        LoomMediaCommand.install(libraries, host: self)
        if #available(macOS 14.0, *) { screen.state["canCreate"] = true }
        (screen.libraries, screen.layers, screen.images) = (libraries, layers, avatars)
    }

    public func attach(_ screen: LoomScreenController) {
        if bindsPicker { chat.interactions?.bindPicker(screen, close: mode == .intro) }
        screen.analyticsScreen = analyticsScreen
        screen._frameRect = NSMakeRect(0, 0, 350, 350)
    }

    init(context: any AccountContextProtocol, mode: EntertainmentViewControllerMode, chat: StickersPanelChat) {
        self.context = context
        self.chat = chat
        self.mode = mode
        self.peerId.set(chat.peerId)
        chat.onUpdate = { [weak self] in
            guard let self else { return }
            self.peerId.set(self.chat.peerId)
            self.observeChat()
            self.chatUpdate?()
        }
    }

    deinit {
        searchRequest.dispose()
        prefetch.dispose()
        chatDisposable.dispose()
        dragDisposable.dispose()
        menuDisposable.dispose()
        featuredPacks.stop()
        lifecycle.invalidate()
    }

    public func observe(_ request: LoomReadRequest, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        switch request.fields {
        case .stickerGrid(let inputLive):
            guard inputLive else {
                loaded.reset()
                installedPacks.removeAll()
                files.removeAll()
                searchFiles.removeAll()
                return {}
            }
            return catalog(update)
        case .featuredState(let inputLive):
            guard inputLive else {
                update(["count": 0, "loaded": true, "unread": false])
                return {}
            }
            featuredPacks.start(context.account.viewTracker.featuredStickerPacks(), onStage: onStage.get(), firstLoadDelay: 1.0, queue: prepareQueue)
            let disposable = (combineLatest(featuredPacks.snapshot.get(), featuredPacks.hasUnread.get()) |> deliverOnMainQueue).start(next: { snapshot, unread in
                update(["count": .int(snapshot.items.count), "loaded": .bool(snapshot.isLoaded), "unread": .bool(unread)])
            })
            return { [featuredPacks] in disposable.dispose(); featuredPacks.stop() }
        case .stickerRestriction:
            chatUpdate = { [weak self] in
                let chatInteraction = self?.chat.chatInteraction
                let banned = chatInteraction.flatMap { bannedPermission(from: $0.presentationPeer, for: .banSendStickers, cachedData: $0.presentationCachedData) }
                let bannedValue: Value = banned.map { ["until": .int(Int($0.until)), "personal": .bool($0.personal)] } ?? .null
                let price = chatInteraction?.presentationSendPaidMessageStars?.value
                update(["banned": bannedValue, "paidMessageStars": price.map { .int(Int($0)) } ?? .null])
            }
            observeChat()
            chatUpdate?()
            return { [weak self] in self?.chatUpdate = nil }
        case .stickerCategories:
            guard mode != .selectAvatar else {
                update([])
                return {}
            }
            var categoryRevision = 0
            return (combineLatest(context.engine.stickers.emojiSearchCategories(kind: .combinedChatStickers), themeSignal) |> deliverOnMainQueue).start(next: { [weak self] categories, presentation in
                guard let self else { return }
                categoryRevision &+= 1
                let groups = categories?.groups ?? []
                self.categories = Dictionary(groups.map { (String($0.id), $0) }, uniquingKeysWith: { first, next in
                    self.mode == .intro && next.kind == .greeting && first.kind != .greeting ? next : first
                })
                update(.list(groups.map { group in
                    let icon = self.categories[String(group.id)]?.categoryIcon(theme: presentation)
                    return ["id": .string(String(group.id)), "title": .string(group.title),
                            "icon": icon == nil ? .null : .string("stickerPanel:g:\(group.id):\(categoryRevision)"),
                            "greeting": .bool(group.kind == .greeting), "premium": .bool(group.kind == .premium),
                            "identifiers": .list(group.identifiers.map(Value.string))]
                }))
            }).dispose
        default: return {}
        }
    }

    public func perform(_ request: LoomActionRequest, call: LoomCall) {
        switch request.fields {
        case .searchStickers: search(request, call)
        case .cancelStickerSearch: searchRequest.set(nil); staged = nil
        case .retainStickerSearch: retain(request)
        case .favoriteSticker(_, let mediaKey, _), .unfavoriteSticker(let mediaKey), .removeRecentSticker(let mediaKey):
            actionSource(mediaKey)?.resolve { [engine = context.engine] file in
                if request.operation == .removeRecentSticker {
                    engine.stickers.removeRecentlyUsedSticker(fileReference: .recentSticker(media: file))
                } else if request.operation == .unfavoriteSticker {
                    _ = removeSavedSticker(postbox: engine.account.postbox, mediaId: file.fileId).start()
                } else if case .favoriteSticker(let event, _, let limit) = request.fields {
                    _ = (saveFavoriteSticker(file, engine: engine, limit: limit) |> deliverOnMainQueue).start(next: { call.send(event, [.bool($0 != nil)]) })
                }
            }
        default: break
        }
    }

    public func write(_ request: LoomWriteRequest, call: LoomCall) {
        guard case .installSet(let key) = request.fields, let reference = packReference(key) else { return call.fail("pack") }
        let engine = context.engine
        let signal = engine.stickers.loadedStickerPack(reference: reference, forceActualized: false)
            |> filter { if case .result = $0 { return true }; return false } |> take(1)
            |> mapToSignal { result -> Signal<String, NoError> in
                guard case let .result(info, items, _) = result else { return .complete() }
                return engine.stickers.addStickerPackInteractively(info: info._parse(), items: items) |> map { _ in Self.key(info.id) }
            }
        call.complete(signal, value: Value.string)
    }

    public func observeRelease(_ update: @escaping (Bool, Value?, Double) -> Void) -> () -> Void {
        lifecycle.attach(release: { [weak self] in
            let position = self?.view?.scrollPosition()
            self?.release()
            update(true, position?.key, Double(position?.offset ?? 0))
        }, rebuild: { update(false, nil, 0) })
        return { [weak self] in self?.lifecycle.invalidate() }
    }

    public func viewport(_ call: LoomCall, scrolled: Bool) -> (Value, Double)? {
        view = call.origin as? LoomView
        if scrolled { self.scrolled() }
        guard let view, let scroll = view.firstScroll() else { return nil }
        return (view.scrollPosition(of: scroll)?.key ?? .null, Double(scroll.scrollOffset.y))
    }

    public func perform(_ command: LoomMediaCommand, _ call: LoomCall) {
        switch command {
        case let .visibility(event): visibility(event)
        case let .scroll(header, section, revision, event):
            view = (call.origin as? LoomView) ?? view
            let offset = scroll(header: header, section: section)
            call.send(event, [revision, offset.map { .double(Double($0)) } ?? .null])
        case .top:
            guard let screen = call.ownerScreen else { return }
            screen.loomView?.setScrollPosition(nil)
            screen.pageScrollToTop(animated: true, completion: { _ in })
        case let .restore(key, offset):
            DispatchQueue.main.async { [weak self] in self?.restorePosition(key.map { .init(key: $0, offset: CGFloat(offset)) }) }
        case let .send(name, packId, silent, schedule):
            actionSource(name)?.resolve { self.send($0, name: name, packId: packId, silent: silent, schedule: schedule) }
        case let .premium(name):
            actionSource(name)?.resolve { file in
                guard let anchor = self.cells[name]?.value?.anchor() else { return }
                self.chat.interactions?.showStickerPremium(file, anchor)
            }
        case let .openSet(key):
            if let reference = packReference(key) { showPack(reference) }
        case let .openMediaSet(key):
            if let reference = file(media: key)?.stickerReference { showPack(reference) }
        case .favoriteLimit:
            AppActions.perform(.featureShowPremiumLimit, context, (.faveStickers, nil))
        case .createSticker:
            guard #available(macOS 14.0, *) else { return }
            let screen = call.ownerScreen
            let chatInteraction = chat.chatInteraction
            let analyticsContext = chatInteraction.map { Analytics.shared.captureContext(engine: context.engine, peerId: $0.peerId, inherited: screen?.analyticsContext) } ?? Analytics.shared.unresolvedContext()
            presentCreateSticker(context: context, chatInteraction: chatInteraction, analyticsContext: analyticsContext)
        case let .pin(id): pinMenu(id)
        case let .drag(name, ended):
            guard let dragItem = chat.interactions?.dragItem,
                  let window = (call.origin as? LoomView)?.window else { return }
            let point = window.mouseLocationOutsideOfEventStream
            self.drag(name: name, ended: ended) { file in
                dragItem(.file(file), nil, ended ? .ended(point) : .moved(point))
            }
        case .peek:
            guard let view = call.origin as? LoomView, let window = view.hostWindow else { return }
            let preview = PickerPressPreview(view: view, picker: .grid, cell: { [weak self] name in self?.cells[name]?.value?.anchor() as? PlatformHost }) { [weak self] name in
                self?.file(media: name)
            }
            guard let name = preview.media(at: window.pointerLocation) else { return }
            self.actionSource(name)?.resolve { _ in
                if Platform.current.input.pressedMouseButtons & 1 != 0 {
                    startModalPreviewHandle(preview, window: window, context: self.context)
                }
            }
        }
    }

    var analyticsScreen: AnalyticsScreen? { viewport.analyticsScreen(mode: mode.rawValue).flatMap(AnalyticsScreen.init(rawValue:)) }
    var layers: LoomHostedLayerFactory {
        { [weak self] element in
            guard let self else { return nil }
            let name = element.style.image
            guard let source = self.source(media: name) else { return nil }
            let cell = StickersPanelCell(context: self.context, source: source)
            if name.hasPrefix(stickerCellPrefix) { self.track(cell, name: name) }
            return cell
        }
    }

    func release() {
        loaded.reset()
        installedPacks.removeAll()
        files.removeAll()
        searchFiles.removeAll()
        references.removeAll()
        searchReferences.removeAll()
        menuSource = nil
        menuDisposable.set(nil)
        draggedSource = nil
        dragDisposable.set(nil)
        cells.removeAll()
    }

    func restorePosition(_ position: LoomView.LoomScrollPosition?) {
        if let position {
            view?.setScrollPosition(position)
        }
        lifecycle.didApplyTransition()
    }

    func visibility(_ event: String) {
        lifecycle.visibility(event, onStage: onStage.set, beforeDisappearing: { activity(false) })
    }

    func observeChat() {
        guard observed !== chat.chatInteraction else { return }
        chatDisposable.set(nil)
        observed = chat.chatInteraction
        guard let observed else { return }
        let updates = observed.stickerPresentationUpdates
            |> distinctUntilChanged(isEqual: { $0.restriction == $1.restriction && $0.canSchedule == $1.canSchedule })
            |> deliverOnMainQueue
        chatDisposable.set(updates.start(next: { [weak self] _ in self?.chatUpdate?() }))
    }

    private func activity(_ isPresent: Bool) {
        guard let chatInteraction = chat.chatInteraction, chatInteraction.peerId.toInt64() != 0 else { return }
        context.account.updateLocalInputActivity(peerId: chatInteraction.activitySpace, activity: .choosingSticker, isPresent: isPresent)
    }

    func scrolled() {
        guard viewport.reportsChoosing(visible: lifecycle.isVisible) else { return }
        activity(true)
    }

    func scroll(header: String, section: String) -> CGFloat? {
        guard let view else { return nil }
        if let page = installedPacks[section]?.pages.first { load(page) }

        let scroll = view.firstScroll()
        let measured = scroll.flatMap { view.contentOffset(of: header, in: $0) }
        switch viewport.tabPlacement(measured: measured.map { Double($0) }) {
        case let .measured(offset, animated):
            guard let scroll else { return nil }
            view.scroll(scroll, toOffset: CGFloat(offset), animated: animated)
            return scroll.scrollOffset.y
        case let .anchor(offset):
            view.setScrollPosition(.init(key: .string(header), offset: CGFloat(offset)))
            view.updateNow()
            return view.firstScroll()?.scrollOffset.y
        case nil:
            return nil
        }
    }

    func showPack(_ reference: StickerPackReference) {
        guard let peerId = chat.chatInteraction?.peerId else { return }
        context.showStickerPacks([.stickers(reference)], peerId: peerId)
    }

    func send(_ file: TelegramMediaFile, name: String, packId: String, silent: Bool, schedule: Bool) {
        if let slowMode = chat.chatInteraction?.presentationSlowMode, slowMode.hasLocked {
            if let anchor = cells[name]?.value?.anchor() { showSlowModeTimeoutTooltip(slowMode, at: .init(host: anchor, rect: anchor.bounds)) }
            return
        }
        if !schedule, let chatInteraction = chat.chatInteraction, let layer = cells[name]?.value?.sticker, let anchor = cells[name]?.value?.anchor() {
            chatInteraction.sendFlight?.launch(from: anchor, layer, mediaId: file.fileId)
        }
        chat.interactions?.sendSticker(file, silent, schedule, StickerGridMedia.collectionId(packId))
    }

    func pinMenu(_ name: String) {
        menuSource = nil
        menuDisposable.set(nil)
        guard !name.isEmpty, let source = actionSource(name) else { return }
        menuSource = (name, source)
        if case .loading = source {
            menuDisposable.set(source.resolve { [weak self] file in self?.menuSource = (name, .file(file)) })
        }
    }

    func drag(name: String, ended: Bool, apply: @escaping (TelegramMediaFile) -> Void) {
        let source = draggedSource?.name == name ? draggedSource?.source : actionSource(name)
        draggedSource = ended ? nil : source.map { (name, $0) }
        dragDisposable.set(source?.resolve(apply))
    }

    func actionSource(_ name: String) -> Source? {
        Source.action(name, menu: menuSource, visible: cells[name]?.value?.sticker?.file, media: source(media: name))
    }

    func file(media name: String) -> TelegramMediaFile? {
        guard case let .file(file)? = actionSource(name) else { return nil }
        return file
    }

    func source(media name: String) -> Source? {
        Source.media(name, categories: categories) { self.asset($0, $1, $2) }
    }

    private func track(_ cell: StickersPanelCell, name: String) {
        cells = cells.filter { _, cell in cell.value != nil }
        cells[name] = Weak(cell)
    }

    private func packReference(_ key: String) -> StickerPackReference? {
        references[key] ?? searchReferences[key]
    }

    @discardableResult
    private func load(_ page: Page) -> Loaded {
        let id = ObjectIdentifier(page)
        return loaded.item(id) ?? loaded.store(Loaded(page, context.engine), for: id)
    }

    private func asset(_ kind: String, _ section: String, _ key: String) -> Asset? {
        switch kind {
        case "t":
            guard let pack = installedPacks["pack." + section] else { return nil }
            switch key {
            case "resource": return (pack.info.thumbnailFile(preview: true), nil, nil)
            case "fileId": return (nil, pack.info.thumbnailFileId, nil)
            case "firstItem": return ((pack.entry.firstItem as? StickerPackItem)?.file._parse(), nil, nil)
            default: return nil
            }
        case "c":
            guard let id = Int64(key) else { return nil }
            guard let pack = installedPacks[section] else { return (searchFiles[id] ?? files[id], nil, nil) }
            guard let index = pack.positions[id] else { return nil }
            let page = index / Page.capacity
            if page > 0, index % Page.capacity < 12 { load(pack.pages[page - 1]) }
            if page + 1 < pack.pages.count, index % Page.capacity >= Page.capacity - 12 { load(pack.pages[page + 1]) }
            let current = load(pack.pages[page])
            if let file = current.files?[id] { return (file, nil, nil) }
            return (nil, nil, current.result.get() |> take(1) |> map { $0[id] })
        default: return nil
        }
    }

    private static func key(_ id: ItemCollectionId) -> String { "\(id.namespace)_\(id.id)" }

    private static func item(_ file: TelegramMediaFile, token: Int? = nil, animated: Bool = false) -> Value {
        let hasSet = file.attributes.contains { if case .Sticker(_, .some, _) = $0 { return true }; return false }
        var fields = facts(TelegramMediaFile.Accessor(file), hasSet)
        if let token {
            fields["token"] = .int(token)
            if animated { fields["animated"] = .bool(file.isAnimatedSticker) }
        } else {
            fields["animatedSticker"] = .bool(file.isAnimatedSticker)
            fields["staticSticker"] = .bool(file.isStaticSticker)
        }
        return .record(fields)
    }

    private static func facts(_ file: TelegramMediaFile.Accessor, _ hasSet: Bool) -> LoomRecord {
        ["id": .string(String(file.fileId.id)), "premium": .bool(file.isPremiumSticker),
         "w": file.dimensions.map { .int(Int($0.width)) } ?? .null, "h": file.dimensions.map { .int(Int($0.height)) } ?? .null,
         "label": .string(file.stickerDisplayText ?? ""), "set": .bool(hasSet)]
    }

    private func installed() -> Signal<[Pack], NoError> {
        let namespace = Namespaces.ItemCollection.CloudStickerPacks, store = context.account.postbox
        let key: PostboxViewKey = .itemCollectionInfos(namespaces: [namespace])
        return store.combinedView(keys: [key]) |> mapToSignal { view in
            let entries = (view.views[key] as? ItemCollectionInfosView)?.entriesByNamespace[namespace] ?? []
            return store.transaction { transaction -> [Pack] in
                var packs: [Pack] = [], fresh: [ItemCollectionId: PackItems] = [:]
                for (i, entry) in entries.enumerated() {
                    guard let info = entry.info as? StickerPackCollectionInfo else { continue }
                    let first = (entry.firstItem as? StickerPackItem)?.file.fileId
                    let files: [StickerPackItem]
                    if let hit = self.packItems[entry.id], hit.hash == info.hash, hit.first == first, hit.count == Int(entry.count) { files = hit.items } else { files = transaction.getItemCollectionItems(collectionId: entry.id).compactMap { $0 as? StickerPackItem }; fresh[entry.id] = (info.hash, first, Int(entry.count), files) }
                    let cover: Value = ["resource": .bool(info.thumbnail != nil), "fileId": .bool(info.thumbnailFileId != nil), "firstItem": .bool(entry.firstItem is StickerPackItem)]
                    let value: Value = ["packId": .string(Self.key(info.id)), "title": .string(info.title), "shortName": .string(info.shortName),
                                        "cover": cover, "items": .list(files.map { .record(Self.facts($0.file, false)) })]
                    let positions = Dictionary(files.enumerated().map { ($0.element.file.fileId.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
                    let pages = stride(from: 0, to: files.count, by: Page.capacity).map { start in
                        Page(i, entry.id, files[start..<min(start + Page.capacity, files.count)], warm: packs.isEmpty && start == 0)
                    }
                    packs.append(Pack(entry: entry, info: info, value: value, positions: positions, pages: pages))
                }
                self.packItems = fresh
                return packs
            }
        }
    }

    private func catalog(_ update: @escaping (Value) -> Void) -> () -> Void {
        let engine = context.engine, store = context.account.postbox, blocked = context.premiumIsBlocked
        let group = peerId.get() |> mapToSignal { id -> Signal<(PeerSpecificStickerPackData, Peer)?, NoError> in
            guard id.toInt64() != 0 else { return .single(nil) }
            return engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) |> mapToSignal { peer -> Signal<(PeerSpecificStickerPackData, Peer)?, NoError> in
                guard let peer = peer?._asPeer() as? TelegramChannel, case .group = peer.info else { return .single(nil) }
                return engine.peers.peerSpecificStickerPack(peerId: id) |> map { ($0, peer) }
            }
        }
        let savedKey: PostboxViewKey = .orderedItemList(id: Namespaces.OrderedItemList.CloudSavedStickers)
        let recentKey: PostboxViewKey = .orderedItemList(id: Namespaces.OrderedItemList.CloudRecentStickers)
        let lists = store.combinedView(keys: [savedKey, recentKey])
        let stream = combineLatest(queue: prepareQueue, lists, installed(), group)
        |> map { [weak self] view, packs, group -> (Value, () -> Void) in
            let saved = (view.views[savedKey] as? OrderedItemListView)?.items ?? []
            let recent = (view.views[recentKey] as? OrderedItemListView)?.items ?? []
            var files: [Int64: TelegramMediaFile] = [:], refs: [String: StickerPackReference] = [:], peers: [Peer] = []
            func record(_ file: TelegramMediaFile) -> Value {
                if files[file.fileId.id] == nil { files[file.fileId.id] = file }
                return Self.item(file)
            }
            func remember(_ info: StickerPackCollectionInfo) {
                refs[Self.key(info.id)] = .id(id: info.id.id, accessHash: info.accessHash)
            }
            let favorites = saved.compactMap { $0.contents.get(SavedStickerItem.self).map { record($0.file._parse()) } }
            let recents = recent.compactMap { $0.contents.get(RecentMediaItem.self).map { record($0.media._parse()) } }
            var specific: Value = .null
            if let (data, peer) = group, let (accessor, items) = data.packInfo {
                let info = accessor._parse()
                remember(info)
                peers.append(peer)
                specific = ["packId": .string(Self.key(info.id)), "title": .string(info.title), "avatar": .string(LoomPeerAvatars.name(peer.id)),
                            "items": .list(items.compactMap { ($0 as? StickerPackItem).map { record($0.file._parse()) } })]
            }
            for pack in packs { remember(pack.info) }
            let value: Value = ["saved": saved.isEmpty ? .null : .list(favorites), "recent": recent.isEmpty ? .null : .list(recents),
                                "group": specific, "installed": .list(packs.map(\.value)), "premiumBlocked": .bool(blocked)]
            return (value, { [weak self] in
                guard let self else { return }
                self.installedPacks = Dictionary(packs.map { ("pack." + Self.key($0.entry.id), $0) }, uniquingKeysWith: { _, last in last })
                self.files = files
                self.references = refs
                if let page = packs.first?.pages.first, page.initial != nil { self.load(page) }
                self.avatars.update(peers)
                self.viewport.contentChanges()
            })
        }
        return (stream |> deliverOnMainQueue).start(next: { value, bind in bind(); update(value) }).dispose
    }

    private static func page(_ local: FoundStickerSets?, _ remote: FoundStickerSets?, _ related: ([FoundStickerItem], Bool),
                             _ premium: [TelegramMediaFile], _ category: Bool, _ limit: Int) -> (Value, PageResult) {
        var result = PageResult(), counts: [ItemCollectionId: Int] = [:]
        func encode(_ sets: FoundStickerSets?) -> Value {
            guard let sets else { return .null }
            let count = Value.int(sets.entries.count)
            guard limit > 0 else { return ["entryCount": count] }
            let infos = sets.infos.compactMap { _, raw, _, installed -> Value? in
                guard let info = raw as? StickerPackCollectionInfo else { return nil }
                let id = key(info.id)
                if result.references[id] == nil { result.references[id] = .id(id: info.id.id, accessHash: info.accessHash) }
                return ["packId": .string(id), "title": .string(info.title), "shortName": .string(info.shortName), "count": .int(Int(info.count)), "installed": .bool(installed)]
            }
            let previews = sets.entries.compactMap { entry -> Value? in
                let pack = entry.index.collectionId
                guard let sticker = entry.item as? StickerPackItem, counts[pack, default: 0] < limit else { return nil }
                counts[pack, default: 0] += 1
                return ["packId": .string(key(pack)), "file": result.add(sticker.file._parse())]
            }
            return ["infos": .list(infos), "entries": .list(previews), "entryCount": count]
        }
        let value: Value = ["local": encode(local), "remote": encode(remote),
            "categorySearch": .bool(category), "relatedFinal": .bool(related.1), "relatedCount": .int(related.0.count),
            "related": .list(related.0.map { result.add($0.file, animated: true) }), "premium": .list(premium.map { result.add($0) })]
        return (value, result)
    }

    private func search(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard case .searchStickers(let inputEvent, let inputGeneration, let inputQuery, let inputCategory, let inputPreviewLimit, let inputOptions) = requestAction.fields else { return }
        let engine = context.engine, language = Platform.current.input.keyboardLocale, sticker = inputOptions["stickerQuery"]?.asString
        let category = inputCategory.isEmpty ? nil : categories[inputCategory]
        let premium: Signal<[TelegramMediaFile], NoError> = inputOptions["premium"] == .bool(true)
            ? PickerEmojiData.orderedMedia(context.account.postbox, listId: Namespaces.OrderedItemList.CloudPremiumStickers) |> map { $0.map { $0.media._parse() } } : .single([])
        let local: Signal<FoundStickerSets?, NoError>, remote: Signal<FoundStickerSets?, NoError>, related: Signal<([FoundStickerItem], Bool), NoError>
        if let category {
            local = .single(nil)
            remote = .single(nil)
            related = engine.stickers.searchStickers(category: category) |> map { ($0.items, $0.isFinalResult) }
        } else if inputOptions["packs"] == .bool(true) {
            local = engine.stickers.searchStickerSets(query: inputQuery) |> map(Optional.some)
            remote = .single(nil) |> then(engine.stickers.searchStickerSetsRemotely(query: inputQuery) |> delay(0.2, queue: prepareQueue) |> map(Optional.some))
            related = PickerEmojiData.keywords(context, query: inputQuery, complete: inputOptions["completeMatch"] == .bool(true)) |> mapToSignal { emojis in
                var seen = Set<String>()
                let emoticons = emojis.map(\.basicEmoji.0).filter { seen.insert($0).inserted }
                return engine.stickers.searchStickers(query: sticker, emoticon: emoticons, inputLanguageCode: language) |> map { ($0.items, $0.isFinalResult) }
            }
        } else {
            local = .single(nil)
            remote = .single(FoundStickerSets())
            related = .single(([], true))
        }
        let initial = Signal<([FoundStickerItem], Bool), NoError>.single(([], false)) |> then(related |> delay(0.15, queue: prepareQueue))
        let pages = combineLatest(queue: prepareQueue, local, remote, initial, premium)
            |> map { Self.page($0, $1, $2, $3, category != nil, inputPreviewLimit) }
        searchRequest.set((pages |> deliverOnMainQueue).start(next: { [weak self] value, page in
            guard let self else { return }
            self.revision += 1
            self.staged = page
            call.send(inputEvent, [Value.int(inputGeneration), value, .int(self.revision)])
        }))
    }

    private func retain(_ requestAction: LoomActionRequest) {
        guard case .retainStickerSearch(let inputRevision, let inputFiles, let inputPacks) = requestAction.fields else { return }
        guard inputRevision == revision, let page = staged else { return }
        staged = nil
        var files: [Int64: TelegramMediaFile] = [:], refs: [String: StickerPackReference] = [:]
        for token in inputFiles {
            guard let index = token.asInt, page.files.indices.contains(index) else { continue }
            let file = page.files[index]
            if files[file.fileId.id] == nil { files[file.fileId.id] = file }
        }
        for pack in inputPacks {
            guard let reference = page.references[pack.text] else { continue }
            refs[pack.text] = reference
            guard let id = Self.collectionId(pack.text) else { continue }
            if preloaded.insert(id).inserted {
                prefetch.add(preloadedFeaturedStickerSet(network: context.account.network, postbox: context.account.postbox, id: id).start())
            }
        }
        searchFiles = files
        searchReferences = refs
    }

}

private extension TelegramEngine {
    func stickerPage(_ center: ItemCollectionViewEntryIndex, _ ids: Set<Int64>, _ count: Int) -> Signal<[Int64: TelegramMediaFile], NoError> {
        let store = account.postbox
        return store.itemCollectionsView(orderedItemListCollectionIds: [], namespaces: [center.collectionId.namespace], aroundIndex: center, count: count + 2)
            |> take(1) |> mapToSignal { view -> Signal<[Int64: TelegramMediaFile], NoError> in
                var files: [Int64: TelegramMediaFile] = [:]
                for entry in view.entries where entry.index.collectionId == center.collectionId {
                    if let item = entry.item as? StickerPackItem, ids.contains(item.file.fileId.id) { files[item.file.fileId.id] = item.file._parse() }
                }
                if files.count == ids.count { return .single(files) }
                return store.transaction { transaction in
                    var result = files
                    for case let item as StickerPackItem in transaction.getItemCollectionItems(collectionId: center.collectionId) {
                        let id = item.file.fileId.id
                        if ids.contains(id), result[id] == nil { result[id] = item.file._parse() }
                    }
                    return result
                }
            }
    }
}

fileprivate extension StickerGridSource where File == TelegramMediaFile, Category == EmojiSearchCategories.Group, Pending == Signal<TelegramMediaFile?, NoError> {
    @discardableResult
    func resolve(_ apply: @escaping (TelegramMediaFile) -> Void) -> Disposable? {
        switch self {
        case let .file(file):
            apply(file)
            return nil
        case let .loading(signal):
            return signal.start(next: { file in
                if let file { apply(file) }
            })
        case .emoji, .category:
            return nil
        }
    }
}

private final class StickersPanelCell: LoomLayerProvider {
    private typealias Playback = StickerPlayback<LottiePlayPolicy>
    private static let plans: [StickerPlaybackKey: Playback] = {
        guard let document = try? LoomScreenSource.bundled(id: "entertainment.picker.playback", bundle: .module).bundledDocument() else { return [:] }
        let runtime = LoomRuntime(document: document, trust: .app)
        guard runtime.handle("loadStickerPlayback"), let variants = runtime.value(of: "stickerPlaybackVariants")?.asList else { return [:] }

        var plans: [StickerPlaybackKey: Playback] = [:]
        for value in variants {
            guard case let .record(record) = value, let rows = record["playable"]?.asList else { continue }
            let attached = rows.compactMap { $0.asList?.map { $0 == .bool(true) } }
            let animation: LottiePlayPolicy
            switch record["animation"]?.asString {
            case "loop": animation = .loop
            case "once": animation = .toEnd(from: 0)
            case "last": animation = .toEnd(from: .max)
            default: continue
            }
            let facts = StickerPlaybackKey(category: record["category"] == .bool(true), liteStickers: record["liteStickers"] == .bool(true),
                                          liteEmoji: record["liteEmoji"] == .bool(true))
            if let plan = Playback(animation: animation, attached: attached) { plans[facts] = plan }
        }
        return plans
    }()

    let nativeContent: LoomHostLayer = SimpleLayer()
    var playsMedia: Bool { true }
    private(set) var sticker: InlineStickerItemLayer?
    private weak var view: LoomView?
    private weak var element: Element?
    private var playback: Playback?
    private var playable = false
    private let context: any AccountContextProtocol
    private var source: StickerGridMedia.Source
    private var pending: Disposable?
    private var tint: LoomColor?
    private var size: NSSize = .zero

    init(context: any AccountContextProtocol, source: StickerGridMedia.Source) {
        self.context = context
        self.source = source
        if case .loading = source {
            pending = source.resolve { [weak self] file in
                guard let self else { return }
                self.source = .file(file)
                withoutLayerActions { self.install() }
            }
        }
    }

    deinit { pending?.dispose() }

    func attached(to host: LoomHost?) {
        view = host as? LoomView
        sticker?.superview = host as? PlatformHost
        updatePlayback()
    }

    func anchor() -> LoomPresentationHost? {
        guard let element, layer.superlayer != nil else { return nil }
        return view?.popoverAnchor(id: element.style.id)
    }

    func setPlayable(_ playable: Bool) {
        guard self.playable != playable else { return }
        self.playable = playable
        updatePlayback()
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        self.element = element
        guard size.width > 0, size.height > 0 else { return }
        let tint = theme.colorOrNil(element.style.foreground)
        guard size != self.size || tint != self.tint else { return }
        self.size = size
        self.tint = tint
        install()
    }

    private var isCategory: Bool {
        if case .category = source { return true }
        return false
    }

    private func install() {
        guard size.width > 0, size.height > 0 else { return }
        sticker?.removeFromSuperlayer()
        sticker = nil
        playback = Self.plans[StickerPlaybackKey(category: isCategory, liteStickers: context.isLite(.stickers), liteEmoji: context.isLite(.emoji))]
        let animation = playback?.animation ?? .loop
        let layer: InlineStickerItemLayer
        let tint = self.tint
        switch source {
        case .loading: return
        case let .file(file):
            if let tint {
                layer = InlineStickerItemLayer(account: context.account, file: file, size: size, playPolicy: animation, tint: tint)
            } else {
                layer = InlineStickerItemLayer(account: context.account, file: file, size: size, playPolicy: animation)
            }
        case let .emoji(fileId):
            layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size, playPolicy: animation, tint: tint ?? LoomColor.clear)
        case let .category(group):
            layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: group.id, file: nil, emoji: ""), size: size, playPolicy: animation, getColors: { _ in tint.map { [LottieColor(keyPath: "", cgColor: $0)] } ?? [] }, ignorePreview: true)
        }
        layer.superview = view as? PlatformHost
        layer.frame = size.bounds
        self.layer.addSublayer(layer)
        sticker = layer
        updatePlayback()
    }

    private func updatePlayback() {
        sticker?.isPlayable = playback?.allows(windowAttached: view?.window != nil, visible: playable) ?? false
    }
}
