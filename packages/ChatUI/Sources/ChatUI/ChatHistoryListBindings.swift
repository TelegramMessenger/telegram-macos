import Foundation
import ChatInputPanel
import HostedRows
import LoomCore
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import InputDataUI

extension LoomEmbeddedScreen {
    func forwardScroll(to parent: LoomView?) {
        externalScroll = { [weak parent] event in
            guard let parent, let scroll = parent.firstScroll() else { return false }
            parent.scrollWheel(with: event, scrolling: scroll)
            return true
        }
    }
}

final class ChatLoomHistoryList {
    typealias RowPositions = LoomReversedListIndex
    let root: LoomView
    let isAttached: Bool
    let drawnRows: ChatLoomDrawnRows?
    let interaction: ChatLoomDrawnRowInteraction?
    let delivery = PublicationState()
    let resources = ResourceState()
    let controls = NSMapTable<NSNumber, RecyclingSlot>.strongToWeakObjects()
    var drawnWidth: DrawnWidth?
    var keys = ChatLoomHistoryStableMap<Int>()
    var positions = RowPositions()
    var order: [Int] = []
    var rows: [Value] = []
    var lastList: [HostedRowItem] = []
    var messageWaits: [MessageId: Int] = [:]
    var republishMeasured: (() -> Bool)?
    var onScroll: (() -> Void)?
    var opened = false
    private(set) var isBound = false
    private var observers: [Int] = []
    typealias Reference = (presentation: TelegramPresentationTheme, identity: Int, filterID: AnyHashable?)
    private(set) var drawnTheme: Reference? { didSet { drawnAssistantTheme = nil } }
    private var drawnAssistantTheme: Reference??
    var view: LoomView { root }
    var loomView: LoomView? { root }
    var scrollElement: Element? { root.firstScroll() }
    private var screen: LoomEmbeddedScreen?
    private var nextKey = 0
    private var pool: [HostedRowView] = []
    private var itemRowState: [Int: [String: Value]] = [:]
    private var stripRowState: [Int: [String: Value]] = [:]
    private var scheduledRowState = false
    private var attachedImagesIdentity: Int?
    private var chainingAttachedImages = false
    private var hostedFloatingSeparators = Set<ObjectIdentifier>()
    private var rowState: [String: Value] = [:]
    private var prefetching = false
    private var prewarmedDate: ChatLoomHistoryDateMount?
    private var insets: (top: CGFloat, bottom: CGFloat) = (0, 0)
    private(set) var pendingInvalidations = Set<Int>()

    init(attaching root: LoomView, presentation: TelegramPresentationTheme, owner: ChatLoomDrawnRows?, context: (any AccountContextProtocol)?, embedded: Bool = true) {
        self.root = root
        isAttached = embedded
        drawnRows = owner
        interaction = owner.map { _ in ChatLoomDrawnRowInteraction() }
        if let owner {
            drawnTheme = (presentation, root.theme.identity, root.theme.hostTextContentFilter?.id)
            if embedded { chainAttachedImages(); installDrawn(owner, context: context) }
        }
    }

