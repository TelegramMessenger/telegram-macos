import TelegramMedia
import ChatModeTypes
import Cocoa
import InAppSettings
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LockdownMode
import LoomUI
import Postbox
import RangeSet
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramTheme
import TelegramUtils
import Colors; import FoundationUtils
import InstantPageRendering

public typealias ArticleBinding = (key: String, close: () -> Void, appearance: Signal<InstantViewAppearance, NoError>,
    stored: (TelegramMediaWebpage) -> Signal<InstantPageStoredState?, NoError>, actualize: (TelegramMediaWebpage) -> Signal<TelegramMediaWebpage, NoError>)

public extension AppAction where Input == InstantPageArticle, Output == ArticleBinding? {
    static var articleData: Self { .init("articles.session") }
}

public final class InstantPageArticle: LoomScreenLibrary {
    public func subscribe(_ source: String, widths: Value, update: @escaping (Value) -> Void) -> () -> Void {
        switch source {
        case "articles.document": return session.subscribeDocument(update)
        case "articles.tables": return session.subscribeTables(widths, update)
        case "articles.audio":
            session.audioPlayback.attach(update)
            return { [weak session] in session?.audioPlayback.detach() }
        case "articles.mediaStatus":
            let token = session.mediaWatcher.attach(update)
            return { [weak session] in session?.mediaWatcher.detach(token) }
        default: break
        }
        return {}
    }

    func publish(_ value: Value) {
        guard case let .list(command) = value, let name = command.first?.asString else { return }
        let args = Array(command.dropFirst())
        switch name {
        case "openUrl":
            guard args.count == 3, let url = args.first?.asString else { return }
            let event = args[2].text
            session.openUrl(url: url, webpageId: ArticleIdentifiers.decodeMediaId(args[1].text)) { [weak session] progress in
                if !event.isEmpty { _ = session?.screen?.handle(event, [.double(Double(progress))]) }
            }
        case "openExternalUrl":
            if let url = args.first?.asString, !url.isEmpty { LinkHooks.shared.openExternalLink(url, false) }
        case "openMedia":
            if let index = args.first?.asInt { session.openMedia(index) }
        case "toggleAudio":
            if let id = args.first?.asString { session.toggleAudio(audioId: id) }
        case "seekAudio":
            if args.count == 2, let progress = args[1].asDouble { session.audioPlayback.seek(id: args[0].text, progress: progress) }
        case "toggleMediaFetch":
            if let key = args.first?.asString { session.mediaWatcher.toggle(key) }
        case "progress": onProgress?(args.first ?? .null)
        default: break
        }
    }

    public let context: any AccountContextProtocol
    public let url: String
    var onProgress: ((Value) -> Void)?

    public var webPage: TelegramMediaWebpage {
        session.webPage
    }

    public var instantPage: InstantPage? {
        session.instantPage
    }

    public var defaultBarTitle: String {
        guard case let .Loaded(content) = webPage.content else { return "" }
        return content.websiteName ?? ""
    }

    var values: [String: Value] {
        guard case let .Loaded(content) = webPage.content else { return [:] }
        return ["url": content.url.isEmpty ? .null : .string(content.url), "title": .string(content.title ?? ""), "websiteName": content.websiteName.map { .string($0) } ?? .null]
    }

    let session: InstantPageSession

    public init(
        context: any AccountContextProtocol,
        url: String,
        webPage: TelegramMediaWebpage,
        anchor: String? = nil
    ) {
        self.context = context
        self.url = url
        self.session = InstantPageSession(context: context, webPage: webPage, anchor: anchor)
        self.session.article = self
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        (screen.media, screen.layers, screen.images) = (session.mediaFactory, session.hostedLayers, session.images)
    }

    public func attach(_ screen: LoomScreenController) {
        screen.onPublish = publish
        session.screen = screen
    }

    func openAnchor(_ anchor: String) {
        _ = session.screen?.handle("openAnchor", [.string(anchor)])
    }
}

enum ArticleIdentifiers {
    static let findProjection = LoomTextFindProjection(localize: { key, args in
        translate(key: key, args.map { value -> CVarArg in
            if let number = value.asInt { return number }
            return value.text
        })
    })

    static func encodeMediaId(_ id: MediaId?) -> String {
        guard let id else { return "" }
        return "\(id.namespace):\(id.id)"
    }

