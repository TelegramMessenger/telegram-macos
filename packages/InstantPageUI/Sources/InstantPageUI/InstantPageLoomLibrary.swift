import AudioPlayerCore
import AVFoundation
import ChatModeTypes
import Cocoa
import ColorPalette
import InAppSettings
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LockdownMode
import LoomUI
import MessageTextUtils
import Postbox
import RangeSet
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

public final class InstantPageArticle {
    public enum Direction {
        case up
        case down
    }

    public let context: any AccountContextProtocol
    public let url: String
    public let message: String?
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

    public var currentState: InstantPageStoredState {
        session.currentState
    }

    public var scrollState: IVReadState? {
        session.scrollState
    }

    let session: InstantPageSession
    weak var screen: LoomScreenController?

    public init(
        context: any AccountContextProtocol,
        url: String,
        webPage: TelegramMediaWebpage,
        message: String?,
        anchor: String? = nil
    ) {
        self.context = context
        self.url = url
        self.message = message
        self.initialAnchor = anchor
        self.session = InstantPageSession(context: context, url: url, webPage: webPage, message: message, anchor: anchor)
        self.session.article = self
    }

    func attach(_ screen: LoomScreenController?) {
        self.screen = screen
        session.screen = screen
    }

    public var isEditingFindText: Bool { session.pageFind.isEditing }

    @discardableResult
    public func performPageFind(_ action: NSTextFinder.Action) -> Bool {
        session.pageFind.perform(action)
    }

    @discardableResult
    public func dismissPageFind() -> Bool {
        session.pageFind.dismiss()
    }

    public func scrollPage(direction: Direction) {
        let name = direction == .up ? "up" : "down"
        _ = screen?.handle("scrollPage", [.string(name)])
    }

    public func scrollToAnchor(_ anchor: String, animated: Bool = true) {
        _ = screen?.handle("scrollToAnchor", [.string(anchor), .bool(animated)])
    }

    public func updateWebPage(_ webPage: TelegramMediaWebpage, anchor: String?, state: InstantPageStoredState? = nil) {
        session.updateWebPage(webPage, anchor: anchor, state: state)
    }

    public func reloadData() {
        session.rebuildDocument(force: true)
    }

    public func openInfo(_ peerId: PeerId, _ openChat: Bool, _ postId: MessageId?, _ action: ChatInitialAction?) {
        session.pendingPeerAction = action
        let encodedMessageId = InstantPageLoomLibrary.encodeMessageId(postId)
        if screen?.handle("openInfo", [.string("\(peerId.toInt64())"), .bool(openChat), .string(encodedMessageId)]) != true {
            session.openPeer(peerIdValue: "\(peerId.toInt64())", openChat: openChat, messageIdValue: encodedMessageId)
        }
    }
}

enum InstantPageLoomLibrary {
    struct Built {
        let state: [String: Value]
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
        let mediaMeasure: LoomNativeControlMeasure
        let layers: LoomHostedLayerFactory
        let images: LoomImageSource
    }

    static func make(article: InstantPageArticle) -> Built {
        let session = article.session
        let libraries = LoomLibraries([LoomTelegramLibraries.instantPage])

        libraries.implementSource("instantPage.document") { _, call, update in
            let session = article.session
            if let view = call.origin as? LoomView {
                session.attachView(view)
            }
            return session.subscribeDocument(update)
        }

        libraries.implementSource("instantPage.syncViewport") { [weak session] args, call, update in
            guard let session else { return {} }
            if let view = call.origin as? LoomView {
                session.attachView(view)
            }
            let width = CGFloat(args.first?.asDouble ?? 720)
            let height = CGFloat(args.count > 1 ? (args[1].asDouble ?? 600) : 600)
            session.updateViewport(width: width, height: height)
            update(.int(Int(width)))
            return {}
        }

        libraries.linkValue = { [weak session] in session?.linkUrls[$0] }

        libraries.implement("instantPage.containsRTL") { args in
            .bool(InstantPageDocumentBuilder.containsRTL(args.first?.asString ?? ""))
        }

        libraries.implement("instantPage.parseLink") { args in
            Self.parseLink(args.first?.asString ?? "")
        }

        libraries.implement("instantPage.mergeDetails") { args in
            Self.mergeDetails(current: args.first ?? .record([:]), stored: args.count > 1 ? args[1] : .record([:]))
        }

        libraries.implement("instantPage.withDetailsExpanded") { args in
            Self.withDetailsExpanded(current: args.first ?? .record([:]), indices: args.count > 1 ? args[1] : .list([]))
        }

        libraries.implementAction("instantPage.openUrl") { [weak session] args, call in
            guard let session, let url = args.first?.asString else { return }
            let webpageIdString = args.count > 1 ? (args[1].asString ?? "") : ""
            let progressEvent = args.count > 2 ? (args[2].asString ?? "") : ""
            session.openUrl(url: url, webpageId: Self.decodeMediaId(webpageIdString), progress: { value in
                if !progressEvent.isEmpty {
                    call.send(progressEvent, [.double(Double(value))])
                }
            })
        }

        libraries.implementAction("instantPage.openExternalUrl") { args, _ in
            guard let url = args.first?.asString, !url.isEmpty else { return }
            LinkHooks.shared.openExternalLink(url, false)
        }

        libraries.implementAction("instantPage.openPeer") { [weak session] args, _ in
            guard let session, let peerId = args.first?.asString else { return }
            let openChat = args.count > 1 ? args[1].isTruthy : false
            let messageId = args.count > 2 ? (args[2].asString ?? "") : ""
            session.openPeer(peerIdValue: peerId, openChat: openChat, messageIdValue: messageId)
        }

        libraries.implementAction("instantPage.openMedia") { [weak session] args, _ in
            guard let session, let mediaIndex = args.first?.asInt else { return }
            let slideIndex = args.count > 1 ? (args[1].asInt ?? 0) : 0
            session.openMedia(mediaIndex: mediaIndex, slideIndex: slideIndex)
        }

        libraries.implementAction("instantPage.toggleAudio") { [weak session] args, _ in
            guard let session, let audioId = args.first?.asString else { return }
            session.toggleAudio(audioId: audioId)
        }

        libraries.implementAction("instantPage.seekAudio") { [weak session] args, _ in
            guard let session, let audioId = args.first?.asString, args.count > 1, let progress = args[1].asDouble else { return }
            session.audioPlayback.seek(id: audioId, progress: progress)
        }

        libraries.implementSource("instantPage.audio") { [weak session] _, _, update in
            guard let session else { return {} }
            session.audioPlayback.attach(update)
            return { [weak session] in session?.audioPlayback.detach() }
        }

        libraries.implementSource("instantPage.mediaStatus") { [weak session] _, _, update in
            guard let session else { return {} }
            let token = session.mediaWatcher.attach(update)
            return { [weak session] in session?.mediaWatcher.detach(token) }
        }

        libraries.implementAction("instantPage.toggleMediaFetch") { [weak session] args, _ in
            guard let session, let key = args.first?.asString else { return }
            session.mediaWatcher.toggle(key)
        }

        libraries.implementAction("instantPage.setDetailsExpanded") { [weak session] args, _ in
            guard let session, let index = args.first?.asInt, args.count > 1 else { return }
            session.setDetailsExpanded(index: index, expanded: args[1].isTruthy)
        }

        libraries.implementAction("instantPage.expandDetails") { [weak session] args, _ in
            guard let session, case let .list(values)? = args.first else { return }
            for value in values {
                if let index = value.asInt {
                    session.setDetailsExpanded(index: index, expanded: true)
                }
            }
        }

        libraries.implementAction("instantPage.setWebEmbedHeight") { [weak session] args, _ in
            guard let session, let index = args.first?.asInt, args.count > 1, let height = args[1].asDouble else { return }
            session.updateWebEmbedHeight(index: index, height: CGFloat(height))
        }

        libraries.implementAction("instantPage.scrollToBlock") { [weak session] args, call in
            guard let session else { return }
            if let view = call.origin as? LoomView {
                session.attachView(view)
            }
            let blockId = args.first?.asString ?? ""
            let offset = CGFloat(args.count > 1 ? (args[1].asDouble ?? 0) : 0)
            let animated = args.count > 2 ? args[2].isTruthy : false
            session.scrollToBlock(blockId: blockId, offset: offset, animated: animated)
        }

        libraries.implementAction("instantPage.scrollBy") { [weak session] args, call in
            guard let session else { return }
            if let view = call.origin as? LoomView {
                session.attachView(view)
            }
            let delta = CGFloat(args.first?.asDouble ?? 0)
            let animated = args.count > 1 ? args[1].isTruthy : true
            session.scrollBy(delta: delta, animated: animated)
        }

        libraries.implementAction("instantPage.reportProgress") { [weak session] args, _ in
            guard let session, let progress = args.first?.asDouble else { return }
            session.reportProgress(CGFloat(progress))
        }

        libraries.implementAction("instantPage.syncChrome") { [weak session] args, call in
            guard let session else { return }
            if let view = call.origin as? LoomView {
                session.attachView(view)
            }
            let active = args.first?.isTruthy ?? false
            session.syncChrome(active: active)
        }

        let initialAnchor = article.initialAnchor?.removingPercentEncoding ?? article.initialAnchor ?? ""
        let initialState: [String: Value] = [
            "pendingAnchor": .string(initialAnchor)
        ]

        return Built(
            state: initialState,
            libraries: libraries,
            media: session.mediaFactory,
            mediaMeasure: session.mediaMeasure,
            layers: session.hostedLayers,
            images: session.images
        )
    }

