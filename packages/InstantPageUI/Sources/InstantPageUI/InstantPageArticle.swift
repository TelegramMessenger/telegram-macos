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
import LoomAppKit; import Colors; import FoundationUtils
import InstantPageRendering

public typealias ArticleBinding = (key: String, close: () -> Void, appearance: Signal<InstantViewAppearance, NoError>,
    stored: (TelegramMediaWebpage) -> Signal<InstantPageStoredState?, NoError>, actualize: (TelegramMediaWebpage) -> Signal<TelegramMediaWebpage, NoError>)

public extension AppAction where Input == InstantPageArticle, Output == ArticleBinding? {
    static var articleData: Self { .init("articles.session") }
}

public final class InstantPageArticle {
    public func subscribe(_ source: String, width: Double, update: @escaping (Value) -> Void) -> () -> Void {
        if let view = session.screen?.loomView { session.attachView(view) }
        switch source {
        case "articles.document": return session.subscribeDocument(update)
        case "articles.syncViewport":
            session.updateViewport(width: CGFloat(width))
            update(.int(Int(width)))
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
        case "openPeer":
            if args.count == 3 { session.openPeer(peerIdValue: args[0].text, openChat: args[1].isTruthy, messageIdValue: args[2].text) }
        case "openMedia":
            if args.count == 2, let index = args[0].asInt { session.openMedia(mediaIndex: index, slideIndex: args[1].asInt ?? 0) }
        case "toggleAudio":
            if let id = args.first?.asString { session.toggleAudio(audioId: id) }
        case "seekAudio":
            if args.count == 2, let progress = args[1].asDouble { session.audioPlayback.seek(id: args[0].text, progress: progress) }
        case "toggleMediaFetch":
            if let key = args.first?.asString { session.mediaWatcher.toggle(key) }
        case "setDetailsExpanded":
            if args.count == 2, let index = args.first?.asInt { session.setDetailsExpanded(index: index, expanded: args[1].isTruthy) }
        case "expandDetails":
            for index in (args.first?.asList ?? []).compactMap(\.asInt) { session.setDetailsExpanded(index: index, expanded: true) }
        case "reportProgress":
            if let progress = args.first?.asDouble { session.reportProgress(CGFloat(progress)) }
        case "syncChrome":
            if let view = session.screen?.loomView { session.attachView(view) }
            session.syncChrome(active: args.first?.isTruthy ?? false)
        default: break
        }
    }

    public enum Direction {
        case up
        case down
    }

    public let context: any AccountContextProtocol
    public let url: String
    public let initialAnchor: String?
    public var pageDidScrolled: (((documentSize: NSSize, position: ScrollPosition)) -> Void)?

    public var webPage: TelegramMediaWebpage {
        session.webPage
    }

    public var instantPage: InstantPage? {
        session.instantPage
    }

    public var progressSignal: Signal<CGFloat, NoError> {
        session.progressSignal
    }

    public var windowTitle: String {
        if case let .Loaded(content) = webPage.content, let title = content.title, !title.isEmpty {
            return title
        }
        return defaultBarTitle
    }

    public var defaultBarTitle: String {
        websiteName ?? ""
    }

    var websiteName: String? {
        guard case let .Loaded(content) = webPage.content else { return nil }
        return content.websiteName
    }

    public var isScrolled: Bool {
        session.isScrolled
    }

    let session: InstantPageSession

    public init(
        context: any AccountContextProtocol,
        url: String,
        webPage: TelegramMediaWebpage,
        message: String?,
        anchor: String? = nil
    ) {
        self.context = context
        self.url = url
        self.initialAnchor = anchor
        self.session = InstantPageSession(context: context, webPage: webPage, message: message, anchor: anchor)
        self.session.article = self
    }

    func attach(_ screen: LoomScreenController?) {
        session.screen = screen
    }

    public func scrollPage(direction: Direction) {
        let name = direction == .up ? "up" : "down"
        _ = session.screen?.handle("scrollPage", [.string(name)])
    }