    convenience init?(context: any AccountContextProtocol, environment: LoomUIEnvironment? = nil, frame: NSRect = .zero, bubbleShape: ChatLoomBubbleShape? = nil, drawnOptions: ChatLoomDrawnRows.Options = .init()) {
        guard let environment = environment ?? (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let id = bubbleShape == nil ? "chat.history.list" : "chat.history.list.drawn"
        let owner = bubbleShape.map { ChatLoomDrawnRows(textOffset: 0, shape: $0, options: drawnOptions) }
        guard let screen = LoomEmbeddedScreen(.bundled(id: id, bundle: .module), environment: environment, account: context,
                                              frame: ChatHistoryPublicationPolicy.sizing.bounds(frame.size), libraries: owner.map { LoomLibraries.rowData($0) },
                                              automaticallyUpdatesAppearance: false, prefetchImages: false, rendersInitially: false,
                                              hostTextRegistry: owner?.registry) else { return nil }
        self.init(attaching: screen.view, presentation: theme, owner: owner, context: context, embedded: false)
        self.screen = screen
        root.media = { [weak self] element, _ in self?.mediaControl(element) }
        root.onScroll = { [weak self] _ in self?.rootScrolled() }
        root.renderMargins = (0, 0)
        root.mediaFollowsScroll = Self.mediaFollowsScroll
        root.retainsFollowedMedia = Self.mediaFollowsScroll && Self.retainsRecycled
        root.retainsFollowedMediaControl = { ($0 as? RecyclingSlot)?.owner is HostedRowView }
        screen.bindLazyRowResources = { [weak self] view in
            guard let self else { return }
            self.attachedImagesIdentity = nil
            self.chainAttachedImages()
            view.configureTable(from: view.runtime.document, margin: Self.lazyMarginOverride, keep: Self.lazyKeepOverride)
            if let owner { _ = self.bindDrawnRows(to: view, owner: owner) }
        }
        root.configureTable(from: screen.document, margin: Self.lazyMarginOverride, keep: Self.lazyKeepOverride)
        if let owner {
            chainAttachedImages()
            guard bindAttached() else { return nil }
            installDrawn(owner, context: context)
        }
    }

    deinit { observers.forEach { root.removeScrollObserver($0) } }

    private var drawnAssistantReference: Reference? {
        if let drawnAssistantTheme { return drawnAssistantTheme }
        let value = drawnTheme.map { (presentation: $0.presentation.assistantChatPresentation(), identity: $0.identity, filterID: $0.filterID) }
        drawnAssistantTheme = .some(value)
        return value
    }
    static var themeContext: (TelegramPresentationTheme) -> LoomUIContext? = { InputDataUIHooks.shared.loomEnvironment($0)?.context }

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
        guard let owner = drawnRows, let current = drawnTheme, current.presentation !== presentation,
              var context = Self.themeContext(presentation) else { return }
        Self.chainImages(&context.theme, owner: owner)
        drawnTheme = (presentation, context.theme.identity, context.theme.hostTextContentFilter?.id)
        root.update(theme: context)
        republish(forced: [])
    }

    func bindAttached() -> Bool {
        if isBound { return true }
        guard let owner = drawnRows, bindDrawnRows(to: root, owner: owner) else { return false }
        isBound = true
        return true
    }

    func chainAttachedImages() {
        guard !chainingAttachedImages, let owner = drawnRows, attachedImagesIdentity != root.theme.identity else { return }
        chainingAttachedImages = true
        defer { chainingAttachedImages = false }
        var theme = root.theme
        Self.chainImages(&theme, owner: owner)
        root.replaceTheme(theme)
        attachedImagesIdentity = root.theme.identity
    }

