import Foundation
import ChatInputPanel
import HostedRows
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import InputDataUI

final class ChatLoomHistoryList {
    typealias RowPositions = LoomReversedListIndex
    let root: any LoomPageView
    let isAttached: Bool
    let drawnRows: ChatLoomDrawnRows
    private(set) lazy var pins = ChatHistoryPins(list: self)
    let interaction = ChatLoomDrawnRowInteraction()
    let delivery = PublicationState()
    let resources = ResourceState()
    var drawnWidth: DrawnWidth?
    var keys = ChatLoomHistoryStableMap<Int>()
    var positions = RowPositions()
    var order: [Int] = []
    var rows: [Value] = []
    var lastList: [HostedRowItem] = []
    var messageWaits: [EngineMessage.Id: Int] = [:]
    var republishMeasured: (() -> Bool)?
    var onScroll: (() -> Void)?
    var opened = false
    private(set) var isBound = false
    private var stopScrolls: [() -> Void] = []
    private var scrolled: CGPoint?
    let surfaceMenu = MetaDisposable()
    typealias Reference = (presentation: TelegramPresentationTheme, identity: Int, filterID: AnyHashable?)
    private(set) var drawnTheme: Reference? { didSet { drawnAssistantTheme = nil } }
    private var drawnAssistantTheme: Reference??
    var view: LoomView { root as! LoomView }
    var loomView: (any LoomPageView)? { root }
    var isUpdating: Bool { (root as? LoomView)?.isUpdating == true }
    private var screen: LoomEmbeddedScreen?
    private var nextKey = 0
    private var itemRowState: [Int: [String: Value]] = [:]
    private var stripRowState: [Int: [String: Value]] = [:]
    private var scheduledRowState = false
    private var attachedImagesIdentity: Int?
    private var chainingAttachedImages = false
    private(set) var floatingSeparators = Set<Int>()
    private var rowState: [String: Value] = [:]
    private var prefetching = false
    var insets: (top: CGFloat, bottom: CGFloat) = (0, 0)
    private(set) var pendingInvalidations = Set<Int>()

    private var emit: ((String, [Value]) -> Void)?
    var onEmit: ((String, [Value]) -> Void)? {
        get { (root as? LoomView).map(\.onEmit) ?? emit }
        set { if let view = root as? LoomView { view.onEmit = newValue } else { emit = newValue } }
    }
    var audio: ChatLoomDrawnAudioLive?

    init(attaching root: any LoomPageView, presentation: TelegramPresentationTheme, owner: ChatLoomDrawnRows, context: (any AccountContextProtocol)?, embedded: Bool = true,
         emit: ((String, [Value]) -> Void)? = nil) {
        (self.root, self.emit) = (root, emit)
        isAttached = embedded
        drawnRows = owner
        drawnTheme = (presentation, root.theme.identity, root.theme.hostTextContentFilter?.id)
        if embedded { chainAttachedImages(); installDrawn(owner, context: context) }
    }

    convenience init?(context: any AccountContextProtocol, environment: LoomUIEnvironment? = nil, frame: NSRect = .zero, bubbleShape: ChatLoomBubbleShape, drawnOptions: ChatLoomDrawnRows.Options = .init()) {
        guard let environment = environment ?? (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let owner = ChatLoomDrawnRows(shape: bubbleShape, options: drawnOptions)
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.history.list.drawn", bundle: .module), environment: environment, account: context,
                                              frame: ChatHistoryPublicationPolicy.sizing.bounds(frame.size), libraries: LoomLibraries.rowData(owner),
                                              automaticallyUpdatesAppearance: false, prefetchImages: false, rendersInitially: false,
                                              hostTextRegistry: owner.registry) else { return nil }
        self.init(attaching: screen.view, presentation: theme, owner: owner, context: context, embedded: false)
        self.screen = screen
        view.media = { [weak self] element, _ in self?.mediaControl(element) }
        view.onScroll = { [weak self] _ in self?.rootScrolled() }
        view.renderMargins = (0, 0)
        view.mediaFollowsScroll = Self.mediaFollowsScroll
        screen.bindLazyRowResources = { [weak self] view in
            guard let self else { return }
            _ = self.bindDrawnRows(to: view, owner: owner)
            self.attachedImagesIdentity = nil
            if let drawnTheme = self.drawnTheme { self.updateAttachedReference(drawnTheme.presentation) }
            if let document = view.pageDocument { view.configureTable(from: document, margin: Self.lazyMarginOverride, keep: Self.lazyKeepOverride) }
        }
        view.configureTable(from: screen.document, margin: Self.lazyMarginOverride, keep: Self.lazyKeepOverride)
        chainAttachedImages()
        guard bindAttached() else { return nil }
        installDrawn(owner, context: context)
    }