    public func scrollToAnchor(_ anchor: String, animated: Bool = true) {
        _ = session.screen?.handle("scrollToAnchor", [.string(anchor), .bool(animated)])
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

    static func decodeMessageId(_ raw: String) -> MessageId? {
        guard !raw.isEmpty else { return nil }
        let parts = raw.split(separator: ":", maxSplits: 2)
        guard parts.count == 3,
              let peerRaw = Int64(parts[0]),
              let ns = Int32(parts[1]),
              let id = Int32(parts[2]) else { return nil }
        return MessageId(peerId: PeerId(peerRaw), namespace: ns, id: id)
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
    let message: String?
    var binding: ArticleBinding?
    weak var article: InstantPageArticle?
    weak var screen: LoomScreenController?
    private(set) weak var loomView: LoomView?
    private var scrollObserverId: Int?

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
    private var viewportWidth: CGFloat = 720
    private var expandedDetails: [Int: Bool] = [:]
    private var storedDetails: [Int: Bool] = [:]
    private var initialAnchorFromMessage: String = ""
    private var savedScrollBlockId: String = ""
    private var savedScrollOffset: CGFloat = 0
    private var hasReceivedAppearance = false
    private var highlightVersion = 0
    private var codeHighlightRefreshPending = false
    private var lastScrollY: CGFloat = 0
    private var lastScrollDirection: ScrollDirection = .none
    var pendingPeerAction: ChatInitialAction?
    private(set) var linkUrls: [String: String] = [:]

    let coverImages: LoomMediaImages
    let images: InstantPageMediaImages
    let mediaWatcher: InstantPageMediaWatcher
    private var coverKeys: Set<String> = []
    private var hostedEmbeds: [String: InstantPageHostedEmbed] = [:]
    private var gifFiles: [String: TelegramMediaFile] = [:]
    private var allInteractiveMedias: [InstantPageMedia] = []
    private var audioMedias: [String: InstantPageMedia] = [:]
    private var drawnMediaIds: [Int: String] = [:]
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
    private let loadProgress = ValuePromise<CGFloat>(0.0, ignoreRepeated: true)
    private var documentReady = false

    private let appearanceDisposable = MetaDisposable()
    private let themeDisposable = MetaDisposable()
    private let loadStoredStateDisposable = MetaDisposable()
    private let actualizeDisposable = MetaDisposable()
    private let loadWebpageDisposable = MetaDisposable()
    private var codeHighlightObserver: NSObjectProtocol?
    private var subscriptionsActive = false

    var progressSignal: Signal<CGFloat, NoError> {
        loadProgress.get()
    }

    var isScrolled: Bool {
        if let scroll = loomView?.firstScroll() {
            return scroll.scrollOffset.y > 0
        }
        return lastScrollY > 0
    }

    init(
        context: any AccountContextProtocol,
        webPage: TelegramMediaWebpage,
        message: String?,
        anchor: String?
    ) {
        self.context = context
        self.message = message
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
        if let anchor, !anchor.isEmpty {
            self.initialAnchorFromMessage = anchor.removingPercentEncoding ?? anchor
        }
    }

    deinit {
        binding?.close()
        if let id = scrollObserverId {
            loomView?.removeScrollObserver(id)
        }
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
            guard let self, let file = self.gifFiles[element.style.image] else { return nil }
            return InstantPageGifLayer(engine: self.context.engine, file: file)
        }
    }

    var mediaFactory: LoomNativeControlFactory {
        return { [weak self] element, changed in
            guard let key = Self.itemKey(from: element.style.image), let embed = self?.hostedEmbeds[key] else { return nil }
            return InstantPageHostedControl(embed: embed, changed: changed)
        }
    }

    func currentPageTheme() -> InstantPageTheme {
        instantPageThemeForType(currentTheme.insantPageThemeType, settings: appearance)
    }

    func attachView(_ view: LoomView) {
        guard loomView !== view else { return }
        if let id = scrollObserverId {
            loomView?.removeScrollObserver(id)
            scrollObserverId = nil
        }
        loomView = view
        scrollObserverId = view.addScrollObserver { [weak self] scroll in
            self?.handleScroll(scroll)
        }
    }

    func subscribeDocument(_ update: @escaping (Value) -> Void) -> () -> Void {
        startSubscriptionsIfNeeded()
        if !documentReady {
            rebuildDocument()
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
                self.rebuildDocument()
            }
        }))

        appearanceDisposable.set((binding.appearance |> deliverOnMainQueue).start(next: { [weak self] appearance in
            guard let self else { return }
            let isFirst = !self.hasReceivedAppearance
            self.hasReceivedAppearance = true
            self.appearance = appearance
            if isFirst {
                self.extractFirstLoadNavigationTargets(appearance: appearance)
            }
            self.rebuildDocument()
        }))

        loadStoredStateDisposable.set((binding.stored(webPage) |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self else { return }
            self.restoreDetails(state)
            self.rebuildDocument()
        }))

        actualizeDisposable.set((binding.actualize(webPage) |> deliverOnMainQueue).start(next: { [weak self] webpage in
            self?.updateWebPage(webpage, anchor: nil)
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

    private func extractFirstLoadNavigationTargets(appearance: InstantViewAppearance) {
        if initialAnchorFromMessage.isEmpty, let message, case let .Loaded(content) = webPage.content {
            let range = message.nsstring.range(of: content.url)
            if range.location != NSNotFound,
               let link = detectedTextLinks(in: message).first(where: { NSLocationInRange(range.location, $0.range) }),
               let separator = link.text.firstIndex(of: "#") {
                let anchor = String(link.text[link.text.index(after: separator)...])
                initialAnchorFromMessage = anchor.removingPercentEncoding ?? anchor
            }
        }
        if let mediaId = webPage.id, let readState = appearance.state[mediaId] {
            savedScrollBlockId = "block_\(readState.blockId)"
            savedScrollOffset = CGFloat(readState.blockOffset)
        }
    }

    func updateViewport(width: CGFloat) {
        let clampedWidth = width > 0 ? width : 720
        let widthChanged = abs(clampedWidth - viewportWidth) > 0.5
        viewportWidth = clampedWidth
        if widthChanged {
            rebuildDocument()
        }
    }

    private func restoreDetails(_ state: InstantPageStoredState?) {
        guard let state else { return }
        for detail in state.details {
            let index = Int(clamping: detail.index)
            storedDetails[index] = detail.expanded
            if expandedDetails[index] == nil {
                expandedDetails[index] = detail.expanded
            }
        }
    }

    func updateWebPage(_ nextWebPage: TelegramMediaWebpage, anchor: String?, state: InstantPageStoredState? = nil) {
        restoreDetails(state)
        if let anchor, !anchor.isEmpty {
            initialAnchorFromMessage = anchor.removingPercentEncoding ?? anchor
        }
        if webPage != nextWebPage {
            webPage = nextWebPage
            codeHighlights = []
            screen?.titleText = article?.defaultBarTitle
            rebuildDocument()
        } else if state != nil {
            rebuildDocument()
        }
    }

    func setDetailsExpanded(index: Int, expanded: Bool) {
        expandedDetails[index] = expanded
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

    func openPeer(peerIdValue: String, openChat: Bool, messageIdValue: String) {
        guard let rawId = Int64(peerIdValue) else { return }
        let peerId = PeerId(rawId)
        let messageId = ArticleIdentifiers.decodeMessageId(messageIdValue)
        let action = pendingPeerAction
        pendingPeerAction = nil
        AppActions.perform(.instantPageOpenPeer, context, (peerId, openChat, messageId, action))
        LoomModals.closeAll()
    }

    func openMedia(mediaIndex: Int, slideIndex: Int) {
        let targetIndex = mediaIndex + slideIndex
        guard targetIndex >= 0, targetIndex < allInteractiveMedias.count else { return }
        let interactive = InstantPageGalleryInteractive { [weak self] stableId in
            guard let self, let index = stableId.base as? Int else { return nil }
            return self.drawnMediaIds[index].flatMap { self.loomView?.interactionView(id: $0) }
        }
        interactiveGallery = interactive
        AppActions.perform(.instantPageShowGallery, context, (allInteractiveMedias, targetIndex, interactive))
    }

    func toggleAudio(audioId: String) {
        guard let media = audioMedias[audioId] else { return }
        audioPlayback.toggle(id: audioId, media: media)
    }

    func reportProgress(_ progress: CGFloat) {
        loadProgress.set(progress)
    }

    func syncChrome(active: Bool) {
        if active, let scroll = loomView?.firstScroll() {
            handleScroll(scroll)
        }
    }

    private func handleScroll(_ scroll: Element) {
        let offsetY = scroll.scrollOffset.y
        if offsetY < lastScrollY {
            lastScrollDirection = .top
        } else if offsetY > lastScrollY {
            lastScrollDirection = .bottom
        }
        lastScrollY = offsetY
        let viewport = scroll.frame.size
        let content = scroll.contentSize
        let positionRect = NSRect(x: 0, y: offsetY + viewport.height, width: content.width, height: content.height)
        let position = ScrollPosition(positionRect, lastScrollDirection)
        article?.pageDidScrolled?((documentSize: viewport, position: position))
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
                    self.highlightVersion += 1
                    self.rebuildDocument()
                }
            }
        }
    }

    private func coverItem(for image: TelegramMediaImage) -> LoomMediaImages.Item {
        let account = context.account
        let reference = ImageMediaReference.webPage(webPage: WebpageReference(webPage), media: image)
        return LoomMediaImages.Item(media: image, dimensions: largestImageRepresentation(image.representations)?.dimensions.size, signal: { scale in
            chatMessagePhoto(account: account, imageReference: reference, scale: scale, synchronousLoad: false, autoFetchFullSize: true)
        })
    }

    func rebuildDocument() {
        let pageTheme = currentPageTheme()
        let builder = InstantPageDocumentBuilder(
            webPage: webPage,
            pageTheme: pageTheme,
            appTheme: currentTheme,
            boundingWidth: viewportWidth,
            storedDetails: storedDetails,
            initialAnchor: initialAnchorFromMessage,
            savedScrollBlockId: savedScrollBlockId,
            savedScrollOffset: savedScrollOffset,
            highlightVersion: highlightVersion
        )
        let built = builder.build()
        hostedEmbeds = built.hostedEmbeds
        gifFiles = built.drawnMedia.reduce(into: [:]) { result, entry in
            if let name = entry.value.gifName(key: entry.key), let file = entry.value.file {
                result[name] = file
            }
        }
        var imageItems = built.coverMedia.mapValues { coverItem(for: $0) }
        for (key, drawn) in built.drawnMedia {
            imageItems[key] = drawn.item(account: context.account)
        }
        let builtCoverKeys = Set(imageItems.keys)
        coverImages.remove(Array(coverKeys.subtracting(builtCoverKeys)))
        coverImages.update(imageItems)
        coverKeys = builtCoverKeys
        mediaWatcher.update(built.drawnMedia)
        audioMedias = built.audioMedias
        drawnMediaIds = built.drawnMediaIds
        audioPlayback.sync(items: built.audioMedias)
        allInteractiveMedias = built.interactiveMedias
        codeHighlights = built.codeHighlights
        linkUrls = built.linkUrls
        refreshCodeHighlights()
        documentReady = true
        documentPromise.set(built.record)
        if !built.hostedEmbeds.isEmpty {
            loomView?.invalidateMedia { $0.hasPrefix(Self.itemPrefix) }
        }
    }
}

struct InstantPageBuiltDocument {
    let record: Value
    let hostedEmbeds: [String: InstantPageHostedEmbed]
    let coverMedia: [String: TelegramMediaImage]
    let drawnMedia: [String: InstantPageDrawnMedia]
    let interactiveMedias: [InstantPageMedia]
    let codeHighlights: [InstantPageCodeHighlight]
    let linkUrls: [String: String]
    let audioMedias: [String: InstantPageMedia]
    let drawnMediaIds: [Int: String]
}

final class InstantPageDocumentBuilder {
    private let webPage: TelegramMediaWebpage
    private let pageTheme: InstantPageTheme
    private let appTheme: TelegramPresentationTheme
    private let boundingWidth: CGFloat
    private let storedDetails: [Int: Bool]
    private let initialAnchor: String
    private let savedScrollBlockId: String
    private let savedScrollOffset: CGFloat
    private let highlightVersion: Int

    private var blocks: [Value] = []
    private var links: [String: Value] = [:]
    private var linkUrls: [String: String] = [:]
    private var anchors: [String: Value] = [:]
    private var hostedEmbeds: [String: InstantPageHostedEmbed] = [:]
    private var coverMedia: [String: TelegramMediaImage] = [:]
    private var drawnMedia: [String: InstantPageDrawnMedia] = [:]
    private var interactiveMedias: [InstantPageMedia] = []
    private var codeHighlights: [InstantPageCodeHighlight] = []
    private var audioMedias: [String: InstantPageMedia] = [:]
    private var drawnMediaIds: [Int: String] = [:]

    private var blockCounter = 0
    private var linkCounter = 0
    private var mediaIndexCounter = 0
    private var embedIndexCounter = 0
    private var detailsIndexCounter = 0
    private var articleCounter = 0
    private var itemCounter = 0
    private var pageRTL = false
    private var mediaMap: [MediaId: Media] = [:]
    private var lastTextWasRTL = false