    static func parseLink(_ url: String) -> Value {
        if let range = url.range(of: "#") {
            let base = String(url[..<range.lowerBound])
            let rawAnchor = String(url[range.upperBound...])
            let anchor = rawAnchor.removingPercentEncoding ?? rawAnchor
            return .record(["base": .string(base), "anchor": .string(anchor)])
        }
        return .record(["base": .string(url), "anchor": .string("")])
    }

    static func mergeDetails(current: Value, stored: Value) -> Value {
        var result: [String: Value] = [:]
        if case let .record(dict) = current {
            for (key, value) in dict {
                result[key] = value
            }
        }
        if case let .record(storedDict) = stored {
            for (key, value) in storedDict where result[key] == nil {
                result[key] = value
            }
        }
        return .record(result)
    }

    static func withDetailsExpanded(current: Value, indices: Value) -> Value {
        var result: [String: Value] = [:]
        if case let .record(dict) = current {
            for (key, value) in dict {
                result[key] = value
            }
        }
        if case let .list(list) = indices {
            for item in list {
                if let index = item.asInt {
                    result["\(index)"] = .bool(true)
                }
            }
        }
        return .record(result)
    }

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

    static func encodeMessageId(_ id: MessageId?) -> String {
        guard let id else { return "" }
        return "\(id.peerId.toInt64()):\(id.namespace):\(id.id)"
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

    func interactionControllerDidFinishAnimation(interactive: Bool, for stableId: AnyHashable) {}

    func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView) {}

    func videoTimebase(for stableId: AnyHashable) -> CMTimebase? { nil }

    func applyTimebase(for stableId: AnyHashable, timebase: CMTimebase?) {}
}

final class InstantPageSession {
    private static let itemPrefix = "instant-page-item:"

    let context: any AccountContextProtocol
    let url: String
    let message: String?
    weak var article: InstantPageArticle?
    weak var screen: LoomScreenController?
    private weak var loomView: LoomView?
    lazy var pageFind = InstantPageLoomFind(projection: LoomTextFindProjection(localize: { key, args in
        Localization.translate(key: key, args.map { value -> CVarArg in
            if let number = value.asInt { return number }
            return value.text
        })
    }, evaluate: { name, args in
        guard name == "instantPage.containsRTL" else { return nil }
        return .bool(InstantPageDocumentBuilder.containsRTL(args.first?.asString ?? ""))
    }))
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
    private var webEmbedHeights: [Int: CGFloat] = [:]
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
    private var blockOffsets: [String: CGFloat] = [:]
    private var orderedBlockIds: [String] = []
    private var allInteractiveMedias: [InstantPageMedia] = []
    private var audioMedias: [String: InstantPageMedia] = [:]
    private var drawnMediaIds: [Int: String] = [:]
    private var audioIconRevision = 0
    private var audioIconKeys: Set<String> = []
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
    private let updateLayoutDisposable = MetaDisposable()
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

    var currentState: InstantPageStoredState {
        let details = expandedDetails.keys.sorted().map { index in
            InstantPageStoredDetailsState(index: Int32(clamping: index), expanded: expandedDetails[index] ?? false, details: [])
        }
        let offsetY = loomView?.firstScroll()?.scrollOffset.y ?? lastScrollY
        return InstantPageStoredState(contentOffset: Double(offsetY), details: details)
    }

    var scrollState: IVReadState? {
        let offsetY = loomView?.firstScroll()?.scrollOffset.y ?? lastScrollY
        var matchedIndex: Int?
        var matchedY: CGFloat = 0
        for (idx, blockId) in orderedBlockIds.enumerated() {
            let y = resolvedBlockMinY(blockId) ?? blockOffsets[blockId] ?? 0
            if y <= offsetY + 30 {
                matchedIndex = idx
                matchedY = y
            } else {
                break
            }
        }
        guard let matchedIndex else { return nil }
        return IVReadState(blockId: Int32(matchedIndex), blockOffset: Int32(offsetY - matchedY))
    }

    init(
        context: any AccountContextProtocol,
        url: String,
        webPage: TelegramMediaWebpage,
        message: String?,
        anchor: String?
    ) {
        self.context = context
        self.url = url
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
        updateLayoutDisposable.dispose()
    }

    static func itemKey(from imageName: String) -> String? {
        guard imageName.hasPrefix(itemPrefix) else { return nil }
        return String(imageName.dropFirst(itemPrefix.count))
    }

    var hostedLayers: LoomHostedLayerFactory {
        return { [weak self] element in
            guard let self, let file = self.gifFiles[element.style.image] else { return nil }
            return InstantPageGifLayer(postbox: self.context.account.postbox, file: file)
        }
    }

    var mediaFactory: LoomNativeControlFactory {
        return { [weak self] element, changed in
            guard let self, Self.itemKey(from: element.style.image) != nil else { return nil }
            return InstantPageHostedControl(session: self, changed: changed)
        }
    }

    var mediaMeasure: LoomNativeControlMeasure {
        return { [weak self] element, _ in
            guard let self, let key = Self.itemKey(from: element.style.image),
                  let embed = self.hostedEmbeds[key] else { return nil }
            return embed.size
        }
    }

    func hostedEmbed(for key: String) -> InstantPageHostedEmbed? {
        hostedEmbeds[key]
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
        pageFind.attach(view)
        scrollObserverId = view.addScrollObserver { [weak self] scroll in
            self?.handleScroll(scroll)
        }
    }

    func subscribeDocument(_ update: @escaping (Value) -> Void) -> () -> Void {
        startSubscriptionsIfNeeded()
        if !documentReady {
            rebuildDocument(force: true)
        }
        let disposable = documentPromise.get().start(next: update)
        return { [weak self] in
            disposable.dispose()
            self?.stopSubscriptions()
        }
    }