    deinit {
        stopScrolls.forEach { $0() }
        surfaceMenu.dispose()
    }

    private var drawnAssistantReference: Reference? {
        if let drawnAssistantTheme { return drawnAssistantTheme }
        let value = drawnTheme.map { (presentation: $0.presentation.assistantChatPresentation(), identity: $0.identity, filterID: $0.filterID) }
        drawnAssistantTheme = .some(value)
        return value
    }
    static var themeContext: (TelegramPresentationTheme) -> LoomUIContext? = { InputDataUIHooks.loomEnvironment($0)?.context }

    func drawnReference(for row: HostedRowItem?) -> Reference? {
        let message = row as? ChatHistoryMessageRow
        let activity = row as? ChatCompactActivityItem
        let widget = row as? ChatCompactAssistantWidgetItem
        guard (message?.chatInteraction ?? activity?.chatInteraction ?? widget?.chatInteraction)?.assistantLayout == true else { return drawnTheme }
        if let drawnTheme, let presentation = message?.presentation ?? activity?.presentation ?? widget?.presentation,
           presentation.fontSize == drawnTheme.presentation.fontSize, presentation.colors == drawnTheme.presentation.colors {
            return drawnTheme
        }
        return drawnAssistantReference
    }
    static func chainImages(_ theme: inout LoomTheme, owner: ChatLoomDrawnRows) {
        let images = owner.images
        let fallback = theme.images
        theme.images = { [weak images] name in images?.image(name) ?? ChatLoomDrawnGeneratedImages.image(name) ?? fallback?(name) }
    }

    func updateTheme(_ presentation: TelegramPresentationTheme) {
        guard let current = drawnTheme, current.presentation !== presentation,
              var context = Self.themeContext(presentation) else { return }
        Self.chainImages(&context.theme, owner: drawnRows)
        drawnTheme = (presentation, context.theme.identity, context.theme.hostTextContentFilter?.id)
        view.update(theme: context)
        republish(forced: [])
    }

    func bindAttached() -> Bool {
        if isBound { return true }
        guard bindDrawnRows(to: root, owner: drawnRows) else { return false }
        isBound = true
        return true
    }

    func chainAttachedImages() {
        guard !chainingAttachedImages, attachedImagesIdentity != root.theme.identity else { return }
        chainingAttachedImages = true
        defer { chainingAttachedImages = false }
        var theme = root.theme
        Self.chainImages(&theme, owner: drawnRows)
        root.replaceTheme(theme)
        attachedImagesIdentity = root.theme.identity
    }

    func installDrawn(_ drawnRows: ChatLoomDrawnRows, context: (any AccountContextProtocol)?) {
        if isAttached {
            stopScrolls.append(root.followScrolls { [weak self] in
                guard let self, let offset = root.pageScroll?.scrollOffset, offset != scrolled else { return }
                scrolled = offset
                rootScrolled()
            })
        }
        if let view = root as? LoomView {
            let id = view.addScrollObserver(strips: true) { [weak self] scroll in
                if scroll.kind == .hscroll { self?.stripScrolled(scroll) }
            }
            stopScrolls.append { [weak view] in view?.removeScrollObserver(id) }
        }
        drawnRows.installHostedLayers(on: root)
        drawnRows.capacityAvailable = { [weak self] in self?.scheduleDrawnCapacityRetry() }
        drawnRows.rowItem = { [weak self] in self?.item(for: $0) }
        drawnRows.visual.attach { [weak self] in self?.republish(forced: $0) }
        drawnRows.visual.displayView = root
        if let context {
            ChatLoomDrawnAudioLive.install(on: self, context: context)
            root.images = drawnRows.imageChain(context: context, base: ChatLoomDrawnRichImages(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages))
        }
        ChatLoomDrawnRichTextRefresh.register(self) { [weak self] item in
            guard let self, let key = self.keys[item.stableId] else { return }
            if self.isOnScreen(key) {
                self.republish(forced: [key])
            } else {
                self.pendingInvalidations.insert(key)
            }
        }
        ChatLoomDrawnRowState.register(self) { [weak self] values in self?.applyRowState(values) }
        bindInteraction()
    }