    init(
        webPage: TelegramMediaWebpage,
        pageTheme: InstantPageTheme,
        appTheme: TelegramPresentationTheme,
        boundingWidth: CGFloat,
        storedDetails: [Int: Bool],
        initialAnchor: String,
        savedScrollBlockId: String,
        savedScrollOffset: CGFloat,
        highlightVersion: Int
    ) {
        self.webPage = webPage
        self.pageTheme = pageTheme
        self.appTheme = appTheme
        self.boundingWidth = max(200, boundingWidth)
        self.storedDetails = storedDetails
        self.initialAnchor = initialAnchor
        self.savedScrollBlockId = savedScrollBlockId
        self.savedScrollOffset = savedScrollOffset
        self.highlightVersion = highlightVersion
    }

    func build() -> InstantPageBuiltDocument {
        var pageUrl = ""
        var title = ""
        var websiteName = ""
        var isComplete = false

        if case let .Loaded(content) = webPage.content {
            title = content.title ?? ""
            websiteName = content.websiteName ?? ""
            if let instantPage = content.instantPage {
                isComplete = instantPage.isComplete
                pageRTL = instantPage.rtl
                let parsed = instantPage._parse()
                pageUrl = parsed.url
                mediaMap = parsed.media.mapValues { $0._asMedia() }
                if let image = content.image, let id = image.id {
                    mediaMap[id] = image
                }
                appendBlocks(
                    parsed.blocks,
                    leadingInset: 17,
                    trailingInset: 17,
                    isCover: false,
                    detailsPath: [],
                    embedDepth: 0,
                    embedBarX: 0
                )
            }
        }

        var storedRecord: [String: Value] = [:]
        for (index, expanded) in storedDetails {
            storedRecord["\(index)"] = .bool(expanded)
        }

        let record: Value = .record([
            "ready": .bool(true),
            "pageUrl": .string(pageUrl),
            "title": .string(title),
            "websiteName": .string(websiteName),
            "isComplete": .bool(isComplete),
            "rtl": .bool(pageRTL),
            "serif": .bool(pageTheme.serif),
            "backgroundColor": .string(Self.hexColor(pageTheme.pageBackgroundColor)),
            "textColor": .string(Self.hexColor(pageTheme.textCategories.paragraph.color)),
            "secondaryColor": .string(Self.hexColor(pageTheme.textCategories.caption.color)),
            "linkColor": .string(Self.hexColor(pageTheme.linkColor)),
            "markerColor": .string(Self.hexColor(pageTheme.markerColor)),
            "codeBg": .string(Self.hexColor(pageTheme.codeBlockBackgroundColor)),
            "codeHeaderBg": .string(Self.hexColor(pageTheme.linkColor.withAlphaComponent(0.2))),
            "separatorColor": .string(Self.hexColor(pageTheme.separatorColor)),
            "controlColor": .string(Self.hexColor(pageTheme.controlColor)),
            "ringBackground": .string(Self.hexColor(appTheme.colors.blackTransparent)),
            "scale": .double(Double(System.backingScale)),
            "blocks": .list(blocks),
            "links": .record(links),
            "anchors": .record(anchors),
            "storedDetails": .record(storedRecord),
            "initialAnchor": .string(initialAnchor),
            "savedScrollBlockId": .string(savedScrollBlockId),
            "savedScrollOffset": .double(Double(savedScrollOffset)),
            "highlightVersion": .int(highlightVersion)
        ])

        return InstantPageBuiltDocument(
            record: record,
            hostedEmbeds: hostedEmbeds,
            coverMedia: coverMedia,
            drawnMedia: drawnMedia,
            interactiveMedias: interactiveMedias,
            codeHighlights: codeHighlights,
            linkUrls: linkUrls,
            audioMedias: audioMedias,
            drawnMediaIds: drawnMediaIds
        )
    }

    private func nextBlockId() -> String {
        let id = "block_\(blockCounter)"
        blockCounter += 1
        return id
    }

    private func nextItemKey(_ prefix: String) -> String {
        let key = "\(prefix)_\(itemCounter)"
        itemCounter += 1
        return key
    }

    private func detailsPathValue(_ path: [(index: Int, initial: Bool)]) -> Value {
        .list(path.map { .record(["index": .int($0.index), "initial": .bool($0.initial)]) })
    }

    private func detailsIndicesValue(_ path: [(index: Int, initial: Bool)]) -> Value {
        .list(path.map { .int($0.index) })
    }

    private func registerAnchor(name: String, blockId: String, detailsPath: [(index: Int, initial: Bool)], offset: CGFloat, reference: Bool) {
        guard !name.isEmpty, anchors[name] == nil else { return }
        anchors[name] = .record([
            "blockId": .string(blockId),
            "details": detailsIndicesValue(detailsPath),
            "offset": .double(Double(offset)),
            "reference": .bool(reference)
        ])
    }

    private func recordBlock(
        id: String, kind: String,
        topSpacing: CGFloat, bottomSpacing: CGFloat,
        detailsPath: [(index: Int, initial: Bool)], embedDepth: Int, embedBarX: CGFloat,
        addFields: (inout [String: Value]) -> Void = { _ in }
    ) {
        var fields = [String: Value](minimumCapacity: 16)
        fields["id"] = .string(id)
        fields["kind"] = .string(kind)
        fields["topSpacing"] = .double(Double(topSpacing))
        fields["bottomSpacing"] = .double(Double(bottomSpacing))
        fields["detailsPath"] = detailsPathValue(detailsPath)
        fields["embedDepth"] = .int(embedDepth)
        fields["embedBarX"] = .double(Double(embedBarX))
        addFields(&fields)
        blocks.append(.record(fields))
    }

    private func appendBlocks(
        _ pageBlocks: [InstantPageBlock],
        leadingInset: CGFloat,
        trailingInset: CGFloat,
        isCover: Bool,
        detailsPath: [(index: Int, initial: Bool)],
        embedDepth: Int,
        embedBarX: CGFloat
    ) {
        var previousBlock: InstantPageBlock?
        for (idx, block) in pageBlocks.enumerated() {
            let spacing = spacingBetweenBlocks(upper: previousBlock, lower: block)
            let isLast = idx == pageBlocks.count - 1
            let closingSpacing = isLast ? spacingBetweenBlocks(upper: block, lower: nil) : 0
            let produced = appendBlock(
                block,
                topSpacing: spacing,
                bottomSpacing: closingSpacing,
                leadingInset: leadingInset,
                trailingInset: trailingInset,
                isCover: isCover,
                detailsPath: detailsPath,
                embedDepth: embedDepth,
                embedBarX: embedBarX
            )
            if produced {
                previousBlock = block
            }
        }
    }

