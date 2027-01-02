import ChatModeTypes
import Foundation
import InAppSettings
import InputDataUI
import Localization
import LoomCore
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMediaImages
import TelegramTheme
import TelegramUtils
import InstantPageDocument; import InstantPageRendering

public final class InstantPageArticle: LoomScreenLibrary, LoomPageBackend {
    public func observe(_ read: LoomReadRequest, _: LoomCall, _: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        let update: (Value) -> Void = { emit(LoomAppDataUpdate($0)) }
        switch read.fields {
        case .articleDocument: return subscribeDocument(update)
        case let .articleTables(widths): return subscribeTables(.list(widths), update)
        case .articleAudio:
            audioPlayback.attach(update)
            return { [weak self] in self?.audioPlayback.detach() }
        case .articleMedia:
            let token = mediaWatcher.attach(update)
            return { [weak self] in self?.mediaWatcher.detach(token) }
        default: return nil
        }
    }

    func publish(_ value: Value) {
        guard case let .list(command) = value, let name = command.first?.asString else { return }
        let args = command.dropFirst()
        switch name {
        case "openUrl":
            guard args.count == 3, let url = args.first?.asString else { return }
            let event = command[3].text
            openUrl(url: url, webpageId: ArticleIdentifiers.decodeMediaId(command[2].text)) { [weak self] progress in
                if !event.isEmpty { _ = self?.screen?.handle(event, [.double(Double(progress))]) }
            }
        case "openExternalUrl":
            if let url = args.first?.asString, !url.isEmpty { LinkHooks.openExternalLink(url, false) }
        case "openMedia":
            if let index = args.first?.asInt { openMedia(index) }
        case "toggleAudio":
            if let id = args.first?.asString { toggleAudio(audioId: id) }
        case "seekAudio":
            if args.count == 2, let progress = command[2].asDouble { audioPlayback.seek(id: command[1].text, progress: progress) }
        case "toggleMediaFetch":
            if let key = args.first?.asString { mediaWatcher.toggle(key) }
        case "progress": onProgress?(args.first ?? .null)
        case "leave": if case let .record(details)? = args.first { leave(details) }
        default: break
        }
    }

    public let context: any AccountContextProtocol
    public let url: String
    var onProgress: ((Value) -> Void)?

    public var defaultBarTitle: String {
        guard case let .Loaded(content) = webPage.content else { return "" }
        return content.websiteName ?? ""
    }

    var values: [String: Value] {
        guard case let .Loaded(content) = webPage.content else { return [:] }
        return ["url": content.url.isEmpty ? .null : .string(content.url), "title": .string(content.title ?? ""), "websiteName": content.websiteName.map { .string($0) } ?? .null]
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        (screen.media, screen.layers, screen.images) = (mediaFactory, hostedLayers, images)
    }

    public func attach(_ screen: LoomScreenController) {
        screen.onPublish = publish
        self.screen = screen
    }

    func openAnchor(_ anchor: String) {
        _ = screen?.handle("openAnchor", [.string(anchor)])
    }

    private static let itemPrefix = "instant-page-item:"

    private let anchor: String?
    private weak var screen: LoomScreenController?

    public private(set) var webPage: TelegramMediaWebpage {
        didSet {
            if case let .Loaded(content) = webPage.content {
                instantPage = content.instantPage?._parse()
            }
        }
    }
    public private(set) var instantPage: InstantPage?
    private var appearance: InstantViewAppearance?
    private var currentTheme: TelegramPresentationTheme = theme
    private var stored: InstantPageStoredState?
    private var codeHighlightRefreshPending = false

    private let coverImages: LoomMediaImages
    private let images: LoomChainedImageSource
    private let mediaWatcher: InstantPageMediaWatcher
    private var source: InstantPageSource?
    private var tables: (widths: Value, update: (Value) -> Void)?
    private let audioPlayback: InstantPageAudioPlayback
    private var interactiveGallery: InteractionContentViewProtocol?

    private var codeHighlights: [InstantPageCodeHighlight<Never>] = [] {
        didSet {
            let current = Set(codeHighlights.map(ObjectIdentifier.init))
            for highlight in oldValue where !current.contains(ObjectIdentifier(highlight)) {
                highlight.removeObserver(owner: self)
            }
        }
    }

    private let documentPromise = ValuePromise<Value>(ignoreRepeated: true)

    private let loadWebpageDisposable = MetaDisposable()
    private var subscriptions: DisposableSet?