    private func isOnScreen(_ key: Int) -> Bool {
        Self.isOnScreen(positioned: positions[key] != nil, realised: drawnRows.token(for: key) != nil)
    }

    static func isOnScreen(positioned: Bool, realised: Bool) -> Bool {
        positioned && realised
    }

    private func applyRowState(_ values: [(item: HostedRowItem, values: [String: Value])]) {
        var next: [Int: [String: Value]] = [:]
        var visibleChanged = false
        for value in values {
            guard let key = keys[value.item.stableId], item(for: key) === value.item else { continue }
            if !visibleChanged, itemRowState[key] != value.values, isOnScreen(key) { visibleChanged = true }
            next[key] = value.values
        }
        itemRowState = next
        publishRowState(update: visibleChanged)
        flushPendingInvalidations()
    }

    var rowStateKeys: Set<String> { Set(rowState.keys) }

    func flushPendingInvalidations() {
        guard !pendingInvalidations.isEmpty else { return }
        let ready = pendingInvalidations.filter { isOnScreen($0) }
        guard !ready.isEmpty else { return }
        pendingInvalidations.subtract(ready)
        republish(forced: ready)
    }

    private func publishRowState(update: Bool = true) {
        var next: [String: Value] = [:]
        for key in Set(itemRowState.keys).union(stripRowState.keys) {
            let values = (itemRowState[key] ?? [:]).merging(stripRowState[key] ?? [:]) { _, strip in strip }
            next["\(key)"] = .record(LoomRecord(values))
        }
        guard next != rowState else { return }
        rowState = next
        root.set(ChatLoomDrawnRowState.stateName, .record(LoomRecord(next)))
        if update { root.updateNow() }
    }