    func installDrawn(_ drawnRows: ChatLoomDrawnRows, context: (any AccountContextProtocol)?) {
        if isAttached {
            observers.append(root.addScrollObserver { [weak self] _ in self?.rootScrolled() })
        }
        observers.append(root.addScrollObserver(strips: true) { [weak self] scroll in
            if scroll.kind == .hscroll { self?.stripScrolled(scroll) }
        })
        drawnRows.installHostedLayers(on: root)
        drawnRows.capacityAvailable = { [weak self] in self?.scheduleDrawnCapacityRetry() }
        drawnRows.rowItem = { [weak self] in self?.item(for: $0) }
        drawnRows.visual.attach { [weak self] in self?.republish(forced: $0) }
        drawnRows.visual.displayView = root
        if let context {
            ChatLoomDrawnAudioLive.install(on: root, owner: drawnRows, context: context)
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
        Self.isOnScreen(positioned: positions[key] != nil, realised: drawnRows?.token(for: key) != nil)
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
        root.runtime.set(ChatLoomDrawnRowState.stateName, .record(LoomRecord(next)))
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
        guard id.hasPrefix("rt"), let key = Self.drawnRowKey(containing: strip) else { return }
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

    private static func drawnRowKey(containing element: Element) -> Int? {
        var current = element.parent
        while let ancestor = current {
            let id = ancestor.style.id
            if id.hasPrefix("m"), let key = Int(id.dropFirst()) { return key }
            current = ancestor.parent
        }
        return nil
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
        if let control = drawnRows?.mediaControl(source: element.style.image, size: element.frame.size) { return control }
        let source = element.style.image
        guard source.hasPrefix("chathistory:"), let key = Int(source.dropFirst("chathistory:".count)),
              let slot = RecyclingSlot(element, resolve: { [weak self] size, previous in
                  self?.mount(key, size, previous)
              }, release: { [weak self] owner in
                  guard let self, let row = owner as? HostedRowView else { return false }
                  self.enqueue(row)
                  return true
              }) else { return nil }
        slot.placement = { owner, rect in
            (owner as? ChatCompactEmbeddedCardItem)?.embeddedFrame.offsetBy(dx: rect.minX, dy: rect.minY) ?? rect
        }
        controls.setObject(slot, forKey: NSNumber(value: key))
        return slot
    }

    private func mount(_ key: Int, _ size: CGSize, _ previous: AnyObject?) -> LoomViewSlot? {
        guard let item = item(for: key) else { return nil }
        if let card = item as? ChatCompactEmbeddedCardItem {
            return card === previous ? nil : LoomViewSlot(card.embeddedView() ?? .init(), owner: card)
        }
        let size = CGSize(width: size.width > 0 ? size.width : item.width, height: size.height > 0 ? size.height : Self.height(item))
        let frame = size.bounds
        if let row = item as? ChatLoomHistoryTopicItem {
            let hidden = hostedSeparatorIsHidden(row)
            if let old = previous as? ChatLoomHistoryTopicMount {
                if old.view.frame.size != size { old.view.setFrameSize(size) }
                old.update(item: row, hidden: hidden)
                return nil
            }
            return ChatLoomHistoryTopicMount(item: row, frame: frame, floating: false, hidden: hidden, list: self).map { LoomViewSlot($0.view, owner: $0) }
        }
        if let row = item as? ChatLoomHistoryDateItem {
            if let old = previous as? ChatLoomHistoryDateMount {
                if old.view.frame.size != size { old.view.setFrameSize(size) }
                old.update(item: row, visible: !hostedSeparatorIsHidden(row))
                return nil
            }
            return ChatLoomHistoryDateMount(item: row, frame: frame, floating: false, list: self).map { LoomViewSlot($0.view, owner: $0) }
        }
        if let row = item as? ChatCompactLoomWidgetItem {
            if let old = previous as? ChatCompactLoomWidgetMount { old.update(item: row, size: size); return nil }
            return ChatCompactLoomWidgetMount(item: row, frame: frame).map { LoomViewSlot($0.view, owner: $0) }
        }
        if let row = item as? ChatHistoryContentFallbackItem {
            if let old = previous as? ChatHistoryContentFallbackMount { old.update(item: row, size: size); return nil }
            return ChatHistoryContentFallbackMount(item: row, frame: frame, list: self).map { LoomViewSlot($0.view, owner: $0) }
        }
        if let row = ChatLoomHistoryServiceMount.row(item) ?? (item as? ChatCompactUnsupportedItem) {
            if let old = previous as? ChatLoomHistoryServiceMount, old.isWarning == (item is ChatCompactUnsupportedItem) {
                if old.view.frame.size != size { old.view.setFrameSize(size) }
                old.update(item: row)
                return nil
            }
            return ChatLoomHistoryServiceMount(item: row, frame: frame, list: self).map { LoomViewSlot($0.view, owner: $0) }
        }
        if let old = previous as? HostedRowView {
            if old.item === item { old.view.setFrameSize(size) }
            else if item.hostsRowView { old.set(item: item, animated: false) }
            return nil
        }
        guard item.hostsRowView, let row = dequeue(size: size) else { return nil }
        if previous == nil { row.view.frame = frame }
        row.set(item: item, animated: false)
        return LoomViewSlot(row.view, owner: row)
    }

    func rootScrolled() {
        if opened, !isAttached { startPrefetching() }
        interaction?.removeTooltip()
        interaction?.cancelLongHover()
        interaction?.native?.historyScrolled()
        drawnRows?.pointerMoved()
        flushPendingInvalidations()
        onScroll?()
    }

    func bindDrawnRows(to view: LoomView, owner: ChatLoomDrawnRows) -> Bool {
        let lists = view.runtime.lazyForEaches
        guard lists.count == 1, let list = lists.first else { return false }
        return view.bindLazyRowResources(to: list, prepare: { [weak self] lifetime, value in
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

    static func warmDocument() {
        #if !DEBUG
        _ = try? LoomScreenSource.bundled(id: "chat.history.list.drawn", bundle: .module).bundledDocument()
        #endif
    }

    private static func env(_ name: String) -> CGFloat? {
        ProcessInfo.processInfo.environment[name].flatMap(Double.init).map { CGFloat($0) }
    }

    static let lazyMarginOverride = env("TG_CHAT_HISTORY_LAZY_MARGIN")
    static let lazyKeepOverride = env("TG_CHAT_HISTORY_LAZY_KEEP")
    private static let createMarginOverride = env("TG_CHAT_HISTORY_CREATE")
    private static let keepMarginOverride = env("TG_CHAT_HISTORY_KEEP")
    static let mediaFollowsScroll = ProcessInfo.processInfo.environment["TG_CHAT_HISTORY_FOLLOW"] != "0"
    static let retainsRecycled = ProcessInfo.processInfo.environment["TG_CHAT_HISTORY_RETAIN"] != "0"
    func item(for key: Int) -> HostedRowItem? {
        positions[key].map { lastList[$0] }
    }

    func orderIndex(of item: HostedRowItem) -> Int? {
        guard let key = keys[item.stableId], let position = positions[key] else { return nil }
        return order.count - 1 - position
    }

    func key(for item: HostedRowItem) -> Int {
        let stableId = item.stableId
        if let key = keys[stableId] { return key }
        nextKey += 1
        keys[stableId] = nextKey
        return nextKey
    }

    func dequeue(size: NSSize) -> HostedRowView? {
        if let row = pool.popLast() {
            row.view.setFrameSize(size)
            row.view.isHidden = false
            return row
        }
        return HostedRowView(frame: size.bounds)
    }

    func enqueue(_ row: HostedRowView) {
        if pool.count < (drawnRows == nil ? 8 : 4) {
            if !ChatLoomHistoryList.retainsRecycled || !row.view.isHidden {
                row.view.removeFromSuperview()
            }
            pool.append(row)
        } else {
            row.view.removeFromSuperview()
        }
    }

    static func height(_ item: HostedRowItem) -> CGFloat {
        ChatHistoryPublicationPolicy.sizing.height(item.height)
    }

    func hostedSeparatorIsHidden(_ item: ChatLoomHistorySeparatorItem) -> Bool {
        hostedFloatingSeparators.contains(ObjectIdentifier(item))
    }

    func syncHostedSeparators(floating: Set<ObjectIdentifier>) {
        guard hostedFloatingSeparators != floating else { return }
        hostedFloatingSeparators = floating
        let enumerator = controls.objectEnumerator()
        while let control = enumerator?.nextObject() as? RecyclingSlot {
            if let topic = control.owner as? ChatLoomHistoryTopicMount { topic.setHidden(hostedSeparatorIsHidden(topic.item)) }
            if let date = control.owner as? ChatLoomHistoryDateMount { date.setVisible(!hostedSeparatorIsHidden(date.item)) }
        }
    }

    func prewarmAfterOpen() {
        guard !isAttached, scrollElement != nil, prewarmedDate == nil,
              let date = lastList.lazy.compactMap({ $0 as? ChatLoomHistoryDateItem }).first else { return }
        let frame = CGRect(x: 0, y: 0, width: root.bounds.width, height: Self.height(date))
        prewarmedDate = ChatLoomHistoryDateMount(item: date, frame: frame, floating: true, list: self)
    }

    func mountFloatingDate(_ date: ChatLoomHistoryDateItem, frame: CGRect) -> ChatLoomHistoryDateMount? {
        guard let mount = prewarmedDate else {
            return ChatLoomHistoryDateMount(item: date, frame: frame, floating: true, list: self)
        }
        prewarmedDate = nil
        mount.view.frame = frame
        mount.update(item: date, visible: true)
        return mount
    }

    private func startPrefetching() {
        guard !prefetching else { return }
        prefetching = true
        root.renderMargins = (Self.createMarginOverride ?? ChatHistoryPublicationPolicy.createMargin, Self.keepMarginOverride ?? ChatHistoryPublicationPolicy.keepMargin)
    }

    @discardableResult
    func setInsets(top: CGFloat, bottom: CGFloat) -> Bool {
        guard insets.top != top || insets.bottom != bottom else { return false }
        insets = (top, bottom)
        root.setScrollInsets(top: top, bottom: bottom)
        return true
    }

    func rowView(for item: HostedRowItem) -> HostedRowView? {
        guard controls.count != 0 else { return nil }
        let key: Int
        if let index = item._index, lastList.indices.contains(index), index < order.count, lastList[index] === item {
            key = order[order.count - 1 - index]
        } else if let existing = keys[item.stableId] {
            key = existing
        } else {
            return nil
        }
        return controls.object(forKey: NSNumber(value: key))?.owner as? HostedRowView
    }

    var hasRowViews: Bool { controls.count != 0 }

    var visibleRowViews: [HostedRowView] {
        let liveCount = controls.count
        guard liveCount != 0 else { return [] }
        if liveCount * 4 < order.count {
            var pairs: [(position: Int, row: HostedRowView)] = []
            pairs.reserveCapacity(liveCount)
            let enumerator = controls.keyEnumerator()
            while let number = enumerator.nextObject() as? NSNumber {
                let key = number.intValue
                if let position = positions[key], let row = controls.object(forKey: number)?.owner as? HostedRowView, row.view.window != nil {
                    pairs.append((position, row))
                }
            }
            pairs.sort { $0.position > $1.position }
            return pairs.map(\.row)
        }
        var result: [HostedRowView] = []
        for key in order {
            if let row = controls.object(forKey: NSNumber(value: key))?.owner as? HostedRowView, row.view.window != nil {
                result.append(row)
            }
        }
        return result
    }
}

final class RecyclingSlot: LoomHostedControl {
    private let resolve: (CGSize, AnyObject?) -> LoomViewSlot?
    private let release: (AnyObject?) -> Bool
    private weak var element: Element?
    private var bounds: CGRect?
    private(set) var owner: AnyObject?
    var placement: ((AnyObject?, CGRect) -> CGRect)?

    init?(_ element: Element, resolve: @escaping (CGSize, AnyObject?) -> LoomViewSlot?, release: @escaping (AnyObject?) -> Bool) {
        guard let initial = resolve(element.frame.size, nil) else { return nil }
        self.element = element
        self.resolve = resolve
        self.release = release
        owner = initial.owner
        super.init(initial.view)
    }

    deinit { _ = release(owner) }

    override func frame(for rect: CGRect) -> CGRect {
        bounds = rect
        return placement?(owner, rect) ?? rect
    }

    override func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        self.element = element
        refresh()
    }

    func refresh() {
        if let next = resolve(element?.frame.size ?? bounds?.size ?? view.frame.size, owner) {
            if next.view !== view {
                next.view.frame = view.frame
                view.superview?.addSubview(next.view, positioned: .above, relativeTo: view)
                if !release(owner) { view.removeFromSuperview() }
                view = next.view
            }
            owner = next.owner
        }
        if let bounds, let placement {
            let frame = placement(owner, bounds)
            if view.frame != frame { view.frame = frame }
        }
    }
}