    public init(
        context: any AccountContextProtocol,
        url: String,
        webPage: TelegramMediaWebpage,
        anchor: String? = nil
    ) {
        self.context = context
        self.url = url
        self.anchor = anchor
        self.webPage = webPage
        let covers = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        let watcher = InstantPageMediaWatcher(context: context)
        self.coverImages = covers
        self.mediaWatcher = watcher
        self.images = LoomChainedImageSource(.prefix(LoomMediaImages.prefix), fallback: covers, localTransforms: { _ in true }) { [weak watcher] name, size, scale, options, update in
            guard let request = covers.loadOwn(name, size: size, scale: scale, options: options, update: update) else { return nil }
            let key = String(name.dropFirst(LoomMediaImages.prefix.count))
            watcher?.hold(key)
            return LoomImageRequest { [weak watcher] in
                request.cancel()
                watcher?.release(key)
            }
        }
        self.audioPlayback = InstantPageAudioPlayback(context: context)
        if case let .Loaded(content) = webPage.content {
            self.instantPage = content.instantPage?._parse()
        }
    }

    deinit {
        for highlight in codeHighlights {
            highlight.removeObserver(owner: self)
        }
        stopSubscriptions()
    }

    private static func itemKey(from imageName: String) -> String? {
        guard imageName.hasPrefix(itemPrefix) else { return nil }
        return String(imageName.dropFirst(itemPrefix.count))
    }

    private var hostedLayers: LoomHostedLayerFactory {
        return { [weak self] element in
            guard let self, let file = self.source?.drawn.first(where: { $1.gifName(key: $0) == element.image })?.value.file else { return nil }
            return InstantPageGifLayer(engine: self.context.engine, file: file)
        }
    }

    private var mediaFactory: LoomNativeControlFactory {
        return { [weak self] element, changed in
            guard let key = Self.itemKey(from: element.image), let embed = self?.source?.embeds[key] else { return nil }
            return embed.control(changed)
        }
    }

    private func currentPageTheme() -> InstantPageTheme {
        instantPageThemeForType(currentTheme.insantPageThemeType, settings: appearance ?? .defaultSettings)
    }

    func subscribeDocument(_ update: @escaping (Value) -> Void) -> () -> Void {
        startSubscriptionsIfNeeded()
        if source == nil { rebuildSource() }
        let disposable = documentPromise.get().start(next: update)
        return { [weak self] in
            disposable.dispose()
            self?.stopSubscriptions()
        }
    }

