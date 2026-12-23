import ChatPermissions
import Foundation
import LoomAppKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import InlineStickerLayer
import LottiePlayer
import TelegramTheme
import TelegramUtils
import TelegramMedia
import FoundationUtils
import InputDataUI
import ChatModeTypes
import AppAnalytics
import LoomCore
import LoomUI
import LoomTelegramAPI
import LoomTelegram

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

public final class StickerGridMedia: LoomMediaViewport, LoomBoundLibrary {
    static let mediaPrefix = "stickerPanel:"

    static func collectionId(_ key: String) -> ItemCollectionId? {
        let parts = key.split(separator: "_")
        guard parts.count == 2, let namespace = Int32(parts[0]), let id = Int64(parts[1]) else { return nil }
        return ItemCollectionId(namespace: namespace, id: id)
    }

    enum Source {
        case file(TelegramMediaFile)
        case emoji(Int64)
        case category(EmojiSearchCategories.Group)
        case loading(Signal<TelegramMediaFile?, NoError>)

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

    private final class ViewportPlanner {
        private static let document = try? LoomScreenSource.bundled(id: "entertainment.stickers.viewport", bundle: .module).bundledDocument()
        private lazy var runtime = Self.document.map { LoomRuntime(document: $0, trust: .app) }

        enum TabPlacement {
            case measured(offset: CGFloat, animated: Bool)
            case anchor(offset: CGFloat)
        }

        func tabPlacement(measured: CGFloat?) -> TabPlacement? {
            guard let runtime, runtime.handle("resolveTabPlacement", [measured.map { .double(Double($0)) } ?? .null]),
                  case let .record(plan)? = runtime.value(of: "tabPlacement"),
                  let offset = plan["offset"]?.asDouble else { return nil }
            switch plan["kind"]?.asString {
            case "measured":
                return .measured(offset: CGFloat(offset), animated: plan["animated"] == .bool(true))
            case "anchor":
                return .anchor(offset: CGFloat(offset))
            default:
                return nil
            }
        }

        func analyticsScreen(_ mode: EntertainmentViewControllerMode) -> AnalyticsScreen? {
            guard let runtime, runtime.handle("planAnalytics", [.string(mode.rawValue)]) else { return nil }
            return runtime.value(of: "analyticsScreen")?.asString.flatMap(AnalyticsScreen.init(rawValue:))
        }

        func scrollActivityMask() -> Int {
            guard let runtime, runtime.handle("planScrollActivity", []) else { return 0 }
            return runtime.value(of: "scrollActivityMask")?.asInt ?? 0
        }

    }

    let context: any AccountContextProtocol
    let chat: StickersPanelChat
    let lifecycle = EmojiesDataLifecycle()
    let featuredPacks = PanelFeaturedPacks<FeaturedStickerPackItem>(isUnread: { $0.unread }, id: { AnyHashable($0.info.id) })
    let onStage = ValuePromise<Bool>(true, ignoreRepeated: true)
    let peerId = ValuePromise<PeerId>(PeerId(0), ignoreRepeated: true)
    private static let activityMask = ViewportPlanner().scrollActivityMask()
    private let scrollActivityMask = StickerGridMedia.activityMask
    private let viewportPlanner = ViewportPlanner()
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
    private var lookup: Lookup?
    private var reference: ((String) -> StickerPackReference?)?
    private var choosing: ((PeerActivitySpace, Bool) -> Void)?
    private let mode: EntertainmentViewControllerMode
    private let menuDisposable = MetaDisposable()
    private var menuSource: (name: String, source: Source)?
    private let dragDisposable = MetaDisposable()
    private var draggedSource: (name: String, source: Source)?
    private var cells: [String: Weak<StickersPanelCell>] = [:]
    private weak var observed: (any ChatInteractionProtocol)?
    private let chatDisposable = MetaDisposable()
    private var applying = 0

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
        chatDisposable.dispose()
        dragDisposable.dispose()
        menuDisposable.dispose()
        featuredPacks.stop()
        lifecycle.invalidate()
    }