    static func decodeMediaId(_ raw: String) -> MediaId? {
        guard !raw.isEmpty else { return nil }
        let parts = raw.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let ns = Int32(parts[0]), let id = Int64(parts[1]) else { return nil }
        return MediaId(namespace: ns, id: id)
    }
}

private final class InstantPageGalleryInteractive: InteractionContentViewProtocol {
    private let lookup: (AnyHashable) -> NSView?

    init(_ lookup: @escaping (AnyHashable) -> NSView?) {
        self.lookup = lookup
    }

    func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> NSView? {
        lookup(stableId)
    }

    func interactionControllerDidFinishAnimation(interactive _: Bool, for stableId: AnyHashable) {}

    func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView) {}

}

final class InstantPageSession {
    private static let itemPrefix = "instant-page-item:"

    let context: any AccountContextProtocol
    private let anchor: String?
    var binding: ArticleBinding?
    weak var article: InstantPageArticle?
    weak var screen: LoomScreenController?

    private(set) var webPage: TelegramMediaWebpage {
        didSet {
            if case let .Loaded(content) = webPage.content {
                instantPage = content.instantPage?._parse()
            }
        }
    }
    private(set) var instantPage: InstantPage?
    private var appearance: InstantViewAppearance = .defaultSettings
    private var currentTheme: TelegramPresentationTheme = theme
    private var storedDetails: [Int: Bool] = [:]
    private var readPosition: Value = .null
    private var hasReceivedAppearance = false
    private var codeHighlightRefreshPending = false

    let coverImages: LoomMediaImages
    let images: InstantPageMediaImages
    let mediaWatcher: InstantPageMediaWatcher
    private var source: InstantPageSource?
    private var tables: (widths: Value, update: (Value) -> Void)?
    let audioPlayback: InstantPageAudioPlayback
    private var interactiveGallery: InstantPageGalleryInteractive?

    private var codeHighlights: [InstantPageCodeHighlight] = [] {
        didSet {
            let current = Set(codeHighlights.map(ObjectIdentifier.init))
            for highlight in oldValue where !current.contains(ObjectIdentifier(highlight)) {
                highlight.removeObserver(owner: self)
            }
        }
    }

    private let documentPromise = ValuePromise<Value>(ignoreRepeated: true)

    private let appearanceDisposable = MetaDisposable()
    private let themeDisposable = MetaDisposable()
    private let loadStoredStateDisposable = MetaDisposable()
    private let actualizeDisposable = MetaDisposable()
    private let loadWebpageDisposable = MetaDisposable()
    private var codeHighlightObserver: NSObjectProtocol?
    private var subscriptionsActive = false

    init(
        context: any AccountContextProtocol,
        webPage: TelegramMediaWebpage,
        anchor: String?
    ) {
        self.context = context
        self.anchor = anchor
        self.webPage = webPage
        let covers = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        let watcher = InstantPageMediaWatcher(context: context)
        self.coverImages = covers
        self.mediaWatcher = watcher
        self.images = InstantPageMediaImages(base: covers, hold: { [weak watcher] key in watcher?.hold(key) }, release: { [weak watcher] key in watcher?.release(key) })
        self.audioPlayback = InstantPageAudioPlayback(context: context)
        if case let .Loaded(content) = webPage.content {
            self.instantPage = content.instantPage?._parse()
        }
    }

    deinit {
        binding?.close()
        if let observer = codeHighlightObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        for highlight in codeHighlights {
            highlight.removeObserver(owner: self)
        }
        appearanceDisposable.dispose()
        themeDisposable.dispose()
        loadStoredStateDisposable.dispose()
        actualizeDisposable.dispose()
        loadWebpageDisposable.dispose()
    }

    static func itemKey(from imageName: String) -> String? {
        guard imageName.hasPrefix(itemPrefix) else { return nil }
        return String(imageName.dropFirst(itemPrefix.count))
    }

    var hostedLayers: LoomHostedLayerFactory {
        return { [weak self] element in
            guard let self, let file = self.source?.drawn.first(where: { $1.gifName(key: $0) == element.style.image })?.value.file else { return nil }
            return InstantPageGifLayer(engine: self.context.engine, file: file)
        }
    }

    var mediaFactory: LoomNativeControlFactory {
        return { [weak self] element, changed in
            guard let key = Self.itemKey(from: element.style.image), let embed = self?.source?.embeds[key] else { return nil }
            return InstantPageHostedControl(embed: embed, changed: changed)
        }
    }

    func currentPageTheme() -> InstantPageTheme {
        instantPageThemeForType(currentTheme.insantPageThemeType, settings: appearance)
    }