    private func startSubscriptionsIfNeeded() {
        guard subscriptions == nil else { return }
        let account = context.account, subscriptions = DisposableSet()
        self.subscriptions = subscriptions
        let observer = NotificationCenter.default.addObserver(forName: instantPageCodeHighlightDidUpdate, object: nil, queue: .main) { [weak self] notification in
            guard let keys = notification.object as? Set<InstantPageCodeHighlightKey> else { return }
            self?.refreshCodeHighlights(keys: keys)
        }
        subscriptions.add(ActionDisposable { NotificationCenter.default.removeObserver(observer) })
        subscriptions.add((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] app in
            guard let self, self.currentTheme !== app.presentation else { return }
            self.currentTheme = app.presentation
            self.publishDocument()
        }))
        subscriptions.add((combineLatest(context.engine.storedArticleState(webPage.webpageId.id), ivAppearance(engine: context.engine)) |> deliverOnMainQueue).start(next: { [weak self] stored, appearance in
            guard let self else { return }
            (self.stored, self.appearance) = (stored, appearance)
            self.publishDocument()
        }))
        subscriptions.add((actualizedWebpage(account: account, webpage: webPage) |> deliverOnMainQueue).start(next: { [weak self] in self?.updateWebPage($0) }))
    }

    private func leave(_ details: LoomRecord) {
        guard let top = screen?.platformView?.rowPosition(in: "articleScroll"), let block = Int32(top.key.text.dropFirst("block_".count)) else { return }
        let details = details.compactMap { key, expanded in Int32(key).map { InstantPageStoredState.Details(index: $0, expanded: expanded.isTruthy, details: []) } }
        context.engine.storeArticleState(InstantPageStoredState(block: block, offset: Double(-top.offset), details: details), webPage.webpageId.id)
    }

    private func stopSubscriptions() {
        subscriptions?.dispose()
        subscriptions = nil
        loadWebpageDisposable.set(nil)
    }

    private func subscribeTables(_ widths: Value, _ update: @escaping (Value) -> Void) -> () -> Void {
        tables = (widths, update)
        publishTables()
        return { [weak self] in
            if self?.tables?.widths == widths { self?.tables = nil }
        }
    }

    private func publishTables() {
        guard let source, let tables else { return }
        tables.update(source.layout(tables.widths, theme: currentPageTheme()))
    }

    private func updateWebPage(_ next: TelegramMediaWebpage) {
        guard webPage != next else { return }
        webPage = next
        codeHighlights = []
        screen?.titleText = defaultBarTitle
        rebuildSource()
    }

    private func openUrl(url: String, webpageId: EngineMedia.Id?, progress: @escaping (CGFloat) -> Void) {
        loadWebpageDisposable.set(nil)
        AppActions.perform(.instantPageOpenUrl, context, (url, webpageId, source?.misnamedLinks.contains(url) == true, screen?.window, progress, { [weak self] in self?.loadWebpageDisposable.set($0) }))
    }

    private func openMedia(_ index: Int) {
        guard let gallery = source?.gallery, gallery.indices.contains(index) else { return }
        interactiveGallery = screen?.interactionContent { ($0.base as? Int).map { "media_\($0)" } }
        context.openGallery(.instant(gallery.map { .init(index: $0.index, media: $0.media, webpage: $0.webpage) }, index: index), from: interactiveGallery)
    }

    private func toggleAudio(audioId: String) {
        guard let media = source?.audio[audioId] else { return }
        audioPlayback.toggle(id: audioId, media: media)
    }

    private func refreshCodeHighlights(keys: Set<InstantPageCodeHighlightKey>? = nil) {
        for highlight in codeHighlights where keys?.contains(highlight.key) ?? true {
            highlight.refresh(owner: self) { [weak self, weak highlight] changed in
                guard changed, let self, let highlight,
                      self.codeHighlights.contains(where: { $0 === highlight }),
                      !self.codeHighlightRefreshPending else { return }
                self.codeHighlightRefreshPending = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in
                    guard let self else { return }
                    self.codeHighlightRefreshPending = false
                    self.rebuildSource()
                }
            }
        }
    }

    private func rebuildSource() {
        let previous = source?.drawn.keys
        let source = InstantPageSource(page: instantPage ?? InstantPage(blocks: [], media: [:], isComplete: false, rtl: false, url: "", views: nil), webPage: webPage)
        self.source = source
        coverImages.remove(previous?.filter { source.drawn[$0] == nil } ?? [])
        coverImages.update(source.drawn.mapValues { $0.item(account: context.account) })
        mediaWatcher.update(source.drawn)
        audioPlayback.sync(items: source.audio)
        codeHighlights = source.codeHighlights
        refreshCodeHighlights()
        publishDocument()
        if !source.embeds.isEmpty {
            screen?.platformView?.invalidateMedia { $0.hasPrefix(Self.itemPrefix) }
        }
    }

    private func publishDocument() {
        guard let source, appearance != nil else { return }
        documentPromise.set(.record(source.document(theme: currentPageTheme(), ring: currentTheme.colors.blackTransparent).merging([
            "ready": true,
            "storedDetails": .record(Dictionary(stored?.details.map { ("\($0.index)", .bool($0.expanded)) } ?? []) { $1 }),
            "anchor": .string(anchor ?? ""),
            "read": stored?.position ?? .null,
        ]) { $1 }))
        publishTables()
    }
}

extension ArticleIdentifiers {
    static let findProjection = LoomTextFindProjection(localize: { key, args in
        translate(key: key, args.map { value -> CVarArg in
            if let number = value.asInt { return number }
            return value.text
        })
    })
}

private extension TelegramEngine {
    func storedArticleState(_ id: Int64) -> Signal<InstantPageStoredState?, NoError> {
        data.get(EngineData.Item.ItemCache.Item(collectionId: ApplicationSpecificItemCacheCollectionId.instantPageStoredState, id: EngineItemCacheEntryId.key(id))) |> map { $0?.get(InstantPageStoredState.self) }
    }

    func storeArticleState(_ state: InstantPageStoredState, _ id: Int64) {
        _ = itemCache.put(collectionId: ApplicationSpecificItemCacheCollectionId.instantPageStoredState, id: EngineItemCacheEntryId.key(id), item: state).start()
    }
}