    public typealias Asset = (file: TelegramMediaFile?, emoji: Int64?, pending: Signal<TelegramMediaFile?, NoError>?)
    public typealias Lookup = (String, String, String) -> Asset?
    public var grid: (queue: Queue, peer: Signal<PeerId, NoError>, blocked: () -> Bool,
        bind: (@escaping Lookup, @escaping (String) -> StickerPackReference?, [Peer]) -> Void,
        activity: (@escaping (PeerActivitySpace, Bool) -> Void) -> Void,
        avatar: (PeerId) -> String, featured: (Signal<[FeaturedStickerPackItem], NoError>, @escaping (Int, Bool, Bool) -> Void) -> () -> Void,
        categories: EmojiSearchCategories.Kind?, icons: (Signal<EmojiSearchCategories?, NoError>) -> Signal<[(EmojiSearchCategories.Group, String?)], NoError>,
        restriction: (@escaping (Int32?, Bool, Int64?) -> Void) -> () -> Void) {
        (prepareQueue, peerId.get(), { self.context.premiumIsBlocked }, { lookup, reference, peers in
            self.lookup = lookup
            self.reference = reference
            self.avatars.update(peers)
            self.applying += 1
            DispatchQueue.main.async { [weak self] in self?.applying -= 1 }
        }, { self.choosing = $0 }, LoomPeerAvatars.name, { [featuredPacks, onStage] signal, update in
            featuredPacks.start(signal, onStage: onStage.get(), firstLoadDelay: 1.0, queue: prepareQueue)
            let disposable = (combineLatest(featuredPacks.snapshot.get(), featuredPacks.hasUnread.get()) |> deliverOnMainQueue).start(next: { snapshot, unread in
                update(snapshot.items.count, snapshot.isLoaded, unread)
            })
            return { disposable.dispose(); featuredPacks.stop() }
        }, mode == .selectAvatar ? nil : .combinedChatStickers, { signal in
            var revision = 0
            return combineLatest(signal, themeSignal) |> deliverOnMainQueue |> map { [self] categories, presentation in
                revision &+= 1
                let groups = categories?.groups ?? []
                self.categories = Dictionary(groups.map { (String($0.id), $0) }, uniquingKeysWith: { first, next in
                    mode == .intro && next.kind == .greeting && first.kind != .greeting ? next : first
                })
                return groups.map { group in
                    let icon = self.categories[String(group.id)]?.categoryIcon(theme: presentation)
                    return (group, icon == nil ? nil : "stickerPanel:g:\(group.id):\(revision)")
                }
            }
        }, { [self] emit in
            chatUpdate = { [weak self] in
                let chatInteraction = self?.chat.chatInteraction
                let banned = chatInteraction.flatMap { bannedPermission(from: $0.presentationPeer, for: .banSendStickers, cachedData: $0.presentationCachedData) }
                emit(banned?.until, banned?.personal ?? false, chatInteraction?.presentationSendPaidMessageStars?.value)
            }
            observeChat()
            chatUpdate?()
            return { [weak self] in self?.chatUpdate = nil }
        })
    }

    public var media: (category: (String) -> EmojiSearchCategories.Group?, language: () -> String, resolve: (String, @escaping (TelegramMediaFile) -> Void) -> Void) {
        ({ self.categories[$0] }, { Platform.current.input.keyboardLocale }, { name, done in self.actionSource(name)?.resolve(done) })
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
            if let reference = reference?(key) { showPack(reference) }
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
            guard let view = call.origin as? LoomView, let window = view.window as? Window else { return }
            let preview = PickerPressPreview(view: view, picker: .grid, cell: { [weak self] name in self?.cells[name]?.value?.anchor() as? PlatformHost }) { [weak self] name in
                self?.file(media: name)
            }
            guard let name = preview.media(at: window.mouseLocationOutsideOfEventStream) else { return }
            self.actionSource(name)?.resolve { _ in
                if Platform.current.input.pressedMouseButtons & 1 != 0 {
                    startModalPreviewHandle(preview, window: window, context: self.context)
                }
            }
        }
    }

    var analyticsScreen: AnalyticsScreen? { viewportPlanner.analyticsScreen(mode) }
    var layers: LoomHostedLayerFactory {
        { [weak self] element in
            guard let self, element.style.image.hasPrefix(Self.mediaPrefix) else { return nil }
            let name = element.style.image
            guard let source = self.source(media: name) else { return nil }
            let cell = StickersPanelCell(context: self.context, source: source)
            if name.hasPrefix(Self.mediaPrefix + "c:") { self.track(cell, name: name) }
            return cell
        }
    }

    func release() {
        lookup = nil
        reference = nil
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
        choosing?(chatInteraction.activitySpace, isPresent)
    }

    func scrolled() {
        let flags = (lifecycle.isVisible ? 2 : 0) + (applying == 0 ? 0 : 1)
        guard scrollActivityMask & (1 << flags) != 0 else { return }
        activity(true)
    }

    func scroll(header: String, section: String) -> CGFloat? {
        guard let view else { return nil }
        _ = lookup?("prefetch", section, "")

        let scroll = view.firstScroll()
        let measured = scroll.flatMap { view.contentOffset(of: header, in: $0) }
        switch viewportPlanner.tabPlacement(measured: measured) {
        case let .measured(offset, animated):
            guard let scroll else { return nil }
            view.scroll(scroll, toOffset: offset, animated: animated)
            return scroll.scrollOffset.y
        case let .anchor(offset):
            view.setScrollPosition(.init(key: .string(header), offset: offset))
            view.updateNow()
            return view.firstScroll()?.scrollOffset.y
        case nil:
            return nil
        }
    }

    func showPack(_ reference: StickerPackReference) {
        guard let peerId = chat.chatInteraction?.peerId else { return }
        LoomScreens.present(stickerSetScreen(context: context, [.stickers(reference)], peerId: peerId), for: context.window)
    }

    func send(_ file: TelegramMediaFile, name: String, packId: String, silent: Bool, schedule: Bool) {
        if let slowMode = chat.chatInteraction?.presentationSlowMode, slowMode.hasLocked {
            if let anchor = cells[name]?.value?.anchor() { showSlowModeTimeoutTooltip(slowMode, at: .init(host: anchor, rect: anchor.bounds)) }
            return
        }
        if !schedule, let chatInteraction = chat.chatInteraction, let layer = cells[name]?.value?.sticker, let anchor = cells[name]?.value?.anchor() {
            EntertainmentUIHooks.shared.launchSendFlight(chatInteraction, anchor, anchor.bounds, layer, file.fileId)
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
        if let menuSource, menuSource.name == name { return menuSource.source }
        if let file = cells[name]?.value?.sticker?.file { return .file(file) }
        return source(media: name)
    }

    func file(media name: String) -> TelegramMediaFile? {
        guard case let .file(file)? = actionSource(name) else { return nil }
        return file
    }

    func source(media name: String) -> Source? {
        guard name.hasPrefix(Self.mediaPrefix) else { return nil }
        let parts = name.dropFirst(Self.mediaPrefix.count).split(separator: ":")
        guard parts.count >= 2 else { return nil }
        if parts[0] == "g" { return categories[String(parts[1])].map(Source.category) }
        guard parts.count == 3, let asset = lookup?(String(parts[0]), String(parts[1]), String(parts[2])) else { return nil }
        return asset.file.map(Source.file) ?? asset.emoji.map(Source.emoji) ?? asset.pending.map(Source.loading)
    }

    private func track(_ cell: StickersPanelCell, name: String) {
        cells = cells.filter { _, cell in cell.value != nil }
        cells[name] = Weak(cell)
    }

}