    func subscribeDocument(_ update: @escaping (Value) -> Void) -> () -> Void {
        startSubscriptionsIfNeeded()
        if source == nil {
            rebuildSource()
        }
        let disposable = documentPromise.get().start(next: update)
        return { [weak self] in
            disposable.dispose()
            self?.stopSubscriptions()
        }
    }

    private func startSubscriptionsIfNeeded() {
        guard let binding, !subscriptionsActive else { return }
        subscriptionsActive = true

        codeHighlightObserver = NotificationCenter.default.addObserver(
            forName: instantPageCodeHighlightDidUpdate,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let keys = notification.object as? Set<InstantPageCodeHighlightKey> else { return }
            self?.refreshCodeHighlights(keys: keys)
        }

        themeDisposable.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] app in
            guard let self else { return }
            if self.currentTheme !== app.presentation {
                self.currentTheme = app.presentation
                self.publishDocument()
            }
        }))

        appearanceDisposable.set((binding.appearance |> deliverOnMainQueue).start(next: { [weak self] appearance in
            guard let self else { return }
            if !self.hasReceivedAppearance, let id = self.webPage.id, let state = appearance.state[id] {
                self.readPosition = .record(["block": .int(Int(state.blockId)), "offset": .double(Double(state.blockOffset))])
            }
            self.hasReceivedAppearance = true
            self.appearance = appearance
            self.publishDocument()
        }))

        loadStoredStateDisposable.set((binding.stored(webPage) |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self else { return }
            self.restoreDetails(state)
            self.publishDocument()
        }))

        actualizeDisposable.set((binding.actualize(webPage) |> deliverOnMainQueue).start(next: { [weak self] webpage in
            self?.updateWebPage(webpage)
        }))
    }

    private func stopSubscriptions() {
        subscriptionsActive = false
        if let observer = codeHighlightObserver {
            NotificationCenter.default.removeObserver(observer)
            codeHighlightObserver = nil
        }
        appearanceDisposable.set(nil)
        themeDisposable.set(nil)
        loadStoredStateDisposable.set(nil)
        actualizeDisposable.set(nil)
        loadWebpageDisposable.set(nil)
    }

    func subscribeTables(_ widths: Value, _ update: @escaping (Value) -> Void) -> () -> Void {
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

    private func restoreDetails(_ state: InstantPageStoredState?) {
        guard let state else { return }
        for detail in state.details {
            storedDetails[Int(clamping: detail.index)] = detail.expanded
        }
    }

    private func updateWebPage(_ next: TelegramMediaWebpage) {
        guard webPage != next else { return }
        webPage = next
        codeHighlights = []
        screen?.titleText = article?.defaultBarTitle
        rebuildSource()
    }

    func openUrl(url: String, webpageId: MediaId?, progress: @escaping (CGFloat) -> Void) {
        loadWebpageDisposable.set(nil)
        AppActions.perform(.instantPageOpenUrl, context, (url, webpageId, { value in
            progress(value)
        }, { [weak self] peerId, openChat, messageId, initialAction in
            guard let self else { return }
            AppActions.perform(.instantPageOpenPeer, self.context, (peerId, openChat, messageId, initialAction))
        }, { [weak self] disposable in
            self?.loadWebpageDisposable.set(disposable)
        }))
    }

    func openMedia(_ index: Int) {
        guard let gallery = source?.gallery, gallery.indices.contains(index) else { return }
        let interactive = InstantPageGalleryInteractive { [weak self] stableId in
            (stableId.base as? Int).flatMap { self?.screen?.loomView?.interactionView(id: "media_\($0)") }
        }
        interactiveGallery = interactive
        AppActions.perform(.instantPageShowGallery, context, (gallery, index, interactive))
    }

    func toggleAudio(audioId: String) {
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
            screen?.loomView?.invalidateMedia { $0.hasPrefix(Self.itemPrefix) }
        }
    }

    private func publishDocument() {
        guard let source else { return }
        documentPromise.set(.record(LoomRecord(source.document(theme: currentPageTheme(), ring: currentTheme.colors.blackTransparent).merging([
            "ready": true,
            "storedDetails": .record(LoomRecord(Dictionary(uniqueKeysWithValues: storedDetails.map { ("\($0)", .bool($1)) }))),
            "anchor": .string(anchor ?? ""),
            "read": readPosition,
        ]) { $1 })))
        publishTables()
    }
}