    @discardableResult
    private func appendBlock(
        _ block: InstantPageBlock,
        topSpacing: CGFloat,
        bottomSpacing: CGFloat,
        leadingInset: CGFloat,
        trailingInset: CGFloat,
        isCover: Bool,
        detailsPath: [(index: Int, initial: Bool)],
        embedDepth: Int,
        embedBarX: CGFloat
    ) -> Bool {
        switch block {
        case let .cover(inner):
            return appendBlock(
                inner,
                topSpacing: topSpacing,
                bottomSpacing: bottomSpacing,
                leadingInset: leadingInset,
                trailingInset: trailingInset,
                isCover: true,
                detailsPath: detailsPath,
                embedDepth: embedDepth,
                embedBarX: embedBarX
            )

        case let .title(text):
            return appendTextBlock(text, category: .header, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)

        case let .subtitle(text):
            return appendTextBlock(text, category: .subheader, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)

        case let .kicker(text):
            return appendTextBlock(text, category: .kicker, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)

        case let .header(text):
            return appendTextBlock(text, category: .header, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)

        case let .subheader(text):
            return appendTextBlock(text, category: .subheader, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)

        case let .heading(text, level):
            let attrs = pageTheme.headingTextAttributes(level: level, link: false)
            return appendAttributedTextBlock(text, attributes: attrs, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)

        case let .paragraph(text):
            return appendTextBlock(text, category: .paragraph, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)

        case let .footer(text):
            return appendTextBlock(text, category: .caption, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)

        case let .authorDate(author, date):
            let isEmptyAuthor: Bool
            if case .empty = author { isEmptyAuthor = true } else { isEmptyAuthor = false }
            guard !isEmptyAuthor || date != 0 else { return false }
            let id = nextBlockId()
            let attrs = pageTheme.textCategories.attributes(type: .caption, link: false)
            let converted = isEmptyAuthor ? ConvertedText(spans: [], plainText: "", containsRTL: false) : convertRichText(author, baseAttributes: attrs, forceItalic: false, forceMono: false, blockId: id, detailsPath: detailsPath)
            guard !converted.spans.isEmpty || date != 0 else { return false }
            let afterRTL = lastTextWasRTL
            lastTextWasRTL = converted.containsRTL
            let lineHeight: Double = attrs.font.lineSpacingFactor < 0.9 ? 1.2 : 1.35
            recordBlock(id: id, kind: "authorDate", topSpacing: topSpacing, bottomSpacing: bottomSpacing,
                        detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX) { fields in
                fields["authorSpans"] = .list(converted.spans)
                fields["date"] = .int(Int(date))
                fields["fontSize"] = .double(Double(attrs.font.size))
                fields["lineHeight"] = .double(lineHeight)
                fields["color"] = .string(Self.hexColor(attrs.color))
                fields["rtl"] = .bool(converted.containsRTL)
                fields["afterRTL"] = .bool(afterRTL)
                fields["leadingInset"] = .double(Double(leadingInset))
                fields["trailingInset"] = .double(Double(trailingInset))
            }
            return true

        case let .preformatted(text, language):
            let id = nextBlockId()
            let rawLang = language ?? ""
            let attrs = pageTheme.textCategories.attributes(type: .paragraph, link: false)
            var codeSpans: [Value] = [.record(["text": .string("")])]
            var syntax: [Value]?
            if let language, !language.isEmpty {
                let (tokens, highlight) = highlightedCode(text: text, language: language)
                syntax = tokens
                if let highlight {
                    codeHighlights.append(highlight)
                }
            } else {
                let converted = convertRichText(text, baseAttributes: attrs, forceItalic: false, forceMono: true, blockId: id, detailsPath: detailsPath)
                codeSpans = converted.spans
            }
            recordBlock(id: id, kind: "preformatted", topSpacing: topSpacing, bottomSpacing: bottomSpacing,
                        detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX) { fields in
                fields["language"] = .string(rawLang)
                fields["spans"] = .list(codeSpans)
                fields["code"] = syntax == nil ? .null : .string(text.plainText)
                fields["syntax"] = syntax.map(Value.list) ?? .null
                fields["color"] = .string(Self.hexColor(attrs.color))
                fields["fontSize"] = .double(Double(attrs.font.size))
                fields["leadingInset"] = .double(Double(embedDepth > 0 ? leadingInset : 0))
                fields["trailingInset"] = .double(Double(embedDepth > 0 ? trailingInset : 0))
            }
            return true

        case .divider:
            let id = nextBlockId()
            recordBlock(id: id, kind: "divider", topSpacing: topSpacing, bottomSpacing: bottomSpacing,
                        detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX) { fields in
                fields["leadingInset"] = .double(Double(leadingInset))
                fields["trailingInset"] = .double(Double(trailingInset))
            }
            return true

        case let .list(contentItems, ordered):
            guard !contentItems.isEmpty else { return false }
            let attrs = pageTheme.textCategories.attributes(type: .paragraph, link: false)
            let hasNums = ordered && contentItems.contains { item in
                if let num = item.num, !num.isEmpty { return true }
                return false
            }
            var markers: [String] = []
            var maxMarkerWidth: CGFloat = 0
            for (i, item) in contentItems.enumerated() {
                if ordered {
                    let marker = hasNums ? (item.num.map { "\($0)." } ?? " ") : "\(i + 1)."
                    markers.append(marker)
                    let width = ceil(LoomTextMetrics.drawingSize(marker, font: FontSpec(size: attrs.font.size, weight: "regular")).width)
                    maxMarkerWidth = max(maxMarkerWidth, width)
                } else {
                    markers.append("")
                }
            }
            let markerSpacing: CGFloat = ordered ? 12 : 20
            for (i, rawItem) in contentItems.enumerated() {
                let itemTop = i == 0 ? topSpacing : 18
                let itemBottom = i == contentItems.count - 1 ? bottomSpacing : 0
                var effectiveItem = rawItem
                if case let .blocks(subBlocks, num, checked) = effectiveItem, subBlocks.isEmpty {
                    effectiveItem = .text(.plain(" "), num, checked)
                }
                switch effectiveItem {
                case let .text(richText, _, _):
                    let id = nextBlockId()
                    let converted = convertRichText(richText, baseAttributes: attrs, forceItalic: false, forceMono: false, blockId: id, detailsPath: detailsPath)
                    recordBlock(id: id, kind: "listItem", topSpacing: itemTop, bottomSpacing: itemBottom,
                                detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX) { fields in
                        fields["ordered"] = .bool(ordered)
                        fields["marker"] = .string(markers[i])
                        fields["markerWidth"] = .double(Double(max(12, maxMarkerWidth)))
                        fields["spans"] = .list(converted.spans)
                        fields["fontSize"] = .double(Double(attrs.font.size))
                        fields["rtl"] = .bool(converted.containsRTL)
                        fields["leadingInset"] = .double(Double(leadingInset))
                        fields["trailingInset"] = .double(Double(trailingInset))
                    }
                case let .blocks(subBlocks, _, _):
                    let nestedLeading = leadingInset + markerSpacing + maxMarkerWidth
                    var subPrevious: InstantPageBlock?
                    for (subIdx, subBlock) in subBlocks.enumerated() {
                        let subTop = subIdx == 0 ? itemTop : spacingBetweenBlocks(upper: subPrevious, lower: subBlock)
                        let subBottom = subIdx == subBlocks.count - 1 ? itemBottom : 0
                        let produced = appendBlock(
                            subBlock,
                            topSpacing: subTop,
                            bottomSpacing: subBottom,
                            leadingInset: nestedLeading,
                            trailingInset: trailingInset,
                            isCover: false,
                            detailsPath: detailsPath,
                            embedDepth: embedDepth,
                            embedBarX: embedBarX
                        )
                        if produced { subPrevious = subBlock }
                    }
                default:
                    break
                }
            }
            return true

        case let .blockQuote(quoteBlocks, caption, _):
            if quoteBlocks.contains(where: { InstantPageRendering.instantPageRichTextFromBlocks([$0]) == .empty }) {
                var previous: InstantPageBlock?
                for (index, subBlock) in quoteBlocks.enumerated() {
                    let produced = appendBlock(
                        subBlock,
                        topSpacing: previous.map { spacingBetweenBlocks(upper: $0, lower: subBlock) } ?? topSpacing,
                        bottomSpacing: index == quoteBlocks.count - 1 && caption == .empty ? bottomSpacing : 0,
                        leadingInset: leadingInset + 20,
                        trailingInset: trailingInset,
                        isCover: false,
                        detailsPath: detailsPath,
                        embedDepth: embedDepth + 1,
                        embedBarX: leadingInset
                    )
                    if produced { previous = subBlock }
                }
                let producedCaption = appendTextBlock(caption, category: .caption, topSpacing: 14, bottomSpacing: bottomSpacing, leadingInset: leadingInset + 20, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth + 1, embedBarX: leadingInset)
                return previous != nil || producedCaption
            }
            return appendQuote(InstantPageRendering.instantPageRichTextFromBlocks(quoteBlocks), caption: caption, kind: .blockQuote,
                               topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset,
                               detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)

        case let .pullQuote(text, caption):
            return appendQuote(text, caption: caption, kind: .pullQuote,
                               topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset,
                               detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)

        case let .details(title, subBlocks, initiallyExpanded):
            let detailsIndex = detailsIndexCounter
            detailsIndexCounter += 1
            let id = nextBlockId()
            let attrs = pageTheme.textCategories.attributes(type: .paragraph, link: false)
            let converted = convertRichText(title, baseAttributes: attrs, forceItalic: false, forceMono: false, blockId: id, detailsPath: detailsPath)
            recordBlock(id: id, kind: "detailsHeader", topSpacing: topSpacing, bottomSpacing: 0,
                        detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX) { fields in
                fields["detailsIndex"] = .int(detailsIndex)
                fields["initialExpanded"] = .bool(initiallyExpanded)
                fields["spans"] = .list(converted.spans)
                fields["plainText"] = .string(title.plainText)
                fields["fontSize"] = .double(Double(attrs.font.size))
                fields["rtl"] = .bool(converted.containsRTL)
                fields["leadingInset"] = .double(Double(leadingInset))
                fields["trailingInset"] = .double(Double(trailingInset))
            }
            let childPath = detailsPath + [(index: detailsIndex, initial: initiallyExpanded)]
            appendBlocks(
                subBlocks,
                leadingInset: leadingInset,
                trailingInset: trailingInset,
                isCover: false,
                detailsPath: childPath,
                embedDepth: embedDepth,
                embedBarX: embedBarX
            )
            return true

        case let .relatedArticles(title, articles):
            let headerId = nextBlockId()
            let headerAttrs = pageTheme.textCategories.attributes(type: .paragraph, link: false)
            let headerConverted = convertRichText(.bold(title), baseAttributes: headerAttrs, forceItalic: false, forceMono: false, blockId: headerId, detailsPath: detailsPath)
            recordBlock(id: headerId, kind: "relatedHeader", topSpacing: topSpacing, bottomSpacing: 0,
                        detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX) { fields in
                fields["spans"] = .list(headerConverted.spans)
                fields["fontSize"] = .double(Double(headerAttrs.font.size))
            }

            let titleAttrs = pageTheme.textCategories.attributes(type: .article, link: false)
            let descAttrs = pageTheme.textCategories.attributes(type: .caption, link: false)
            for (idx, article) in articles.enumerated() {
                let rowId = nextBlockId()
                let articleIdx = articleCounter
                articleCounter += 1
                var coverImage = ""
                if let coverId = article.photoId, let cover = mediaMap[coverId] as? TelegramMediaImage {
                    let coverKey = nextItemKey("cover")
                    coverMedia[coverKey] = cover
                    coverImage = LoomMediaImages.name(coverKey)
                }
                recordBlock(id: rowId, kind: "relatedArticle", topSpacing: 0, bottomSpacing: idx == articles.count - 1 ? bottomSpacing : 0,
                            detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX) { fields in
                    fields["articleIndex"] = .int(articleIdx)
                    fields["title"] = .string(article.title ?? "")
                    fields["titleFontSize"] = .double(Double(titleAttrs.font.size))
                    fields["author"] = article.author.map(Value.string) ?? .null
                    fields["date"] = article.date.map { .int(Int($0)) } ?? .null
                    fields["description"] = .string(article.description ?? "")
                    fields["descFontSize"] = .double(Double(descAttrs.font.size))
                    fields["coverImage"] = .string(coverImage)
                    fields["url"] = .string(article.url)
                    fields["webpageId"] = .string(ArticleIdentifiers.encodeMediaId(article.webpageId))
                    fields["isLast"] = .bool(idx == articles.count - 1)
                }
            }
            return true

        case let .postEmbed(_, _, avatarId, author, date, subBlocks, caption):
            let headerId = nextBlockId()
            let paraAttrs = pageTheme.textCategories.attributes(type: .paragraph, link: false)
            let captionAttrs = pageTheme.textCategories.attributes(type: .caption, link: false)
            var avatarTile: Value = .record([:])
            if !author.isEmpty, let avatarId, let avatar = mediaMap[avatarId] as? TelegramMediaImage {
                let avatarKey = nextItemKey("avatar")
                avatarTile = drawnTile(key: avatarKey, media: InstantPageDrawnMedia(role: .avatar, image: avatar, webpage: webPage), kind: "avatar", mediaIndex: -1, event: nil)
            }
            if !author.isEmpty || date != 0 {
                recordBlock(id: headerId, kind: "postEmbedHeader", topSpacing: topSpacing, bottomSpacing: 10,
                            detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX) { fields in
                    fields["avatar"] = avatarTile
                    fields["author"] = .string(author)
                    fields["date"] = .int(Int(date))
                    fields["fontSize"] = .double(Double(paraAttrs.font.size))
                    fields["captionFontSize"] = .double(Double(captionAttrs.font.size))
                    fields["leadingInset"] = .double(Double(leadingInset))
                    fields["trailingInset"] = .double(Double(trailingInset))
                }
            }
            let nextBarX = leadingInset
            var subPrev: InstantPageBlock?
            for (idx, subBlock) in subBlocks.enumerated() {
                let subTop: CGFloat = idx == 0 ? 0 : spacingBetweenBlocks(upper: subPrev, lower: subBlock)
                let subBottom: CGFloat = idx == subBlocks.count - 1 ? 4 : 0
                let produced = appendBlock(
                    subBlock,
                    topSpacing: subTop,
                    bottomSpacing: subBottom,
                    leadingInset: leadingInset + 20,
                    trailingInset: trailingInset,
                    isCover: false,
                    detailsPath: detailsPath,
                    embedDepth: embedDepth + 1,
                    embedBarX: nextBarX
                )
                if produced { subPrev = subBlock }
            }
            appendStandaloneCaption(caption, leadingInset: leadingInset, trailingInset: trailingInset, bottomSpacing: bottomSpacing, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)
            return true

        case let .image(imageId, caption, url, webpageId, _):
            guard let image = mediaMap[imageId] as? TelegramMediaImage,
                  let largest = largestImageRepresentation(image.representations) else { return false }
            let mediaIndex = mediaIndexCounter
            mediaIndexCounter += 1
            let mediaUrl = url.map { InstantPageUrlItem(url: $0, webpageId: webpageId) }
            let media = InstantPageMedia(index: mediaIndex, media: image, webpage: webPage, url: mediaUrl, caption: caption.text, credit: caption.credit)
            interactiveMedias.append(media)
            let itemKey = nextItemKey("image")
            let tile = drawnTile(key: itemKey, media: InstantPageDrawnMedia(role: .photo, image: image, webpage: webPage), kind: "photo", mediaIndex: mediaIndex, event: galleryEvent(mediaIndex))
            appendMediaBlock(itemKey: itemKey, dimensions: largest.dimensions.size, caption: caption, isCover: isCover, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX, extra: ["tile": tile])
            return true

        case let .video(videoId, caption, autoplay, _, _):
            guard let file = mediaMap[videoId] as? TelegramMediaFile,
                  let dimensions = file.dimensions?.size else { return false }
            let mediaIndex = mediaIndexCounter
            mediaIndexCounter += 1
            let media = InstantPageMedia(index: mediaIndex, media: file, webpage: webPage, url: nil, caption: caption.text, credit: caption.credit)
            interactiveMedias.append(media)
            let itemKey = nextItemKey("video")
            let tile = drawnTile(key: itemKey, media: InstantPageDrawnMedia(file: file, autoplay: autoplay, webpage: webPage), kind: "video", mediaIndex: mediaIndex, event: galleryEvent(mediaIndex))
            appendMediaBlock(itemKey: itemKey, dimensions: dimensions, caption: caption, isCover: isCover, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX, extra: ["tile": tile])
            return true

        case let .collage(subBlocks, caption):
            guard !subBlocks.isEmpty else { return false }
            var tileValues: [Value] = []
            for sub in subBlocks {
                switch sub {
                case let .image(imageId, subCaption, url, webpageId, _):
                    if let image = mediaMap[imageId] as? TelegramMediaImage {
                        let mediaIndex = mediaIndexCounter
                        mediaIndexCounter += 1
                        let mediaUrl = url.map { InstantPageUrlItem(url: $0, webpageId: webpageId) }
                        let media = InstantPageMedia(index: mediaIndex, media: image, webpage: webPage, url: mediaUrl, caption: subCaption.text, credit: subCaption.credit)
                        interactiveMedias.append(media)
                        let key = nextItemKey("collage")
                        tileValues.append(drawnTile(key: key, media: InstantPageDrawnMedia(role: .photo, image: image, webpage: webPage), kind: "photo", mediaIndex: mediaIndex, event: galleryEvent(mediaIndex)))
                    }
                case let .video(videoId, subCaption, autoplay, _, _):
                    if let file = mediaMap[videoId] as? TelegramMediaFile {
                        let mediaIndex = mediaIndexCounter
                        mediaIndexCounter += 1
                        let media = InstantPageMedia(index: mediaIndex, media: file, webpage: webPage, url: nil, caption: subCaption.text, credit: subCaption.credit)
                        interactiveMedias.append(media)
                        let key = nextItemKey("collage")
                        tileValues.append(drawnTile(key: key, media: InstantPageDrawnMedia(file: file, autoplay: autoplay, webpage: webPage), kind: "video", mediaIndex: mediaIndex, event: galleryEvent(mediaIndex)))
                    }
                default:
                    break
                }
            }
            guard !tileValues.isEmpty else { return false }
            let id = nextBlockId()
            var fields: [String: Value] = [
                "id": .string(id),
                "kind": .string("collage"),
                "tiles": .list(tileValues),
                "collageCount": .int(subBlocks.count),
                "topSpacing": .double(Double(topSpacing)),
                "bottomSpacing": .double(Double(bottomSpacing)),
                "captionInset": .double(Double(leadingInset)),
                "leadingInset": .double(Double(leadingInset)),
                "trailingInset": .double(Double(trailingInset)),
                "detailsPath": detailsPathValue(detailsPath),
                "embedDepth": .int(embedDepth),
                "embedBarX": .double(Double(embedBarX))
            ]
            populateCaptionFields(into: &fields, caption: caption, blockId: id, detailsPath: detailsPath)
            blocks.append(.record(fields))
            return true

        case let .slideshow(subItems, caption):
            var slides: [Value] = []
            let firstIndex = mediaIndexCounter
            for subBlock in subItems {
                if case let .image(imageId, subCaption, url, webpageId, _) = subBlock,
                   let image = mediaMap[imageId] as? TelegramMediaImage,
                   let imageSize = largestImageRepresentation(image.representations)?.dimensions.size {
                    let mediaIndex = mediaIndexCounter
                    mediaIndexCounter += 1
                    let mediaUrl = url.map { InstantPageUrlItem(url: $0, webpageId: webpageId) }
                    let media = InstantPageMedia(index: mediaIndex, media: image, webpage: webPage, url: mediaUrl, caption: subCaption.text, credit: subCaption.credit)
                    interactiveMedias.append(media)
                    let slideKey = nextItemKey("slide")
                    coverMedia[slideKey] = image
                    slides.append(.record(["id": .string(slideKey), "image": .string(LoomMediaImages.name(slideKey)), "dims": .list([.double(Double(imageSize.width)), .double(Double(imageSize.height))])]))
                }
            }
            guard !slides.isEmpty else { return false }
            let key = nextItemKey("slideshow")
            appendMediaBlock(itemKey: key, caption: caption, isCover: isCover, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX, kind: "slideshow", extra: [
                "slides": .list(slides),
                "firstMediaIndex": .int(firstIndex)
            ])
            return true

        case let .map(latitude, longitude, zoom, dimensions, caption):
            let key = nextItemKey("map")
            let mapEvent: Value = .record(["kind": .string("map"), "lat": .double(latitude), "lon": .double(longitude)])
            let tile = drawnTile(key: key, media: .map(latitude: latitude, longitude: longitude, zoom: zoom, dimensions: dimensions.size, webpage: webPage), kind: "map", mediaIndex: -1, event: mapEvent)
            appendMediaBlock(itemKey: key, dimensions: dimensions.size, caption: caption, isCover: isCover, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX, extra: ["tile": tile])
            return true

        case let .webEmbed(url, html, dimensions, caption, stretchToWidth, allowScrolling, coverId):
            let embedIndex = embedIndexCounter
            embedIndexCounter += 1
            let key = nextItemKey("embed_\(embedIndex)")
            var blocked = false
            var tile: Value = .record([:])
            if let rawUrl = url, let coverId, let image = mediaMap[coverId] as? TelegramMediaImage {
                var effectiveUrl = rawUrl
                if effectiveUrl.lowercased().contains("youtube"), effectiveUrl.lowercased().contains("embed/") {
                    effectiveUrl = effectiveUrl.replacingOccurrences(of: "embed/", with: "watch?v=")
                }
                let loadedContent = TelegramMediaWebpageLoadedContent(url: effectiveUrl, displayUrl: effectiveUrl, hash: 0, type: "video", websiteName: nil, title: nil, text: nil, embedUrl: effectiveUrl, embedType: "video", embedSize: dimensions, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: image, file: nil, story: nil, attributes: [], instantPage: nil)
                let coverPage = TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.LocalWebpage, id: -1), content: .Loaded(loadedContent))
                tile = drawnTile(key: key, media: InstantPageDrawnMedia(role: .cover, image: image, webpage: coverPage), kind: "video", mediaIndex: -1, event: .record(["kind": .string("externalUrl"), "url": .string(effectiveUrl)]))
            } else if LockdownMode.effectiveRule(for: .webEmbeds, scope: .extended) == .never {
                blocked = true
            } else {
                hostedEmbeds[key] = InstantPageHostedEmbed(embedIndex: embedIndex, url: url, html: html, enableScrolling: allowScrolling)
                tile = nativeTile(key: key)
            }
            appendMediaBlock(itemKey: key, caption: caption, isCover: isCover, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX, blocked: blocked, extra: ["tile": tile, "embed": .record([
                "index": .int(embedIndex),
                "stretch": .bool(stretchToWidth),
                "dims": dimensions.map { .list([.double(Double($0.width)), .double(Double($0.height))]) } ?? .null
            ])])
            return true