    private func scheduleRowState() {
        guard !scheduledRowState else { return }
        scheduledRowState = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduledRowState = false
            self.publishRowState()
        }
    }

    private func stripScrolled(_ strip: Element) {
        let id = strip.style.id
        guard id.hasPrefix("rt"), let key = strip.ancestorValue({ $0.hasPrefix("m") ? Int($0.dropFirst()) : nil }) else { return }
        let range = strip.contentSize.width - strip.frame.width
        let progress = Value.double(range > 0 ? Double(min(1, max(0, strip.scrollOffset.x / range))) : 0)
        let thumb = ChatLoomDrawnRichTextContent.scrollerThumbId(id)
        guard stripRowState[key]?[thumb] != progress else { return }
        stripRowState[key, default: [:]][thumb] = progress
        scheduleRowState()
    }

    private func forgetStrips(_ key: Int) {
        guard stripRowState.removeValue(forKey: key) != nil else { return }
        scheduleRowState()
    }

    func updateAttachedReference(_ presentation: TelegramPresentationTheme) {
        chainAttachedImages()
        let identity = root.theme.identity
        let filterID = root.theme.hostTextContentFilter?.id
        guard let current = drawnTheme, current.presentation !== presentation || current.identity != identity || current.filterID != filterID else { return }
        drawnTheme = (presentation, identity, filterID)
        republish(forced: [])
    }

    func mediaControl(_ element: Element) -> LoomNativeControl? {
        if let control = drawnRows.mediaControl(source: element.style.image, size: element.frame.size) { return control }
        let source = element.style.image
        guard source.hasPrefix(ChatSurfaceControl.sourcePrefix),
              let key = source.dropFirst(ChatSurfaceControl.sourcePrefix.count).split(separator: ":").first.flatMap({ Int($0) }) else { return nil }
        return (item(for: key) as? ChatSurfaceRow)?.surfaceControl(release: { [weak root, weak element] in
            if let element { _ = (root as? LoomView)?.releaseNative(for: element) }
        }, key: key, in: root)
    }

    func rootScrolled() {
        if opened, !isAttached { startPrefetching() }
        interaction.removeTooltip()
        interaction.cancelLongHover()
        interaction.native?.historyScrolled()
        drawnRows.pointerMoved()
        flushPendingInvalidations()
        onScroll?()
    }

    func bindDrawnRows(to view: any LoomPageView, owner: ChatLoomDrawnRows) -> Bool {
        view.bindRowResources(prepare: { [weak self] lifetime, value in
            guard let self, let row = LoomTableRow.identity(value), lifetime.key == .int(row.key),
                  let palette = self.drawnPalette else { return }
            let item = self.item(for: row.key)
            owner.begin(lifetime, key: row.key, revision: row.revision, palette: palette,
                        candidate: self.drawnCandidate(for: row.key, item: item))
        }, retire: { [weak self] lifetime in
            owner.end(lifetime)
            if case let .int(key) = lifetime.key { self?.forgetStrips(key) }
        })
    }

    private static func env(_ name: String) -> CGFloat? {
        ProcessInfo.processInfo.environment[name].flatMap(Double.init).map { CGFloat($0) }
    }

    static let lazyMarginOverride = env("TG_CHAT_HISTORY_LAZY_MARGIN")
    static let lazyKeepOverride = env("TG_CHAT_HISTORY_LAZY_KEEP")
    private static let createMarginOverride = env("TG_CHAT_HISTORY_CREATE")
    private static let keepMarginOverride = env("TG_CHAT_HISTORY_KEEP")
    static let mediaFollowsScroll = ProcessInfo.processInfo.environment["TG_CHAT_HISTORY_FOLLOW"] != "0"
    func item(for key: Int) -> HostedRowItem? {
        positions[key].map { lastList[$0] }
    }

    func orderIndex(of item: HostedRowItem) -> Int? {
        drawnKey(for: item).flatMap(rowLocation)?.index
    }

    func key(for item: HostedRowItem) -> Int {
        let stableId = item.stableId
        if let key = keys[stableId] { return key }
        nextKey += 1
        keys[stableId] = nextKey
        return nextKey
    }

    static func height(_ item: HostedRowItem) -> CGFloat {
        ChatHistoryPublicationPolicy.sizing.height(item.height)
    }

    func hideSeparators(_ floating: Set<Int>) {
        let changed = floatingSeparators.symmetricDifference(floating)
        guard !changed.isEmpty else { return }
        floatingSeparators = floating
        let drawn = changed.intersection(drawnRows.realizedKeyView)
        if !drawn.isEmpty { republishDrawn(keys: drawn) }
    }

    private func startPrefetching() {
        guard !prefetching else { return }
        prefetching = true
        view.renderMargins = (Self.createMarginOverride ?? ChatHistoryPublicationPolicy.createMargin, Self.keepMarginOverride ?? ChatHistoryPublicationPolicy.keepMargin)
    }

    @discardableResult
    func setInsets(top: CGFloat, bottom: CGFloat, sectionGap: CGFloat) -> Bool {
        let edges = (top + sectionGap, bottom + sectionGap)
        guard insets != edges else { return false }
        insets = edges
        root.setScrollInsets(top: top, bottom: bottom)
        return true
    }
}

#if DEBUG
public extension ChatHistoryMessageRow {
    var debugVisualTiles: [(EngineMessage, CGRect)] {
        (self as? ChatCompactMediaItem)?.visualCells.map { (EngineMessage($0.message), $0.frame) } ?? []
    }
}

public extension ChatLoomHistoryModel {
    var debugHistoryPins: [(String, Int32, CGFloat, CGFloat)] {
        guard let list = (surface as? ChatLoomHistoryListHost)?.list, let view = list.pins.view else { return [] }
        let photos: [(String, Int)] = view.value(of: "senderPhotos")?.asList?.compactMap { photo in
            guard case let .record(photo) = photo, let id = photo["id"]?.asString, let last = photo["last"]?.asInt else { return nil }
            return ("photo:" + id, last)
        } ?? []
        return (photos + list.lastList.map(list.key).map { ("date:\($0)", $0) }).compactMap { id, key in
            guard let rect = view.pageRect(id: id, skipHidden: true), let item = list.item(for: key), let index = index(of: item) else { return nil }
            let message = (item as? any ChatHistoryMessageRow)?.firstMessage
            return (id, message?.id.id ?? 0, rect.midY, frame.height - viewportRect(ofRow: index).maxY)
        }
    }
}
#endif