    private func startSubscriptionsIfNeeded() {
        guard !subscriptionsActive else { return }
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
                self.audioIconRevision += 1
                self.rebuildDocument(force: true)
            }
        }))

        appearanceDisposable.set((ivAppearance(postbox: context.account.postbox) |> deliverOnMainQueue).start(next: { [weak self] appearance in
            guard let self else { return }
            let isFirst = !self.hasReceivedAppearance
            self.hasReceivedAppearance = true
            self.appearance = appearance
            if isFirst {
                self.extractFirstLoadNavigationTargets(appearance: appearance)
            }
            self.rebuildDocument(force: true)
        }))

        loadStoredStateDisposable.set((instantPageStoredState(postbox: context.account.postbox, webPage: webPage) |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self else { return }
            if let state, !state.details.isEmpty {
                for detail in state.details {
                    let index = Int(clamping: detail.index)
                    self.storedDetails[index] = detail.expanded
                    if self.expandedDetails[index] == nil {
                        self.expandedDetails[index] = detail.expanded
                    }
                }
            }
            self.rebuildDocument(force: true)
        }))

        actualizeDisposable.set((actualizedWebpage(account: context.account, webpage: webPage) |> deliverOnMainQueue).start(next: { [weak self] webpage in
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
        updateLayoutDisposable.set(nil)
    }

    private func extractFirstLoadNavigationTargets(appearance: InstantViewAppearance) {
        if initialAnchorFromMessage.isEmpty, let message, case let .Loaded(content) = webPage.content {
            let attr = NSMutableAttributedString()
            _ = attr.append(string: message)
            InstantPageRenderHooks.shared.detectLinks(attr)
            let range = message.nsstring.range(of: content.url)
            if range.location != NSNotFound,
               let link = attr.attribute(NSAttributedString.Key.link, at: range.location, effectiveRange: nil),
               let payload = LinkHooks.shared.linkPayload(link) {
                let anchorRange = payload.nsstring.range(of: "#")
                if anchorRange.location != NSNotFound {
                    let extracted = payload.nsstring.substring(from: anchorRange.location + anchorRange.length)
                    if !extracted.isEmpty {
                        initialAnchorFromMessage = extracted.removingPercentEncoding ?? extracted
                    }
                }
            }
        }
        if let mediaId = webPage.id, let readState = appearance.state[mediaId] {
            savedScrollBlockId = "block_\(readState.blockId)"
            savedScrollOffset = CGFloat(readState.blockOffset)
        }
    }

    func updateViewport(width: CGFloat, height: CGFloat) {
        let clampedWidth = width > 0 ? width : 720
        let widthChanged = abs(clampedWidth - viewportWidth) > 0.5
        viewportWidth = clampedWidth
        if widthChanged {
            rebuildDocument(force: true)
        }
    }

    func updateWebPage(_ nextWebPage: TelegramMediaWebpage, anchor: String?, state: InstantPageStoredState? = nil) {
        if let state, !state.details.isEmpty {
            for detail in state.details {
                let index = Int(clamping: detail.index)
                storedDetails[index] = detail.expanded
                if expandedDetails[index] == nil {
                    expandedDetails[index] = detail.expanded
                }
            }
        }
        if let anchor, !anchor.isEmpty {
            initialAnchorFromMessage = anchor.removingPercentEncoding ?? anchor
        }
        if webPage != nextWebPage {
            webPage = nextWebPage
            codeHighlights = []
            screen?.titleText = article?.defaultBarTitle
            rebuildDocument(force: true)
        } else if state != nil {
            rebuildDocument(force: true)
        }
    }

    func setDetailsExpanded(index: Int, expanded: Bool) {
        expandedDetails[index] = expanded
    }

    func updateWebEmbedHeight(index: Int, height: CGFloat) {
        if let current = webEmbedHeights[index], current >= height {
            return
        }
        webEmbedHeights[index] = height
        let signal: Signal<Void, NoError> = (.complete() |> delay(0.08, queue: Queue.mainQueue()))
        updateLayoutDisposable.set(signal.start(completed: { [weak self] in
            self?.rebuildDocument(force: true)
        }))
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
        let messageId = InstantPageLoomLibrary.decodeMessageId(messageIdValue)
        let action = pendingPeerAction
        pendingPeerAction = nil
        AppActions.perform(.instantPageOpenPeer, context, (peerId, openChat, messageId, action))
        closeAllModals()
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

    func scrollToBlock(blockId: String, offset: CGFloat, animated: Bool) {
        guard let view = loomView else { return }
        view.updateNow()
        guard let scroll = view.firstScroll() else { return }
        if blockId.isEmpty {
            view.scroll(scroll, toOffset: 0, animated: animated)
            return
        }
        if let y = resolvedBlockMinY(blockId) {
            let maxY = max(0, scroll.contentSize.height - scroll.frame.height)
            let targetY = min(max(0, y + offset), maxY)
            view.scroll(scroll, toOffset: targetY, animated: animated)
            return
        }
        if let estimatedY = blockOffsets[blockId] {
            let maxY = max(0, scroll.contentSize.height - scroll.frame.height)
            let roughY = min(max(0, estimatedY + offset), maxY)
            view.scroll(scroll, toOffset: roughY, animated: false)
            view.updateNow()
            if let exactY = resolvedBlockMinY(blockId) {
                let finalY = min(max(0, exactY + offset), max(0, scroll.contentSize.height - scroll.frame.height))
                view.scroll(scroll, toOffset: finalY, animated: animated)
            }
        }
    }

    func scrollBy(delta: CGFloat, animated: Bool) {
        guard let view = loomView, let scroll = view.firstScroll() else { return }
        let maxY = max(0, scroll.contentSize.height - scroll.frame.height)
        let targetY = min(max(0, scroll.scrollOffset.y + delta), maxY)
        view.scroll(scroll, toOffset: targetY, animated: animated)
    }

    private func resolvedBlockMinY(_ blockId: String) -> CGFloat? {
        guard let view = loomView, let scroll = view.firstScroll(),
              let element = view.element(id: blockId) else { return nil }
        return view.absoluteFrame(element).minY - view.absoluteFrame(scroll).minY + scroll.scrollOffset.y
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
                    self.rebuildDocument(force: true)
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

    static func audioIconKey(revision: Int, playing: Bool) -> String {
        "ivaudio_\(revision)_\(playing ? "pause" : "play")"
    }

    static func mapPinKey(revision: Int) -> String {
        "ivmappin_\(revision)"
    }

    private func iconItems(audio: Bool, mapPin: Bool) -> [String: LoomMediaImages.Item] {
        let marker = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let icons = currentTheme.icons
        var items: [String: LoomMediaImages.Item] = [:]
        if audio {
            items[Self.audioIconKey(revision: audioIconRevision, playing: false)] = LoomMediaImages.Item(media: marker, dimensions: nil, placeholder: icons.ivAudioPlay, usesSharedCache: false, signal: { _ in .complete() })
            items[Self.audioIconKey(revision: audioIconRevision, playing: true)] = LoomMediaImages.Item(media: marker, dimensions: nil, placeholder: icons.ivAudioPause, usesSharedCache: false, signal: { _ in .complete() })
        }
        if mapPin {
            items[Self.mapPinKey(revision: audioIconRevision)] = LoomMediaImages.Item(media: marker, dimensions: nil, placeholder: icons.chatMapPin, usesSharedCache: false, signal: { _ in .complete() })
        }
        return items
    }

    func rebuildDocument(force: Bool) {
        let pageTheme = currentPageTheme()
        let builder = InstantPageDocumentBuilder(
            webPage: webPage,
            pageTheme: pageTheme,
            appTheme: currentTheme,
            boundingWidth: viewportWidth,
            webEmbedHeights: webEmbedHeights,
            storedDetails: storedDetails,
            initialAnchor: initialAnchorFromMessage,
            savedScrollBlockId: savedScrollBlockId,
            savedScrollOffset: savedScrollOffset,
            highlightVersion: highlightVersion,
            audioIconRevision: audioIconRevision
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
        let audioIcons = iconItems(audio: !built.audioMedias.isEmpty, mapPin: built.drawnMedia.values.contains { $0.role == .map })
        coverImages.remove(Array(audioIconKeys.subtracting(audioIcons.keys)))
        coverImages.update(audioIcons)
        audioIconKeys = Set(audioIcons.keys)
        audioMedias = built.audioMedias
        drawnMediaIds = built.drawnMediaIds
        audioPlayback.sync(items: built.audioMedias)
        blockOffsets = built.blockOffsets
        orderedBlockIds = built.orderedBlockIds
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
    let blockOffsets: [String: CGFloat]
    let orderedBlockIds: [String]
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
    private let webEmbedHeights: [Int: CGFloat]
    private let storedDetails: [Int: Bool]
    private let initialAnchor: String
    private let savedScrollBlockId: String
    private let savedScrollOffset: CGFloat
    private let highlightVersion: Int
    private let audioIconRevision: Int

    private var blocks: [Value] = []
    private var links: [String: Value] = [:]
    private var linkUrls: [String: String] = [:]
    private var anchors: [String: Value] = [:]
    private var hostedEmbeds: [String: InstantPageHostedEmbed] = [:]
    private var coverMedia: [String: TelegramMediaImage] = [:]
    private var drawnMedia: [String: InstantPageDrawnMedia] = [:]
    private var blockOffsets: [String: CGFloat] = [:]
    private var orderedBlockIds: [String] = []
    private var interactiveMedias: [InstantPageMedia] = []
    private var codeHighlights: [InstantPageCodeHighlight] = []
    private var audioMedias: [String: InstantPageMedia] = [:]
    private var drawnMediaIds: [Int: String] = [:]
    private var slideshows: [Value] = []

    private var blockCounter = 0
    private var linkCounter = 0
    private var mediaIndexCounter = 0
    private var embedIndexCounter = 0
    private var detailsIndexCounter = 0
    private var articleCounter = 0
    private var itemCounter = 0
    private var estimatedY: CGFloat = 0
    private var pageRTL = false
    private var mediaMap: [MediaId: Media] = [:]
    private var lastTextWasRTL = false

    init(
        webPage: TelegramMediaWebpage,
        pageTheme: InstantPageTheme,
        appTheme: TelegramPresentationTheme,
        boundingWidth: CGFloat,
        webEmbedHeights: [Int: CGFloat],
        storedDetails: [Int: Bool],
        initialAnchor: String,
        savedScrollBlockId: String,
        savedScrollOffset: CGFloat,
        highlightVersion: Int,
        audioIconRevision: Int
    ) {
        self.webPage = webPage
        self.pageTheme = pageTheme
        self.appTheme = appTheme
        self.boundingWidth = max(200, boundingWidth)
        self.webEmbedHeights = webEmbedHeights
        self.storedDetails = storedDetails
        self.initialAnchor = initialAnchor
        self.savedScrollBlockId = savedScrollBlockId
        self.savedScrollOffset = savedScrollOffset
        self.highlightVersion = highlightVersion
        self.audioIconRevision = audioIconRevision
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
            "codeBg": .string(Self.hexColor(pageTheme.codeBlockBackgroundColor)),
            "codeHeaderBg": .string(Self.hexColor(pageTheme.linkColor.withAlphaComponent(0.2))),
            "separatorColor": .string(Self.hexColor(pageTheme.separatorColor)),
            "controlColor": .string(Self.hexColor(pageTheme.controlColor)),
            "grayBg": .string(Self.hexColor(appTheme.colors.grayBackground)),
            "ringBackground": .string(Self.hexColor(appTheme.colors.blackTransparent)),
            "detailsArrowColor": .string(Self.hexColor(appTheme.colors.grayText)),
            "blocks": .list(blocks),
            "links": .record(links),
            "anchors": .record(anchors),
            "storedDetails": .record(storedRecord),
            "initialAnchor": .string(initialAnchor),
            "savedScrollBlockId": .string(savedScrollBlockId),
            "savedScrollOffset": .double(Double(savedScrollOffset)),
            "highlightVersion": .int(highlightVersion),
            "slideshows": .list(slideshows)
        ])

        return InstantPageBuiltDocument(
            record: record,
            hostedEmbeds: hostedEmbeds,
            coverMedia: coverMedia,
            drawnMedia: drawnMedia,
            blockOffsets: blockOffsets,
            orderedBlockIds: orderedBlockIds,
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

    private func recordBlock(_ fields: [String: Value], estimatedHeight: CGFloat, topSpacing: CGFloat, bottomSpacing: CGFloat) {
        if let id = fields["id"]?.asString {
            estimatedY += topSpacing
            blockOffsets[id] = estimatedY
            orderedBlockIds.append(id)
            estimatedY += estimatedHeight + bottomSpacing
        }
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
            return appendTextBlock(text, category: .header, alignOverride: nil, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)

        case let .subtitle(text):
            return appendTextBlock(text, category: .subheader, alignOverride: nil, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)

        case let .kicker(text):
            return appendTextBlock(text, category: .kicker, alignOverride: nil, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)

        case let .header(text):
            return appendTextBlock(text, category: .header, alignOverride: nil, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)

        case let .subheader(text):
            return appendTextBlock(text, category: .subheader, alignOverride: nil, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)

        case let .heading(text, level):
            let attrs = pageTheme.headingTextAttributes(level: level, link: false)
            return appendAttributedTextBlock(text, attributes: attrs, alignOverride: nil, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)

        case let .paragraph(text):
            return appendTextBlock(text, category: .paragraph, alignOverride: nil, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)

        case let .footer(text):
            return appendTextBlock(text, category: .caption, alignOverride: nil, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)

        case let .authorDate(author, date):
            let composed = composeAuthorDate(author: author, date: date)
            guard let composed else { return false }
            let align = (pageRTL || lastTextWasRTL) ? "trailing" : nil
            return appendTextBlock(composed, category: .caption, alignOverride: align, topSpacing: topSpacing, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)

        case let .preformatted(text, language):
            let id = nextBlockId()
            let normalizedLang = language?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let hasHeader = !normalizedLang.isEmpty
            let attrs = pageTheme.textCategories.attributes(type: .paragraph, link: false)
            let codeSpans: [Value]
            if let language, !language.isEmpty {
                let (spans, highlight) = buildHighlightedCodeSpans(text: text, language: language, attributes: attrs)
                codeSpans = spans
                if let highlight {
                    codeHighlights.append(highlight)
                }
            } else {
                let converted = convertRichText(text, baseAttributes: attrs, forceItalic: false, forceMono: true, blockId: id, detailsPath: detailsPath)
                codeSpans = converted.spans
            }
            let linesCount = max(1, text.plainText.components(separatedBy: "\n").count)
            let estHeight = CGFloat(linesCount) * attrs.font.size * 1.32 + 28 + (hasHeader ? 22 : 0)
            recordBlock([
                "id": .string(id),
                "kind": .string("preformatted"),
                "hasHeader": .bool(hasHeader),
                "language": .string(normalizedLang),
                "spans": .list(codeSpans),
                "fontSize": .double(Double(attrs.font.size)),
                "leadingInset": .double(Double(embedDepth > 0 ? leadingInset : 0)),
                "trailingInset": .double(Double(embedDepth > 0 ? trailingInset : 0)),
                "topSpacing": .double(Double(topSpacing)),
                "bottomSpacing": .double(Double(bottomSpacing)),
                "detailsPath": detailsPathValue(detailsPath),
                "embedDepth": .int(embedDepth),
                "embedBarX": .double(Double(embedBarX))
            ], estimatedHeight: estHeight, topSpacing: topSpacing, bottomSpacing: bottomSpacing)
            return true

        case .divider:
            let id = nextBlockId()
            let availWidth = max(40, boundingWidth - (embedDepth > 0 ? leadingInset + trailingInset : 0))
            let lineWidth = floor(availWidth / 2)
            recordBlock([
                "id": .string(id),
                "kind": .string("divider"),
                "lineWidth": .double(Double(lineWidth)),
                "topSpacing": .double(Double(topSpacing)),
                "bottomSpacing": .double(Double(bottomSpacing)),
                "detailsPath": detailsPathValue(detailsPath),
                "embedDepth": .int(embedDepth),
                "embedBarX": .double(Double(embedBarX))
            ], estimatedHeight: 1, topSpacing: topSpacing, bottomSpacing: bottomSpacing)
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
                    let width = ceil(NSAttributedString(string: marker, attributes: [.font: NSFont.normal(attrs.font.size)]).size().width)
                    maxMarkerWidth = max(maxMarkerWidth, width)
                } else {
                    markers.append("")
                }
            }
            let markerSpacing: CGFloat = ordered ? 12 : 20
            let bulletOffsetY = floor((attrs.font.size * 1.32 - 6) / 2)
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
                    let align = converted.containsRTL || pageRTL ? "trailing" : "leading"
                    recordBlock([
                        "id": .string(id),
                        "kind": .string("listItem"),
                        "ordered": .bool(ordered),
                        "marker": .string(markers[i]),
                        "markerWidth": .double(Double(max(12, maxMarkerWidth))),
                        "markerSpacing": .double(Double(markerSpacing)),
                        "bulletOffsetY": .double(Double(max(2, bulletOffsetY))),
                        "spans": .list(converted.spans),
                        "fontSize": .double(Double(attrs.font.size)),
                        "align": .string(align),
                        "leadingInset": .double(Double(leadingInset)),
                        "trailingInset": .double(Double(trailingInset)),
                        "topSpacing": .double(Double(itemTop)),
                        "bottomSpacing": .double(Double(itemBottom)),
                        "detailsPath": detailsPathValue(detailsPath),
                        "embedDepth": .int(embedDepth),
                        "embedBarX": .double(Double(embedBarX))
                    ], estimatedHeight: attrs.font.size * 1.6, topSpacing: itemTop, bottomSpacing: itemBottom)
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
            let id = nextBlockId()
            let text = instantPageRichTextFromBlocks(quoteBlocks)
            let attrs = pageTheme.textCategories.attributes(type: .paragraph, link: false)
            let captionAttrs = pageTheme.textCategories.attributes(type: .caption, link: false)
            let converted = convertRichText(text, baseAttributes: attrs, forceItalic: true, forceMono: false, blockId: id, detailsPath: detailsPath)
            let hasCaption: Bool
            let captionSpans: [Value]
            if case .empty = caption {
                hasCaption = false
                captionSpans = []
            } else {
                let c = convertRichText(caption, baseAttributes: captionAttrs, forceItalic: false, forceMono: false, blockId: id, detailsPath: detailsPath)
                hasCaption = !c.spans.isEmpty
                captionSpans = c.spans
            }
            let align = converted.containsRTL || pageRTL ? "trailing" : "leading"
            recordBlock([
                "id": .string(id),
                "kind": .string("blockQuote"),
                "spans": .list(converted.spans),
                "fontSize": .double(Double(attrs.font.size)),
                "hasCaption": .bool(hasCaption),
                "captionSpans": .list(captionSpans),
                "captionFontSize": .double(Double(captionAttrs.font.size)),
                "align": .string(align),
                "leadingInset": .double(Double(leadingInset)),
                "trailingInset": .double(Double(trailingInset)),
                "topSpacing": .double(Double(topSpacing)),
                "bottomSpacing": .double(Double(bottomSpacing)),
                "detailsPath": detailsPathValue(detailsPath),
                "embedDepth": .int(embedDepth),
                "embedBarX": .double(Double(embedBarX))
            ], estimatedHeight: 48, topSpacing: topSpacing, bottomSpacing: bottomSpacing)
            return true

        case let .pullQuote(text, caption):
            let id = nextBlockId()
            let attrs = pageTheme.textCategories.attributes(type: .paragraph, link: false)
            let captionAttrs = pageTheme.textCategories.attributes(type: .caption, link: false)
            let converted = convertRichText(text, baseAttributes: attrs, forceItalic: true, forceMono: false, blockId: id, detailsPath: detailsPath)
            let hasCaption: Bool
            let captionSpans: [Value]
            if case .empty = caption {
                hasCaption = false
                captionSpans = []
            } else {
                let c = convertRichText(caption, baseAttributes: captionAttrs, forceItalic: false, forceMono: false, blockId: id, detailsPath: detailsPath)
                hasCaption = !c.spans.isEmpty
                captionSpans = c.spans
            }
            recordBlock([
                "id": .string(id),
                "kind": .string("pullQuote"),
                "spans": .list(converted.spans),
                "fontSize": .double(Double(attrs.font.size)),
                "hasCaption": .bool(hasCaption),
                "captionSpans": .list(captionSpans),
                "captionFontSize": .double(Double(captionAttrs.font.size)),
                "leadingInset": .double(Double(leadingInset)),
                "trailingInset": .double(Double(trailingInset)),
                "topSpacing": .double(Double(topSpacing)),
                "bottomSpacing": .double(Double(bottomSpacing)),
                "detailsPath": detailsPathValue(detailsPath),
                "embedDepth": .int(embedDepth),
                "embedBarX": .double(Double(embedBarX))
            ], estimatedHeight: 48, topSpacing: topSpacing, bottomSpacing: bottomSpacing)
            return true

        case let .details(title, subBlocks, initiallyExpanded):
            let detailsIndex = detailsIndexCounter
            detailsIndexCounter += 1
            let id = nextBlockId()
            let attrs = pageTheme.textCategories.attributes(type: .paragraph, link: false)
            let converted = convertRichText(title, baseAttributes: attrs, forceItalic: false, forceMono: false, blockId: id, detailsPath: detailsPath)
            let align = converted.containsRTL || pageRTL ? "trailing" : "leading"
            recordBlock([
                "id": .string(id),
                "kind": .string("detailsHeader"),
                "detailsIndex": .int(detailsIndex),
                "initialExpanded": .bool(initiallyExpanded),
                "spans": .list(converted.spans),
                "plainText": .string(title.plainText),
                "fontSize": .double(Double(attrs.font.size)),
                "align": .string(align),
                "leadingInset": .double(Double(leadingInset)),
                "trailingInset": .double(Double(trailingInset)),
                "topSpacing": .double(Double(topSpacing)),
                "bottomSpacing": .double(0),
                "detailsPath": detailsPathValue(detailsPath),
                "embedDepth": .int(embedDepth),
                "embedBarX": .double(Double(embedBarX))
            ], estimatedHeight: 44, topSpacing: topSpacing, bottomSpacing: 0)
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
            recordBlock([
                "id": .string(headerId),
                "kind": .string("relatedHeader"),
                "spans": .list(headerConverted.spans),
                "fontSize": .double(Double(headerAttrs.font.size)),
                "align": .string(pageRTL ? "trailing" : "leading"),
                "topSpacing": .double(Double(topSpacing)),
                "bottomSpacing": .double(0),
                "detailsPath": detailsPathValue(detailsPath),
                "embedDepth": .int(embedDepth),
                "embedBarX": .double(Double(embedBarX))
            ], estimatedHeight: 48, topSpacing: topSpacing, bottomSpacing: 0)

            let titleAttrs = pageTheme.textCategories.attributes(type: .article, link: false)
            let descAttrs = pageTheme.textCategories.attributes(type: .caption, link: false)
            for (idx, article) in articles.enumerated() {
                let rowId = nextBlockId()
                let articleIdx = articleCounter
                articleCounter += 1
                var coverImage = ""
                var hasCover = false
                if let coverId = article.photoId, let cover = mediaMap[coverId] as? TelegramMediaImage {
                    let coverKey = nextItemKey("cover")
                    coverMedia[coverKey] = cover
                    coverImage = LoomMediaImages.name(coverKey)
                    hasCover = true
                }
                let description = article.author == nil && article.date == nil ? article.description : nil
                recordBlock([
                    "id": .string(rowId),
                    "kind": .string("relatedArticle"),
                    "articleIndex": .int(articleIdx),
                    "title": .string(article.title ?? ""),
                    "titleFontSize": .double(Double(titleAttrs.font.size)),
                    "author": article.author.map(Value.string) ?? .null,
                    "dateText": article.date.map { .string(formatDate($0)) } ?? .null,
                    "description": .string(description ?? ""),
                    "descFontSize": .double(Double(descAttrs.font.size)),
                    "hasCover": .bool(hasCover),
                    "coverImage": .string(coverImage),
                    "url": .string(article.url),
                    "webpageId": .string(InstantPageLoomLibrary.encodeMediaId(article.webpageId)),
                    "isLast": .bool(idx == articles.count - 1),
                    "topSpacing": .double(0),
                    "bottomSpacing": .double(idx == articles.count - 1 ? Double(bottomSpacing) : 0),
                    "detailsPath": detailsPathValue(detailsPath),
                    "embedDepth": .int(embedDepth),
                    "embedBarX": .double(Double(embedBarX))
                ], estimatedHeight: 74, topSpacing: 0, bottomSpacing: idx == articles.count - 1 ? bottomSpacing : 0)
            }
            return true

        case let .postEmbed(_, _, avatarId, author, date, subBlocks, caption):
            let headerId = nextBlockId()
            let paraAttrs = pageTheme.textCategories.attributes(type: .paragraph, link: false)
            let captionAttrs = pageTheme.textCategories.attributes(type: .caption, link: false)
            var hasAvatar = false
            var avatarKey = ""
            var avatarTile: Value = .record([:])
            if !author.isEmpty, let avatarId, let avatar = mediaMap[avatarId] as? TelegramMediaImage {
                avatarKey = nextItemKey("avatar")
                avatarTile = drawnTile(key: avatarKey, media: InstantPageDrawnMedia(role: .avatar, image: avatar, webpage: webPage), size: CGSize(width: 50, height: 50), radius: 25, kind: "avatar", mediaIndex: -1, event: nil)
                hasAvatar = true
            }
            let dateText = date != 0 ? DateFormatter.localizedString(from: Date(timeIntervalSince1970: Double(date)), dateStyle: .long, timeStyle: .none) : ""
            if !author.isEmpty || !dateText.isEmpty {
                recordBlock([
                    "id": .string(headerId),
                    "kind": .string("postEmbedHeader"),
                    "hasAvatar": .bool(hasAvatar),
                    "avatar": avatarTile,
                    "author": .string(author),
                    "dateText": .string(dateText),
                    "fontSize": .double(Double(paraAttrs.font.size)),
                    "captionFontSize": .double(Double(captionAttrs.font.size)),
                    "leadingInset": .double(Double(leadingInset)),
                    "trailingInset": .double(Double(trailingInset)),
                    "topSpacing": .double(Double(topSpacing)),
                    "bottomSpacing": .double(10),
                    "detailsPath": detailsPathValue(detailsPath),
                    "embedDepth": .int(embedDepth),
                    "embedBarX": .double(Double(embedBarX))
                ], estimatedHeight: 58, topSpacing: topSpacing, bottomSpacing: 10)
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
            let availWidth = max(40, boundingWidth - (embedDepth > 0 ? leadingInset + trailingInset : 0))
            let filledSize = fittedMediaSize(largest.dimensions.size, availWidth: availWidth, isCover: isCover)
            let mediaIndex = mediaIndexCounter
            mediaIndexCounter += 1
            let mediaUrl = url.map { InstantPageUrlItem(url: $0, webpageId: webpageId) }
            let media = InstantPageMedia(index: mediaIndex, media: image, webpage: webPage, url: mediaUrl, caption: caption.text, credit: caption.credit)
            interactiveMedias.append(media)
            let itemKey = nextItemKey("image")
            let tile = drawnTile(key: itemKey, media: InstantPageDrawnMedia(role: .photo, image: image, webpage: webPage), size: filledSize, radius: 0, kind: "photo", mediaIndex: mediaIndex, event: galleryEvent(mediaIndex))
            appendMediaBlock(itemKey: itemKey, size: filledSize, caption: caption, isCover: isCover, topSpacing: topSpacing, bottomSpacing: bottomSpacing, captionInset: leadingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX, extra: ["tile": tile])
            return true

        case let .video(videoId, caption, autoplay, _, _):
            guard let file = mediaMap[videoId] as? TelegramMediaFile,
                  let dimensions = file.dimensions?.size else { return false }
            let availWidth = max(40, boundingWidth - (embedDepth > 0 ? leadingInset + trailingInset : 0))
            let filledSize = fittedMediaSize(dimensions, availWidth: availWidth, isCover: isCover)
            let mediaIndex = mediaIndexCounter
            mediaIndexCounter += 1
            let media = InstantPageMedia(index: mediaIndex, media: file, webpage: webPage, url: nil, caption: caption.text, credit: caption.credit)
            interactiveMedias.append(media)
            let itemKey = nextItemKey("video")
            let tile = drawnTile(key: itemKey, media: InstantPageDrawnMedia(file: file, autoplay: autoplay, webpage: webPage), size: filledSize, radius: 0, kind: "video", mediaIndex: mediaIndex, event: galleryEvent(mediaIndex))
            appendMediaBlock(itemKey: itemKey, size: filledSize, caption: caption, isCover: isCover, topSpacing: topSpacing, bottomSpacing: bottomSpacing, captionInset: leadingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX, extra: ["tile": tile])
            return true

        case let .collage(subBlocks, caption):
            guard !subBlocks.isEmpty else { return false }
            let spacing: CGFloat = 2
            let availWidth = max(60, boundingWidth - (embedDepth > 0 ? leadingInset + trailingInset : 0))
            let itemsPerRow = max(1, Int(min(round(availWidth / 150), CGFloat(subBlocks.count))))
            let itemSize = floorToScreenPixels(System.backingScale, (availWidth - spacing * CGFloat(max(0, itemsPerRow - 1))) / CGFloat(itemsPerRow))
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
                        tileValues.append(drawnTile(key: key, media: InstantPageDrawnMedia(role: .photo, image: image, webpage: webPage), size: CGSize(width: itemSize, height: itemSize), radius: 0, kind: "photo", mediaIndex: mediaIndex, event: galleryEvent(mediaIndex)))
                    }
                case let .video(videoId, subCaption, autoplay, _, _):
                    if let file = mediaMap[videoId] as? TelegramMediaFile {
                        let mediaIndex = mediaIndexCounter
                        mediaIndexCounter += 1
                        let media = InstantPageMedia(index: mediaIndex, media: file, webpage: webPage, url: nil, caption: subCaption.text, credit: subCaption.credit)
                        interactiveMedias.append(media)
                        let key = nextItemKey("collage")
                        tileValues.append(drawnTile(key: key, media: InstantPageDrawnMedia(file: file, autoplay: autoplay, webpage: webPage), size: CGSize(width: itemSize, height: itemSize), radius: 0, kind: "video", mediaIndex: mediaIndex, event: galleryEvent(mediaIndex)))
                    }
                default:
                    break
                }
            }
            guard !tileValues.isEmpty else { return false }
            var rows: [Value] = []
            var rowIndex = 0
            var cursor = 0
            while cursor < tileValues.count {
                let end = min(cursor + itemsPerRow, tileValues.count)
                rows.append(.record(["id": .string("row_\(rowIndex)"), "tiles": .list(Array(tileValues[cursor..<end]))]))
                cursor = end
                rowIndex += 1
            }
            let id = nextBlockId()
            var fields: [String: Value] = [
                "id": .string(id),
                "kind": .string("collage"),
                "rows": .list(rows),
                "topSpacing": .double(Double(topSpacing)),
                "bottomSpacing": .double(Double(bottomSpacing)),
                "captionInset": .double(Double(leadingInset)),
                "detailsPath": detailsPathValue(detailsPath),
                "embedDepth": .int(embedDepth),
                "embedBarX": .double(Double(embedBarX))
            ]
            populateCaptionFields(into: &fields, caption: caption, blockId: id, detailsPath: detailsPath)
            let estHeight = CGFloat(rows.count) * (itemSize + spacing)
            recordBlock(fields, estimatedHeight: estHeight, topSpacing: topSpacing, bottomSpacing: bottomSpacing)
            return true

        case let .slideshow(subItems, caption):
            let availWidth = max(40, boundingWidth - (embedDepth > 0 ? leadingInset + trailingInset : 0))
            var slides: [Value] = []
            var maxHeight: CGFloat = 0
            let firstIndex = mediaIndexCounter
            for subBlock in subItems {
                if case let .image(imageId, subCaption, url, webpageId, _) = subBlock,
                   let image = mediaMap[imageId] as? TelegramMediaImage,
                   let imageSize = largestImageRepresentation(image.representations)?.dimensions.size {
                    let mediaIndex = mediaIndexCounter
                    mediaIndexCounter += 1
                    let fitted = imageSize.fitted(CGSize(width: availWidth, height: 1200))
                    maxHeight = max(maxHeight, fitted.height)
                    let mediaUrl = url.map { InstantPageUrlItem(url: $0, webpageId: webpageId) }
                    let media = InstantPageMedia(index: mediaIndex, media: image, webpage: webPage, url: mediaUrl, caption: subCaption.text, credit: subCaption.credit)
                    interactiveMedias.append(media)
                    let slideKey = nextItemKey("slide")
                    coverMedia[slideKey] = image
                    slides.append(.record(["id": .string(slideKey), "image": .string(LoomMediaImages.name(slideKey))]))
                }
            }
            guard !slides.isEmpty, maxHeight > 0 else { return false }
            let size = CGSize(width: availWidth, height: maxHeight)
            let key = nextItemKey("slideshow")
            appendMediaBlock(itemKey: key, size: size, caption: caption, isCover: isCover, topSpacing: topSpacing, bottomSpacing: bottomSpacing, captionInset: leadingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX, kind: "slideshow", extra: [
                "slides": .list(slides),
                "slideCount": .int(slides.count),
                "firstMediaIndex": .int(firstIndex)
            ])
            return true

        case let .map(latitude, longitude, zoom, dimensions, caption):
            let availWidth = max(40, boundingWidth - (embedDepth > 0 ? leadingInset + trailingInset : 0))
            let filledSize = fittedMediaSize(dimensions.size, availWidth: availWidth, isCover: isCover)
            let key = nextItemKey("map")
            let mapEvent: Value = .record(["kind": .string("map"), "lat": .double(latitude), "lon": .double(longitude)])
            let tile = drawnTile(key: key, media: .map(latitude: latitude, longitude: longitude, zoom: zoom, dimensions: dimensions.size, webpage: webPage), size: filledSize, radius: 5, kind: "map", mediaIndex: -1, event: mapEvent)
            appendMediaBlock(itemKey: key, size: filledSize, caption: caption, isCover: isCover, topSpacing: topSpacing, bottomSpacing: bottomSpacing, captionInset: leadingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX, extra: ["tile": tile])
            return true

        case let .webEmbed(url, html, dimensions, caption, stretchToWidth, allowScrolling, coverId):
            let embedIndex = embedIndexCounter
            embedIndexCounter += 1
            let availWidth = stretchToWidth ? boundingWidth : max(40, boundingWidth - leadingInset - trailingInset)
            let size: CGSize
            if let dim = dimensions?.size {
                if dim.width <= 0 {
                    size = CGSize(width: availWidth, height: dim.height)
                } else {
                    size = dim.aspectFitted(CGSize(width: availWidth, height: availWidth))
                }
            } else if let knownHeight = webEmbedHeights[embedIndex] {
                size = CGSize(width: availWidth, height: knownHeight)
            } else {
                size = CGSize(width: availWidth, height: 44)
            }
            let key = nextItemKey("embed_\(embedIndex)")
            var blocked = false
            var tile: Value = .record([:])
            if let rawUrl = url, let coverId, let image = mediaMap[coverId] as? TelegramMediaImage {
                var effectiveUrl = rawUrl
                if effectiveUrl.lowercased().contains("youtube"), effectiveUrl.lowercased().contains("embed/") {
                    effectiveUrl = effectiveUrl.replacingOccurrences(of: "embed/", with: "watch?v=")
                }
                let loadedContent = TelegramMediaWebpageLoadedContent(url: effectiveUrl, displayUrl: effectiveUrl, hash: 0, type: "video", websiteName: nil, title: nil, text: nil, embedUrl: effectiveUrl, embedType: "video", embedSize: PixelDimensions(size), duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: image, file: nil, story: nil, attributes: [], instantPage: nil)
                let coverPage = TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.LocalWebpage, id: -1), content: .Loaded(loadedContent))
                tile = drawnTile(key: key, media: InstantPageDrawnMedia(role: .cover, image: image, webpage: coverPage), size: size, radius: 0, kind: "video", mediaIndex: -1, event: .record(["kind": .string("externalUrl"), "url": .string(effectiveUrl)]))
            } else if LockdownMode.effectiveRule(for: .webEmbeds, scope: .extended) == .never {
                blocked = true
            } else {
                hostedEmbeds[key] = InstantPageHostedEmbed(embedIndex: embedIndex, url: url, html: html, enableScrolling: allowScrolling, size: size)
                tile = nativeTile(key: key, size: size)
            }
            appendMediaBlock(itemKey: key, size: size, caption: caption, isCover: isCover, topSpacing: topSpacing, bottomSpacing: bottomSpacing, captionInset: leadingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX, blocked: blocked, extra: ["tile": tile])
            return true

        case let .audio(audioId, caption):
            guard let file = mediaMap[audioId] as? TelegramMediaFile else { return false }
            let mediaIndex = mediaIndexCounter
            mediaIndexCounter += 1
            let media = InstantPageMedia(index: mediaIndex, media: file, webpage: webPage, url: nil, caption: nil, credit: nil)
            interactiveMedias.append(media)
            let size = CGSize(width: boundingWidth, height: 48)
            let key = nextItemKey("audio")
            let audioKey = InstantPageLoomLibrary.encodeMediaId(file.fileId)
            audioMedias[audioKey] = media
            let textColor = Self.hexColor(appTheme.colors.text)
            let grayColor = Self.hexColor(appTheme.colors.grayText)
            var extra: [String: Value] = [
                "audioId": .string(audioKey),
                "hasTitle": .bool(file.isMusic),
                "titleSpans": .list([]),
                "titlePlain": .string(""),
                "textColor": .string(textColor),
                "grayColor": .string(grayColor),
                "borderColor": .string(Self.hexColor(appTheme.colors.border)),
                "playImage": .string(LoomMediaImages.name(InstantPageSession.audioIconKey(revision: audioIconRevision, playing: false))),
                "pauseImage": .string(LoomMediaImages.name(InstantPageSession.audioIconKey(revision: audioIconRevision, playing: true)))
            ]
            if file.isMusic {
                let music = file.musicText
                extra["titleSpans"] = .list([
                    .record(["text": .string(music.1), "weight": .string("medium"), "color": .string(textColor)]),
                    .record(["text": .string(" - "), "weight": .string("regular"), "color": .string(grayColor)]),
                    .record(["text": .string(music.0), "weight": .string("regular"), "color": .string(grayColor)])
                ])
                extra["titlePlain"] = .string(music.1 + " - " + music.0)
            }
            appendMediaBlock(itemKey: key, size: size, caption: caption, isCover: false, topSpacing: topSpacing, bottomSpacing: bottomSpacing, captionInset: leadingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX, kind: "audio", extra: extra)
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
                let radius = Double(instantPageTableCornerRadius)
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
                    "hasText": .bool(cell.text != nil),
                    "spans": .list(cellSpans),
                    "align": .string(align),
                    "filled": .bool(cell.filled),
                    "rounded": .bool(!cell.sides.isDisjoint(with: [.top, .bottom]) && !cell.sides.isDisjoint(with: [.left, .right])),
                    "tl": .double(cell.sides.contains([.top, .left]) ? radius : 0),
                    "tr": .double(cell.sides.contains([.top, .right]) ? radius : 0),
                    "bl": .double(cell.sides.contains([.bottom, .left]) ? radius : 0),
                    "br": .double(cell.sides.contains([.bottom, .right]) ? radius : 0)
                ]))
            }
            let tableContentWidth = leadingInset + layout.totalWidth + trailingInset
            let tableFlat = tableContentWidth <= 4000 && layout.height <= 4000 && tableContentWidth * layout.height <= 1_500_000
            recordBlock([
                "id": .string(id),
                "kind": .string("table"),
                "hasTitle": .bool(!titleConverted.spans.isEmpty),
                "titleSpans": .list(titleConverted.spans),
                "captionFontSize": .double(Double(captionAttrs.font.size)),
                "cells": .list(cellValues),
                "contentWidth": .double(Double(tableContentWidth)),
                "tableHeight": .double(Double(layout.height)),
                "rtl": .bool(pageRTL),
                "flat": .bool(tableFlat),
                "fontSize": .double(Double(tableAttrs.font.size)),
                "textColor": .string(Self.hexColor(tableAttrs.color)),
                "fillColor": .string(Self.hexColor(pageTheme.tableHeaderColor)),
                "borderColor": .string(Self.hexColor(pageTheme.tableBorderColor)),
                "borderWidth": .double(Double(layout.borderWidth)),
                "topSpacing": .double(Double(topSpacing)),
                "bottomSpacing": .double(Double(bottomSpacing)),
                "detailsPath": detailsPathValue(detailsPath),
                "embedDepth": .int(embedDepth),
                "embedBarX": .double(Double(embedBarX))
            ], estimatedHeight: layout.height + (titleConverted.spans.isEmpty ? 0 : 28), topSpacing: topSpacing, bottomSpacing: bottomSpacing)
            return true

        case let .anchor(name):
            let id = nextBlockId()
            registerAnchor(name: name, blockId: id, detailsPath: detailsPath, offset: -10, reference: false)
            recordBlock([
                "id": .string(id),
                "kind": .string("anchor"),
                "topSpacing": .double(0),
                "bottomSpacing": .double(0),
                "detailsPath": detailsPathValue(detailsPath),
                "embedDepth": .int(embedDepth),
                "embedBarX": .double(Double(embedBarX))
            ], estimatedHeight: 0, topSpacing: 0, bottomSpacing: 0)
            return false

        default:
            return false
        }
    }

    private func appendTextBlock(
        _ text: RichText,
        category: InstantPageTextCategoryType,
        alignOverride: String?,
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
            alignOverride: alignOverride,
            topSpacing: topSpacing,
            bottomSpacing: bottomSpacing,
            leadingInset: leadingInset,
            trailingInset: trailingInset,
            detailsPath: detailsPath,
            embedDepth: embedDepth,
            embedBarX: embedBarX
        )
    }

    private func appendAttributedTextBlock(
        _ text: RichText,
        attributes: InstantPageTextAttributes,
        alignOverride: String?,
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
        let align = alignOverride ?? (converted.containsRTL || pageRTL ? "trailing" : "leading")
        let lineHeight: Double = attributes.font.lineSpacingFactor < 0.9 ? 1.2 : 1.35
        let estLines = max(1, ceil(CGFloat(converted.plainText.count) * attributes.font.size * 0.55 / max(120, boundingWidth - leadingInset - trailingInset)))
        recordBlock([
            "id": .string(id),
            "kind": .string("text"),
            "spans": .list(converted.spans),
            "plainText": .string(converted.plainText),
            "fontSize": .double(Double(attributes.font.size)),
            "lineHeight": .double(lineHeight),
            "color": .string(Self.hexColor(attributes.color)),
            "align": .string(align),
            "leadingInset": .double(Double(leadingInset)),
            "trailingInset": .double(Double(trailingInset)),
            "topSpacing": .double(Double(topSpacing)),
            "bottomSpacing": .double(Double(bottomSpacing)),
            "detailsPath": detailsPathValue(detailsPath),
            "embedDepth": .int(embedDepth),
            "embedBarX": .double(Double(embedBarX))
        ], estimatedHeight: estLines * attributes.font.size * CGFloat(lineHeight), topSpacing: topSpacing, bottomSpacing: bottomSpacing)
        return true
    }

    private func galleryEvent(_ mediaIndex: Int) -> Value {
        .record(["kind": .string("gallery"), "mediaIndex": .int(mediaIndex), "slideIndex": .int(0)])
    }

    private func nativeTile(key: String, size: CGSize) -> Value {
        .record([
            "key": .string(key),
            "native": .bool(true),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height))
        ])
    }

    private func drawnTile(key: String, media: InstantPageDrawnMedia, size: CGSize, radius: CGFloat, kind: String, mediaIndex: Int, event: Value?) -> Value {
        drawnMedia[key] = media
        if mediaIndex >= 0 {
            drawnMediaIds[mediaIndex] = "media_\(key)"
        }
        var pin = ""
        var pinSize = CGSize.zero
        if media.role == .map {
            pin = LoomMediaImages.name(InstantPageSession.mapPinKey(revision: audioIconRevision))
            pinSize = appTheme.icons.chatMapPin.backingSize
        }
        return .record([
            "key": .string(key),
            "native": .bool(false),
            "image": .string(LoomMediaImages.name(key)),
            "kind": .string(kind),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
            "radius": .double(Double(radius)),
            "pin": .string(pin),
            "pinW": .double(Double(pinSize.width)),
            "pinH": .double(Double(pinSize.height)),
            "gif": .string(media.gifName(key: key) ?? ""),
            "tappable": .bool(event != nil),
            "event": event ?? .record([:])
        ])
    }

    private func appendMediaBlock(
        itemKey: String,
        size: CGSize,
        caption: InstantPageCaption,
        isCover: Bool,
        topSpacing: CGFloat,
        bottomSpacing: CGFloat,
        captionInset: CGFloat,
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
            "mediaWidth": .double(Double(size.width)),
            "mediaHeight": .double(Double(size.height)),
            "isCover": .bool(isCover),
            "captionInset": .double(Double(captionInset)),
            "topSpacing": .double(Double(topSpacing)),
            "bottomSpacing": .double(Double(bottomSpacing)),
            "detailsPath": detailsPathValue(detailsPath),
            "embedDepth": .int(embedDepth),
            "embedBarX": .double(Double(embedBarX))
        ]
        fields.merge(extra) { _, next in next }
        populateCaptionFields(into: &fields, caption: caption, blockId: id, detailsPath: detailsPath)
        if kind == "slideshow", case let .int(count)? = extra["slideCount"], count > 1 {
            slideshows.append(.record(["key": .string(id), "count": .int(count)]))
        }
        if kind == "slideshow", case let .list(slides)? = extra["slides"] {
            let first = extra["firstMediaIndex"]?.asInt ?? 0
            for offset in 0 ..< slides.count {
                drawnMediaIds[first + offset] = "\(id)_slide_\(offset)"
            }
        }
        recordBlock(fields, estimatedHeight: size.height, topSpacing: topSpacing, bottomSpacing: bottomSpacing)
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
            _ = appendTextBlock(caption.text, category: .caption, alignOverride: nil, topSpacing: 14, bottomSpacing: hasCredit ? 0 : bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)
        }
        if hasCredit {
            _ = appendTextBlock(caption.credit, category: .credit, alignOverride: nil, topSpacing: hasText ? 10 : 14, bottomSpacing: bottomSpacing, leadingInset: leadingInset, trailingInset: trailingInset, detailsPath: detailsPath, embedDepth: embedDepth, embedBarX: embedBarX)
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
        var captionRTL = pageRTL
        if case .empty = caption.text {
            fields["hasCaption"] = .bool(false)
            fields["captionSpans"] = .list([])
            fields["captionAlign"] = .string(pageRTL ? "trailing" : "leading")
        } else {
            let converted = convertRichText(caption.text, baseAttributes: captionAttrs, forceItalic: false, forceMono: false, blockId: blockId, detailsPath: detailsPath)
            captionRTL = converted.containsRTL || pageRTL
            fields["hasCaption"] = .bool(!converted.spans.isEmpty)
            fields["captionSpans"] = .list(converted.spans)
            fields["captionAlign"] = .string(captionRTL ? "trailing" : "leading")
        }
        fields["captionFontSize"] = .double(Double(captionAttrs.font.size))

        if case .empty = caption.credit {
            fields["hasCredit"] = .bool(false)
            fields["creditSpans"] = .list([])
            fields["creditAlign"] = .string(captionRTL ? "trailing" : "leading")
        } else {
            let converted = convertRichText(caption.credit, baseAttributes: creditAttrs, forceItalic: false, forceMono: false, blockId: blockId, detailsPath: detailsPath)
            fields["hasCredit"] = .bool(!converted.spans.isEmpty)
            fields["creditSpans"] = .list(converted.spans)
            fields["creditAlign"] = .string(captionRTL ? "trailing" : "leading")
        }
        fields["creditFontSize"] = .double(Double(creditAttrs.font.size))
    }

    private func fittedMediaSize(_ original: CGSize, availWidth: CGFloat, isCover: Bool) -> CGSize {
        var filled = original.aspectFitted(CGSize(width: availWidth, height: 1200))
        if isCover {
            filled = original.aspectFilled(CGSize(width: availWidth, height: 1))
            if !filled.height.isZero {
                filled = filled.cropped(CGSize(width: availWidth, height: floor(availWidth * 3 / 5)))
            }
        }
        return CGSize(width: max(1, filled.width), height: max(1, filled.height))
    }

    private func composeAuthorDate(author: RichText, date: Int32) -> RichText? {
        if case .empty = author {
            return date != 0 ? .plain(formatDate(date)) : nil
        }
        guard date != 0 else { return author }
        let dateText = RichText.plain(formatDate(date))
        let formatString = _NSLocalizedString("InstantPage.AuthorAndDateTitle")
        if let authorRange = formatString.range(of: "%1$@"), let dateRange = formatString.range(of: "%2$@") {
            if authorRange.lowerBound < dateRange.lowerBound {
                let byPart = String(formatString[formatString.startIndex..<authorRange.lowerBound])
                let middlePart = String(formatString[authorRange.upperBound..<dateRange.lowerBound])
                let endPart = String(formatString[dateRange.upperBound...])
                return .concat([.plain(byPart), author, .plain(middlePart), dateText, .plain(endPart)])
            } else {
                let beforePart = String(formatString[formatString.startIndex..<dateRange.lowerBound])
                let middlePart = String(formatString[dateRange.upperBound..<authorRange.lowerBound])
                let endPart = String(formatString[authorRange.upperBound...])
                return .concat([.plain(beforePart), dateText, .plain(middlePart), author, .plain(endPart)])
            }
        }
        return author
    }

    private func formatDate(_ date: Int32) -> String {
        let formatter = DateFormatter()
        formatter.locale = appAppearance.locale
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        return formatter.string(from: Date(timeIntervalSince1970: Double(date)))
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
            "webpageId": .string(InstantPageLoomLibrary.encodeMediaId(webpageId))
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
                if let formula = mediaMap[id] as? InstantPageFormulaMedia {
                    walk(.plain(formula.latex), style: style)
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

    private func buildHighlightedCodeSpans(
        text: RichText,
        language: String,
        attributes: InstantPageTextAttributes
    ) -> ([Value], InstantPageCodeHighlight?) {
        let code = text.plainText
        guard !code.isEmpty else { return ([.record(["text": .string("")])], nil) }

        let baseColor = attributes.color
        let linkColor = pageTheme.linkColor
        let markerColor = pageTheme.markerColor
        let isDark = appTheme.colors.isDark
        let baseFont = NSFont.code(attributes.font.size)
        let italicFont = NSFont.italicMonospace(attributes.font.size)
        let mediumFont = NSFont.semiboldMonospace(attributes.font.size)

        let highlightColors: [String: NSColor] = [
            "comment": baseColor.withAlphaComponent(0.6),
            "block-comment": baseColor.withAlphaComponent(0.6),
            "prolog": baseColor.withAlphaComponent(0.6),
            "doctype": baseColor.withAlphaComponent(0.6),
            "cdata": baseColor.withAlphaComponent(0.6),
            "punctuation": baseColor.withAlphaComponent(0.7),
            "property": markerColor,
            "tag": markerColor,
            "boolean": linkColor,
            "number": linkColor,
            "constant": linkColor,
            "symbol": linkColor,
            "deleted": linkColor,
            "selector": linkColor,
            "attr-name": linkColor,
            "string": baseColor,
            "char": markerColor,
            "builtin": baseColor,
            "inserted": linkColor,
            "operator": linkColor,
            "entity": linkColor,
            "url": linkColor,
            "atrule": linkColor,
            "attr-value": baseColor,
            "keyword": linkColor,
            "function": linkColor,
            "class-name": markerColor,
            "regex": baseColor,
            "important": markerColor,
            "variable": baseColor
        ]

        let lookup: () -> NSAttributedString? = {
            InstantPageHooks.shared.highlightCode(code, language.lowercased(), isDark, baseColor, baseFont, italicFont, mediumFont, highlightColors)
        }

        if let highlighted = lookup() {
            var runs: [(text: String, style: SpanStyle, emoji: String?)] = []
            let nsString = highlighted.string as NSString
            highlighted.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: highlighted.length), options: []) { value, range, _ in
                let piece = nsString.substring(with: range)
                var style = SpanStyle()
                style.mono = true
                if let color = value as? NSColor {
                    style.color = Self.hexColor(color)
                }
                if let last = runs.last, last.style == style {
                    runs[runs.count - 1].text += piece
                } else {
                    runs.append((piece, style, nil))
                }
            }
            return (Self.encodeSpans(runs), nil)
        }

        let baseAttr = NSAttributedString(string: code, attributes: [.font: baseFont, .foregroundColor: baseColor])
        let highlight = InstantPageCodeHighlight(
            key: InstantPageCodeHighlightKey(code: code, language: language),
            string: baseAttr,
            ranges: [NSRange(location: 0, length: baseAttr.length)],
            complete: false,
            lookup: lookup
        )
        return ([.record(["text": .string(code), "mono": .bool(true)])], highlight)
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
        let converted = color.usingColorSpace(.sRGB) ?? color
        let r = Int(round(max(0, min(1, converted.redComponent)) * 255))
        let g = Int(round(max(0, min(1, converted.greenComponent)) * 255))
        let b = Int(round(max(0, min(1, converted.blueComponent)) * 255))
        let a = Int(round(max(0, min(1, converted.alphaComponent)) * 255))
        if a < 255 {
            return String(format: "#%02x%02x%02x%02x", r, g, b, a)
        }
        return String(format: "#%02x%02x%02x", r, g, b)
    }
}