        case let .audio(audioId, caption):
            guard let file = mediaMap[audioId] as? TelegramMediaFile else { return false }
            let mediaIndex = mediaIndexCounter
            mediaIndexCounter += 1
            let media = InstantPageMedia(index: mediaIndex, media: file, webpage: webPage, url: nil, caption: nil, credit: nil)
            interactiveMedias.append(media)
            let key = nextItemKey("audio")
            let audioKey = ArticleIdentifiers.encodeMediaId(file.fileId)
            audioMedias[audioKey] = media
            let music = file.isMusic ? file.musicText : ("", "")
            let extra: [String: Value] = [
                "audioId": .string(audioKey),
                "hasTitle": .bool(file.isMusic),
                "musicPerformer": .string(music.1),
                "musicTitle": .string(music.0)
            ]
            appendMediaBlock(itemKey: key, caption: caption, isCover: false, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX, kind: "audio", extra: extra)
            return true

        case let .table(title, rows, bordered, striped, _):
            let id = nextBlockId()
            let captionAttrs = pageTheme.textCategories.attributes(type: .caption, link: false)
            let titleConverted = convertRichText(title, baseAttributes: captionAttrs, forceItalic: false, forceMono: false, blockId: id, detailsPath: detailsPath)
            let tableStyleStack = InstantPageTextStyleStack()
            let tableAttrs = pageTheme.textCategories.attributes(type: .table, link: false)
            tableStyleStack.push(.textColor(tableAttrs.color))
            tableStyleStack.push(.markerColor(pageTheme.markerColor))
            tableStyleStack.push(.linkColor(pageTheme.linkColor))
            tableStyleStack.push(.linkMarkerColor(pageTheme.linkHighlightColor))
            tableStyleStack.push(.fontSerif(tableAttrs.font.style == .serif))
            tableStyleStack.push(.fontSize(tableAttrs.font.size))
            tableStyleStack.push(.lineSpacingFactor(tableAttrs.font.lineSpacingFactor))
            let tableBoundingWidth = max(120, boundingWidth - leadingInset - trailingInset)
            let layout = layoutInstantPageTable(
                rtl: pageRTL,
                rows: rows,
                styleStack: tableStyleStack,
                bordered: bordered,
                striped: striped,
                boundingWidth: tableBoundingWidth,
                media: mediaMap,
                webpage: webPage
            )
            for (anchorName, (offset, empty)) in layout.anchors {
                registerAnchor(name: anchorName, blockId: id, detailsPath: detailsPath, offset: offset - 10, reference: !empty)
            }
            let halfBorder = layout.borderWidth / 2
            var cellValues: [Value] = []
            for (index, cell) in layout.cells.enumerated() {
                let cellSpans: [Value]
                if let cellText = cell.text {
                    cellSpans = convertRichText(cellText, baseAttributes: tableAttrs, forceItalic: false, forceMono: false, blockId: id, detailsPath: detailsPath).spans
                } else {
                    cellSpans = []
                }
                let align: String
                switch cell.alignment {
                case .left: align = "leading"
                case .center: align = "center"
                case .right: align = "trailing"
                }
                cellValues.append(.record([
                    "i": .string("\(id)_cell_\(index)"),
                    "x": .double(Double(leadingInset + cell.frame.minX - halfBorder)),
                    "y": .double(Double(cell.frame.minY - halfBorder)),
                    "w": .double(Double(cell.frame.width + layout.borderWidth)),
                    "h": .double(Double(cell.frame.height + layout.borderWidth)),
                    "tx": .double(Double(instantPageTableCellInsets.left + halfBorder)),
                    "ty": .double(Double(cell.textY + cell.baselineShift + halfBorder)),
                    "tw": .double(Double(cell.textWidth)),
                    "lh": .double(Double(cell.lineHeight > 0 ? cell.lineHeight : tableAttrs.font.size * 1.35)),
                    "spans": .list(cellSpans),
                    "align": .string(align),
                    "filled": .bool(cell.filled),
                    "sides": .int(Int(cell.sides.rawValue))
                ]))
            }
            let tableContentWidth = leadingInset + layout.totalWidth + trailingInset
            recordBlock(id: id, kind: "table", topSpacing: topSpacing, bottomSpacing: bottomSpacing,
                        detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX) { fields in
                fields["titleSpans"] = .list(titleConverted.spans)
                fields["captionFontSize"] = .double(Double(captionAttrs.font.size))
                fields["cells"] = .list(cellValues)
                fields["contentWidth"] = .double(Double(tableContentWidth))
                fields["tableHeight"] = .double(Double(layout.height))
                fields["rtl"] = .bool(pageRTL)
                fields["fontSize"] = .double(Double(tableAttrs.font.size))
                fields["textColor"] = .string(Self.hexColor(tableAttrs.color))
                fields["fillColor"] = .string(Self.hexColor(pageTheme.tableHeaderColor))
                fields["borderColor"] = .string(Self.hexColor(pageTheme.tableBorderColor))
                fields["borderWidth"] = .double(Double(layout.borderWidth))
            }
            return true