private struct StickerPanelPlayback {
    let animation: LottiePlayPolicy
    private let attached: [[Bool]]

    private struct Facts: Hashable {
        var category: Bool
        var liteStickers: Bool
        var liteEmoji: Bool
    }

    static let paused = Self(animation: .loop, attached: [[false, false], [false, false]])

    private static let plans: [Facts: Self] = {
        guard let document = try? LoomScreenSource.bundled(id: "entertainment.picker.playback", bundle: .module).bundledDocument() else { return [:] }
        let runtime = LoomRuntime(document: document, trust: .app)
        guard runtime.handle("loadStickerPlayback"), let variants = runtime.value(of: "stickerPlaybackVariants")?.asList else { return [:] }

        var plans: [Facts: Self] = [:]
        for value in variants {
            guard case let .record(record) = value, let rows = record["playable"]?.asList else { continue }
            let attached = rows.compactMap { $0.asList?.map { $0 == .bool(true) } }
            guard attached.count == 2, attached.allSatisfy({ $0.count == 2 }) else { continue }
            let animation: LottiePlayPolicy
            switch record["animation"]?.asString {
            case "loop": animation = .loop
            case "once": animation = .toEnd(from: 0)
            case "last": animation = .toEnd(from: .max)
            default: continue
            }
            let facts = Facts(category: record["category"] == .bool(true), liteStickers: record["liteStickers"] == .bool(true),
                              liteEmoji: record["liteEmoji"] == .bool(true))
            plans[facts] = Self(animation: animation, attached: attached)
        }
        return plans
    }()

    static func resolve(category: Bool, liteStickers: Bool, liteEmoji: Bool) -> Self {
        plans[Facts(category: category, liteStickers: liteStickers, liteEmoji: liteEmoji)] ?? paused
    }

    func allows(windowAttached: Bool, visible: Bool) -> Bool {
        attached[windowAttached ? 1 : 0][visible ? 1 : 0]
    }
}

private final class StickersPanelCell: LoomLayerProvider {
    let nativeContent: LoomHostLayer = SimpleLayer()
    var playsMedia: Bool { true }
    private(set) var sticker: InlineStickerItemLayer?
    private weak var view: LoomView?
    private weak var element: Element?
    private var playback = StickerPanelPlayback.paused
    private var playable = false
    private let context: any AccountContextProtocol
    private var source: StickerGridMedia.Source
    private var pending: Disposable?
    private var tint: CGColor?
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

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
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
        playback = StickerPanelPlayback.resolve(category: isCategory, liteStickers: context.isLite(.stickers), liteEmoji: context.isLite(.emoji))
        let layer: InlineStickerItemLayer
        let tint = self.tint
        switch source {
        case .loading: return
        case let .file(file):
            if let tint {
                layer = InlineStickerItemLayer(account: context.account, file: file, size: size, playPolicy: playback.animation, tint: tint)
            } else {
                layer = InlineStickerItemLayer(account: context.account, file: file, size: size, playPolicy: playback.animation)
            }
        case let .emoji(fileId):
            layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size, playPolicy: playback.animation, tint: tint ?? CGColor.clear)
        case let .category(group):
            layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: group.id, file: nil, emoji: ""), size: size, playPolicy: playback.animation, getColors: { _ in tint.map { [LottieColor(keyPath: "", cgColor: $0)] } ?? [] }, ignorePreview: true)
        }
        layer.superview = view as? PlatformHost
        layer.frame = size.bounds
        self.layer.addSublayer(layer)
        sticker = layer
        updatePlayback()
    }

    private func updatePlayback() {
        sticker?.isPlayable = playback.allows(windowAttached: view?.window != nil, visible: playable)
    }
}