        case let .anchor(name):
            let id = nextBlockId()
            registerAnchor(name: name, blockId: id, detailsPath: detailsPath, offset: -10, reference: false)
            recordBlock(id: id, kind: "anchor", topSpacing: 0, bottomSpacing: 0,
                        detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)
            return false

        default:
            return false
        }
    }

    private func appendTextBlock(
        _ text: RichText,
        category: InstantPageTextCategoryType,
        topSpacing: CGFloat,
        bottomSpacing: CGFloat,
        leadingInset: CGFloat,
        trailingInset: CGFloat,
        detailsPath: [(index: Int, initial: Bool)],
        embedDepth: Int,
        embedBarX: CGFloat
    ) -> Bool {
        let attrs = pageTheme.textCategories.attributes(type: category, link: false)
        return appendAttributedTextBlock(
            text,
            attributes: attrs,
            topSpacing: topSpacing,
            bottomSpacing: bottomSpacing,
            leadingInset: leadingInset,
            trailingInset: trailingInset,
            detailsPath: detailsPath,
            embedDepth: embedDepth,
            embedBarX: embedBarX
        )
    }

    private enum QuoteKind: String {
        case blockQuote
        case pullQuote
    }

    private func appendQuote(
        _ text: RichText, caption: RichText, kind: QuoteKind,
        topSpacing: CGFloat, bottomSpacing: CGFloat, leadingInset: CGFloat, trailingInset: CGFloat,
        detailsPath: [(index: Int, initial: Bool)], embedDepth: Int, embedBarX: CGFloat
    ) -> Bool {
        let id = nextBlockId()
        let attributes = pageTheme.textCategories.attributes(type: .paragraph, link: false)
        let captionAttributes = pageTheme.textCategories.attributes(type: .caption, link: false)
        let converted = convertRichText(text, baseAttributes: attributes, forceItalic: true, forceMono: false, blockId: id, detailsPath: detailsPath)
        let captionSpans: [Value]
        if case .empty = caption {
            captionSpans = []
        } else {
            captionSpans = convertRichText(caption, baseAttributes: captionAttributes, forceItalic: false, forceMono: false, blockId: id, detailsPath: detailsPath).spans
        }
        recordBlock(id: id, kind: kind.rawValue, topSpacing: topSpacing, bottomSpacing: bottomSpacing,
                    detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX) { fields in
            fields["spans"] = .list(converted.spans)
            fields["fontSize"] = .double(Double(attributes.font.size))
            fields["captionSpans"] = .list(captionSpans)
            fields["captionFontSize"] = .double(Double(captionAttributes.font.size))
            fields["rtl"] = .bool(converted.containsRTL)
            fields["leadingInset"] = .double(Double(leadingInset))
            fields["trailingInset"] = .double(Double(trailingInset))
        }
        return true
    }

    private func appendAttributedTextBlock(
        _ text: RichText,
        attributes: InstantPageTextAttributes,
        topSpacing: CGFloat,
        bottomSpacing: CGFloat,
        leadingInset: CGFloat,
        trailingInset: CGFloat,
        detailsPath: [(index: Int, initial: Bool)],
        embedDepth: Int,
        embedBarX: CGFloat
    ) -> Bool {
        let id = nextBlockId()
        let converted = convertRichText(text, baseAttributes: attributes, forceItalic: false, forceMono: false, blockId: id, detailsPath: detailsPath)
        guard !converted.spans.isEmpty else { return false }
        lastTextWasRTL = converted.containsRTL
        let lineHeight: Double = attributes.font.lineSpacingFactor < 0.9 ? 1.2 : 1.35
        recordBlock(id: id, kind: "text", topSpacing: topSpacing, bottomSpacing: bottomSpacing,
                    detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX) { fields in
            fields["spans"] = .list(converted.spans)
            fields["plainText"] = .string(converted.plainText)
            fields["fontSize"] = .double(Double(attributes.font.size))
            fields["lineHeight"] = .double(lineHeight)
            fields["color"] = .string(Self.hexColor(attributes.color))
            fields["rtl"] = .bool(converted.containsRTL)
            fields["leadingInset"] = .double(Double(leadingInset))
            fields["trailingInset"] = .double(Double(trailingInset))
        }
        return true
    }

    private func galleryEvent(_ mediaIndex: Int) -> Value {
        .record(["kind": .string("gallery"), "mediaIndex": .int(mediaIndex), "slideIndex": .int(0)])
    }

    private func nativeTile(key: String) -> Value {
        .record(["key": .string(key), "native": .bool(true)])
    }

    private func drawnTile(key: String, media: InstantPageDrawnMedia, kind: String, mediaIndex: Int, event: Value?) -> Value {
        drawnMedia[key] = media
        if mediaIndex >= 0 {
            drawnMediaIds[mediaIndex] = "media_\(key)"
        }
        return .record([
            "key": .string(key),
            "native": .bool(false),
            "image": .string(LoomMediaImages.name(key)),
            "kind": .string(kind),
            "gif": .string(media.gifName(key: key) ?? ""),
            "tappable": .bool(event != nil),
            "event": event ?? .record([:])
        ])
    }

    private func appendMediaBlock(
        itemKey: String,
        dimensions: CGSize? = nil,
        caption: InstantPageCaption,
        isCover: Bool,
        topSpacing: CGFloat,
        bottomSpacing: CGFloat,
        leadingInset: CGFloat,
        trailingInset: CGFloat,
        detailsPath: [(index: Int, initial: Bool)],
        embedDepth: Int,
        embedBarX: CGFloat,
        blocked: Bool = false,
        kind: String = "media",
        extra: [String: Value] = [:]
    ) {
        let id = nextBlockId()
        var fields: [String: Value] = [
            "id": .string(id),
            "kind": .string(kind),
            "itemKey": .string(itemKey),
            "blocked": .bool(blocked),
            "dims": dimensions.map { .list([.double(Double($0.width)), .double(Double($0.height))]) } ?? .null,
            "isCover": .bool(isCover),
            "captionInset": .double(Double(leadingInset)),
            "leadingInset": .double(Double(leadingInset)),
            "trailingInset": .double(Double(trailingInset)),
            "topSpacing": .double(Double(topSpacing)),
            "bottomSpacing": .double(Double(bottomSpacing)),
            "detailsPath": detailsPathValue(detailsPath),
            "embedDepth": .int(embedDepth),
            "embedBarX": .double(Double(embedBarX))
        ]
        fields.merge(extra) { _, next in next }
        populateCaptionFields(into: &fields, caption: caption, blockId: id, detailsPath: detailsPath)
        if kind == "slideshow", case let .list(slides)? = extra["slides"] {
            let first = extra["firstMediaIndex"]?.asInt ?? 0
            for offset in 0 ..< slides.count {
                drawnMediaIds[first + offset] = "\(id)_slide_\(offset)"
            }
        }
        blocks.append(.record(fields))
    }

    private func appendStandaloneCaption(
        _ caption: InstantPageCaption,
        leadingInset: CGFloat,
        trailingInset: CGFloat,
        bottomSpacing: CGFloat,
        detailsPath: [(index: Int, initial: Bool)],
        embedDepth: Int,
        embedBarX: CGFloat
    ) {
        let hasText: Bool
        if case .empty = caption.text { hasText = false } else { hasText = true }
        let hasCredit: Bool
        if case .empty = caption.credit { hasCredit = false } else { hasCredit = true }
        if hasText {
            _ = appendTextBlock(caption.text, category: .caption, topSpacing: 14, bottomSpacing: hasCredit ? 0 : bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)
        }
        if hasCredit {
            _ = appendTextBlock(caption.credit, category: .credit, topSpacing: hasText ? 10 : 14, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)
        }
    }

    private func populateCaptionFields(
        into fields: inout [String: Value],
        caption: InstantPageCaption,
        blockId: String,
        detailsPath: [(index: Int, initial: Bool)]
    ) {
        let captionAttrs = pageTheme.textCategories.attributes(type: .caption, link: false)
        let creditAttrs = pageTheme.textCategories.attributes(type: .credit, link: false)
        if case .empty = caption.text {
            fields["captionSpans"] = .list([])
            fields["captionRTL"] = .bool(false)
        } else {
            let converted = convertRichText(caption.text, baseAttributes: captionAttrs, forceItalic: false, forceMono: false, blockId: blockId, detailsPath: detailsPath)
            fields["captionSpans"] = .list(converted.spans)
            fields["captionRTL"] = .bool(converted.containsRTL)
        }
        fields["captionFontSize"] = .double(Double(captionAttrs.font.size))

        if case .empty = caption.credit {
            fields["creditSpans"] = .list([])
        } else {
            let converted = convertRichText(caption.credit, baseAttributes: creditAttrs, forceItalic: false, forceMono: false, blockId: blockId, detailsPath: detailsPath)
            fields["creditSpans"] = .list(converted.spans)
        }
        fields["creditFontSize"] = .double(Double(creditAttrs.font.size))
    }

    private struct SpanStyle: Equatable {
        var weight: String?
        var italic = false
        var mono = false
        var underline = false
        var strike = false
        var size: CGFloat?
        var color: String?
        var background: String?
        var linkTarget: String?
        var spoiler = false
    }

    private struct ConvertedText {
        let spans: [Value]
        let plainText: String
        let containsRTL: Bool
    }

    private func registerLink(url: String, webpageId: MediaId?) -> String {
        let key = "link_\(linkCounter)"
        linkCounter += 1
        linkUrls[key] = url
        links[key] = .record([
            "url": .string(url),
            "webpageId": .string(ArticleIdentifiers.encodeMediaId(webpageId))
        ])
        return key
    }

    private func convertRichText(
        _ richText: RichText,
        baseAttributes: InstantPageTextAttributes,
        forceItalic: Bool,
        forceMono: Bool,
        blockId: String,
        detailsPath: [(index: Int, initial: Bool)]
    ) -> ConvertedText {
        var runs: [(text: String, style: SpanStyle, emoji: String?)] = []
        var baseStyle = SpanStyle()
        switch baseAttributes.font.weight {
        case .medium: baseStyle.weight = "medium"
        case .semibold: baseStyle.weight = "semibold"
        case .regular: break
        }
        baseStyle.italic = forceItalic
        baseStyle.mono = forceMono
        baseStyle.underline = baseAttributes.underline

        let linkColorHex = Self.hexColor(pageTheme.linkColor)
        let linkHighlightHex = Self.hexColor(pageTheme.linkHighlightColor)
        let markerColorHex = Self.hexColor(pageTheme.markerColor)

        func walk(_ node: RichText, style: SpanStyle) {
            switch node {
            case .empty:
                break
            case let .plain(str):
                guard !str.isEmpty else { return }
                if let last = runs.last, last.emoji == nil, last.style == style {
                    runs[runs.count - 1].text += str
                } else {
                    runs.append((str, style, nil))
                }
            case let .bold(inner):
                var next = style
                next.weight = "bold"
                walk(inner, style: next)
            case let .italic(inner):
                var next = style
                next.italic = true
                walk(inner, style: next)
            case let .underline(inner):
                var next = style
                next.underline = true
                walk(inner, style: next)
            case let .strikethrough(inner):
                var next = style
                next.strike = true
                walk(inner, style: next)
            case let .fixed(inner):
                var next = style
                next.mono = true
                walk(inner, style: next)
            case let .url(inner, url, webpageId):
                var next = style
                next.color = linkColorHex
                next.linkTarget = registerLink(url: url, webpageId: webpageId)
                if webpageId != nil {
                    next.background = linkHighlightHex
                }
                walk(inner, style: next)
            case let .email(inner, email):
                var next = style
                next.weight = "bold"
                next.underline = true
                next.linkTarget = registerLink(url: "mailto:\(email)", webpageId: nil)
                walk(inner, style: next)
            case let .phone(inner, phone):
                var next = style
                next.weight = "bold"
                next.underline = true
                next.linkTarget = registerLink(url: "tel:\(phone)", webpageId: nil)
                walk(inner, style: next)
            case let .concat(list):
                for item in list {
                    walk(item, style: style)
                }
            case let .subscript(inner):
                var next = style
                next.size = round((style.size ?? baseAttributes.font.size) * 0.85)
                next.underline = false
                walk(inner, style: next)
            case let .superscript(inner):
                var next = style
                next.size = round((style.size ?? baseAttributes.font.size) * 0.85)
                walk(inner, style: next)
            case let .marked(inner):
                var next = style
                next.background = markerColorHex
                walk(inner, style: next)
            case let .anchor(inner, name):
                let empty: Bool
                if case .empty = inner { empty = true } else { empty = false }
                registerAnchor(name: name, blockId: blockId, detailsPath: detailsPath, offset: -10, reference: !empty)
                if !empty {
                    walk(inner, style: style)
                }
            case let .image(id, _):
                if let latex = instantPageFormulaLatex(in: mediaMap[id]) {
                    walk(.plain(latex), style: style)
                }
            case let .formula(latex):
                walk(.plain(latex), style: style)
            case let .textAutoUrl(inner):
                var next = style
                next.color = linkColorHex
                next.linkTarget = registerLink(url: inner.plainText, webpageId: nil)
                walk(inner, style: next)
            case let .textAutoEmail(inner):
                var next = style
                next.color = linkColorHex
                next.linkTarget = registerLink(url: "mailto:\(inner.plainText)", webpageId: nil)
                walk(inner, style: next)
            case let .textAutoPhone(inner):
                var next = style
                next.color = linkColorHex
                next.linkTarget = registerLink(url: "tel:\(inner.plainText)", webpageId: nil)
                walk(inner, style: next)
            case let .textTonAddress(inner):
                var components = URLComponents(string: "https://t.me/sendgrams")
                components?.queryItems = [URLQueryItem(name: "to", value: inner.plainText)]
                var next = style
                next.color = linkColorHex
                next.linkTarget = registerLink(url: components?.string ?? inner.plainText, webpageId: nil)
                walk(inner, style: next)
            case let .textMention(inner), let .textHashtag(inner), let .textBotCommand(inner), let .textCashtag(inner):
                var next = style
                next.color = linkColorHex
                next.linkTarget = registerLink(url: inner.plainText, webpageId: nil)
                walk(inner, style: next)
            case let .textMentionName(inner, peerId):
                if peerId > 0 && peerId < (1 << 52) {
                    var next = style
                    next.color = linkColorHex
                    next.linkTarget = registerLink(url: "tg://user?id=\(peerId)", webpageId: nil)
                    walk(inner, style: next)
                } else {
                    walk(inner, style: style)
                }
            case let .textBankCard(inner):
                var next = style
                next.color = linkColorHex
                walk(inner, style: next)
            case let .textSpoiler(inner):
                var next = style
                next.spoiler = true
                walk(inner, style: next)
            case let .textCustomEmoji(fileId, alt):
                runs.append((alt.isEmpty ? " " : alt, style, "\(fileId)"))
            case let .textDate(inner, _, _):
                walk(inner, style: style)
            case let .textButton(button):
                walk(button.text, style: style)
            }
        }

        walk(richText, style: baseStyle)

        let plainText = runs.map(\.text).joined()
        let spans = Self.encodeSpans(runs)
        return ConvertedText(spans: spans, plainText: plainText, containsRTL: Self.containsRTL(plainText))
    }

    private static func encodeSpans(_ runs: [(text: String, style: SpanStyle, emoji: String?)]) -> [Value] {
        var result: [Value] = []
        let limit = LoomSpans.maxSpans
        if runs.count <= limit {
            for run in runs {
                result.append(spanValue(text: run.text, style: run.style, emoji: run.emoji))
            }
        } else {
            for run in runs.prefix(limit - 1) {
                result.append(spanValue(text: run.text, style: run.style, emoji: run.emoji))
            }
            let tailText = runs.dropFirst(limit - 1).map(\.text).joined()
            result.append(.record(["text": .string(tailText)]))
        }
        return result
    }

    private static func spanValue(text: String, style: SpanStyle, emoji: String?) -> Value {
        var record: [String: Value] = ["text": .string(text)]
        if let weight = style.weight { record["weight"] = .string(weight) }
        if style.italic { record["italic"] = .bool(true) }
        if style.mono { record["mono"] = .bool(true) }
        if style.underline { record["underline"] = .bool(true) }
        if style.strike { record["strike"] = .bool(true) }
        if let size = style.size { record["size"] = .double(Double(size)) }
        if let color = style.color { record["color"] = .string(color) }
        if let background = style.background { record["background"] = .string(background) }
        if let linkTarget = style.linkTarget { record["link"] = .string(linkTarget) }
        if style.spoiler { record["spoiler"] = .bool(true) }
        if let emoji { record["emoji"] = .string(emoji) }
        return .record(record)
    }

    private func highlightedCode(text: RichText, language: String) -> ([Value]?, InstantPageCodeHighlight?) {
        let code = text.plainText
        guard !code.isEmpty else { return (nil, nil) }
        let lookupLanguage = language.lowercased()
        if let tokens = CodeSyntax.cachedTokens(code: code, language: lookupLanguage) {
            return (tokens.map { .record(["offset": .int($0.offset), "length": .int($0.length), "kind": .string($0.key)]) }, nil)
        }
        let highlight = InstantPageCodeHighlight(key: InstantPageCodeHighlightKey(code: code, language: language)) {
            CodeSyntax.cachedTokens(code: code, language: lookupLanguage) != nil
        }
        return ([], highlight)
    }

    fileprivate static func containsRTL(_ string: String) -> Bool {
        for scalar in string.unicodeScalars {
            let v = scalar.value
            if (v >= 0x0590 && v <= 0x08FF) || (v >= 0xFB1D && v <= 0xFDFF) || (v >= 0xFE70 && v <= 0xFEFF) {
                return true
            }
        }
        return false
    }

    static func hexColor(_ color: NSColor) -> String {
        LoomColorHex.clampedSRGB(color, omittingOpaqueAlpha: true)
    }
}
