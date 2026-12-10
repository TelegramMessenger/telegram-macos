import Cocoa
import ChatHistoryModel
import HostedRows
import TGUIKit
import LoomCore
import LoomUI
import TelegramContext
import TelegramCore
import TelegramTheme
import InputDataUI

final class ChatLoomHistoryList {
    private static let sourcePrefix = "chathistory:"

    static func key(_ source: String) -> Int? {
        guard source.hasPrefix(sourcePrefix) else { return nil }
        return Int(source.dropFirst(sourcePrefix.count))
    }

    private let root: LoomView
    #if DEBUG
    private var liveDocument: LoomScreenSource.DevelopmentObservation?
    #endif
    let drawnRows: ChatLoomDrawnRows?
    let interaction: ChatLoomDrawnRowInteraction?
    private var drawnTheme: (presentation: TelegramPresentationTheme, identity: Int, filterID: AnyHashable?)? {
        didSet { drawnAssistantTheme = nil }
    }
    private var drawnAssistantTheme: (presentation: TelegramPresentationTheme, identity: Int, filterID: AnyHashable?)??
    private var drawnAssistantReference: (presentation: TelegramPresentationTheme, identity: Int, filterID: AnyHashable?)? {
        if let drawnAssistantTheme { return drawnAssistantTheme }
        let value = drawnTheme.map { (presentation: $0.presentation.assistantChatPresentation(), identity: $0.identity, filterID: $0.filterID) }
        drawnAssistantTheme = .some(value)
        return value
    }
    static var themeContext: (TelegramPresentationTheme) -> LoomUIContext? = { InputDataUIHooks.shared.loomEnvironment($0)?.context }

    func drawnReference(for row: HostedRowItem?) -> (presentation: TelegramPresentationTheme, identity: Int, filterID: AnyHashable?)? {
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
    struct DrawnWidth: Equatable {
        let points: CGFloat
        let epoch: Int
        let isSettled: Bool
    }

    private struct DrawnPublication {
        let list: [HostedRowItem]
        let animated: Bool
        let width: DrawnWidth
        var measurement: Bool
        var selection: Bool
        var forced: Set<Int> = []
        var inserted: Set<AnyHashable> = []
        var morphing: Set<AnyHashable> = []
        var clearsSignalsOnly = false
    }

    private var insertSignalled: Set<Int> = []
    private var scheduledInsertClear = false

    private struct RowPositions {
        private var base = 0
        private var indices: [Int32] = []
        private var sparse: [Int: Int] = [:]

        init(_ keys: [Int] = []) {
            guard let lower = keys.min(), let upper = keys.max() else { return }
            if keys.count < Int32.max, upper - lower < keys.count * 2 + 64 {
                base = lower
                indices = [Int32](repeating: -1, count: upper - lower + 1)
                for (index, key) in keys.enumerated() {
                    indices[key - lower] = Int32(keys.count - 1 - index)
                }
            } else {
                sparse.reserveCapacity(keys.count)
                for (index, key) in keys.enumerated() {
                    sparse[key] = keys.count - 1 - index
                }
            }
        }

        subscript(key: Int) -> Int? {
            if indices.isEmpty { return sparse[key] }
            guard key >= base else { return nil }
            let index = key - base
            guard indices.indices.contains(index), indices[index] >= 0 else { return nil }
            return Int(indices[index])
        }
    }

    private(set) var publishingDrawnRows = false
    private var pendingDrawnPublication: DrawnPublication?
    private(set) var drawnWidth: DrawnWidth?
    private(set) var drawnPalette: Int?
    private var drawnSelection: Bool?
    private var drawnHostsAll: Bool?
    private var drawnGradientSize: NSSize?
    private var drawnCandidateKeys: Set<Int>?
    private(set) var lastDrawnRevision = 0
    private var drawnAvailability = 0
    private var scheduledCapacityRetry = false
    private var keys = ChatLoomHistoryStableMap<Int>()
    private var nextKey = 0
    private var positions = RowPositions()
    private(set) var order: [Int] = []
    private var rows: [Value] = []

    private static func identical(_ a: Value, _ b: Value) -> Bool {
        withUnsafeBytes(of: a) { pa in withUnsafeBytes(of: b) { pb in memcmp(pa.baseAddress!, pb.baseAddress!, MemoryLayout<Value>.size) == 0 } }
    }
    private let controls = NSMapTable<NSNumber, ChatLoomHistoryListRowControl>.strongToWeakObjects()
    private var pool: [ObjectIdentifier: [HostedRowView]] = [:]

    init?(context: any AccountContextProtocol, environment: LoomUIEnvironment? = nil, frame: NSRect = NSMakeRect(0, 0, 100, 100), bubbleShape: ChatLoomBubbleShape? = nil, textOffset: CGFloat = 0, drawnOptions: ChatLoomDrawnRows.Options = .init()) {
        #if DEBUG
        guard let environment = environment ?? (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let source = LoomScreenSource.bundled(id: bubbleShape == nil ? "chat.history.list" : "chat.history.list.drawn", bundle: .module)
        let document: Document
        do {
            document = try source.developmentDocument()
        } catch {
            NSLog("Loom screen %@ failed to load: %@", source.id ?? "", String(describing: error))
            return nil
        }
        #else
        guard let environment = environment ?? (context as? LoomUIContextProviding)?.loomUI,
              let document = bubbleShape == nil ? Self.document : Self.drawnDocument else { return nil }
        #endif
        var base = environment.tracksTheme ? environment.refreshTheme() : environment.context
        let drawnRows = bubbleShape.map { ChatLoomDrawnRows(textOffset: textOffset, shape: $0, options: drawnOptions) }
        self.drawnRows = drawnRows
        self.drawnTheme = bubbleShape.map { _ in (theme, base.theme.identity, base.theme.hostTextContentFilter?.id) }
        self.interaction = bubbleShape == nil ? nil : ChatLoomDrawnRowInteraction()
        if let drawnRows {
            base.libraries = base.libraries.merged(with: drawnRows.libraries())
            Self.chainImages(&base, owner: drawnRows)
        }
        let bounds = frame.width >= 1 && frame.height >= 1 ? NSRect(origin: .zero, size: frame.size) : NSMakeRect(0, 0, 100, 100)
        let root: LoomView = LoomView(document: document, context: base, initialState: ["rows": .list([])], frame: bounds, trust: .app, startsSources: false, rendersInitially: false, hostTextRegistry: drawnRows?.registry)
        self.root = root
        self.isAttached = false
        root.adoptBacking(of: NSApp.keyWindow ?? NSApp.mainWindow)
        root.media = { [weak self] element, _ in self?.mediaControl(element) }
        root.structuralAnimation = document.meta["structuralAnimation"]?.asDouble ?? 0.2
        root.suppressesRowMotion = ChatHistoryPositionBridge.isEnabled
        root.backgroundToken = document.meta["background"]?.asString ?? "clear"
        root.acceptsFocus = false
        root.hostedViewsFollowScroll = true
        root.aboveNativesInScrolls = drawnRows != nil
        root.updatesNativeContentOnScroll = drawnRows == nil
        root.prewarmsListText = drawnRows == nil
        root.shouldScroll = { [weak root] _ in
            !((root?.window as? Window)?.inLiveSwiping ?? false)
        }
        root.onScroll = { [weak self] scroll in self?.rootScrolled(scroll) }
        let margin = Self.lazyMarginOverride ?? (drawnRows == nil ? 1 : 0.125)
        root.lazyMargin = margin
        if drawnRows != nil { root.lazyViewportPadding = margin }
        root.lazyKeep = Self.lazyKeepOverride ?? (drawnRows == nil ? 2 : 1)
        root.renderMargins = (0, 0)
        root.mediaFollowsScroll = ChatLoomHistoryList.mediaFollowsScroll
        root.liftsContentOverMedia = true
        root.retainsFollowedMedia = ChatLoomHistoryList.mediaFollowsScroll && ChatLoomHistoryList.retainsRecycled
        root.retainsFollowedMediaControl = { $0 is ChatLoomHistoryListRowControl }
        if let drawnRows {
            guard bindDrawnRows(to: root, owner: drawnRows) else { return nil }
            bound = true
            installDrawn(drawnRows, context: context)
            root.startSources()
        } else if ChatLoomHistoryList.hintsHeights {
            root.runtime.rowHeightHint = { _, item in Self.hintHeight(item) }
        }
        #if DEBUG
        liveDocument = source.observeDevelopment { [weak self] document in
            guard let self, self.root.runtime.document != document else { return }
            self.root.structuralAnimation = document.meta["structuralAnimation"]?.asDouble ?? 0.2
            self.root.suppressesRowMotion = ChatHistoryPositionBridge.isEnabled
            self.root.backgroundToken = document.meta["background"]?.asString ?? "clear"
            self.root.reload(context: base, document: document) { view in
                if let drawnRows = self.drawnRows {
                    _ = self.bindDrawnRows(to: view, owner: drawnRows)
                } else if Self.hintsHeights {
                    view.runtime.rowHeightHint = { _, item in Self.hintHeight(item) }
                }
            }
        }
        #endif
    }

    private static func chainImages(_ context: inout LoomUIContext, owner: ChatLoomDrawnRows) {
        let images = owner.images
        let fallback = context.theme.images
        context.theme.images = { [weak images] name in images?.image(name) ?? ChatLoomDrawnGeneratedImages.image(name) ?? fallback?(name) }
    }

    func updateTheme(_ presentation: TelegramPresentationTheme) {
        guard let owner = drawnRows, let current = drawnTheme, current.presentation !== presentation,
              var context = Self.themeContext(presentation) else { return }
        Self.chainImages(&context, owner: owner)
        drawnTheme = (presentation, context.theme.identity, context.theme.hostTextContentFilter?.id)
        root.update(theme: context)
        republish(forced: [])
    }

    init(attaching root: LoomView, presentation: TelegramPresentationTheme, owner drawnRows: ChatLoomDrawnRows, context: (any AccountContextProtocol)?) {
        self.root = root
        self.isAttached = true
        self.drawnRows = drawnRows
        self.interaction = ChatLoomDrawnRowInteraction()
        self.drawnTheme = (presentation, root.theme.identity, root.theme.hostTextContentFilter?.id)
        chainAttachedImages()
        installDrawn(drawnRows, context: context)
    }

    deinit {
        if let scrollObserver { root.removeScrollObserver(scrollObserver) }
        if let stripObserver { root.removeScrollObserver(stripObserver) }
    }

    private var bound = false
    private let isAttached: Bool
    private var scrollObserver: Int?
    private var stripObserver: Int?
    private var itemRowState: [Int: [String: Value]] = [:]
    private var stripRowState: [Int: [String: Value]] = [:]
    private var scheduledRowState = false
    private var attachedImagesIdentity: Int?

    var isBound: Bool { bound }

    func bindAttached() -> Bool {
        if bound { return true }
        guard let owner = drawnRows, bindDrawnRows(to: root, owner: owner) else { return false }
        bound = true
        return true
    }

    func chainAttachedImages() {
        guard let owner = drawnRows, attachedImagesIdentity != root.theme.identity else { return }
        let images = owner.images
        var theme = root.theme
        let fallback = theme.images
        theme.images = { [weak images] name in images?.image(name) ?? ChatLoomDrawnGeneratedImages.image(name) ?? fallback?(name) }
        root.replaceTheme(theme)
        attachedImagesIdentity = root.theme.identity
    }

    private func installDrawn(_ drawnRows: ChatLoomDrawnRows, context: (any AccountContextProtocol)?) {
        if isAttached {
            scrollObserver = root.addScrollObserver { [weak self] scroll in self?.rootScrolled(scroll) }
        }
        stripObserver = root.addScrollObserver(strips: true) { [weak self] scroll in
            if scroll.kind == .hscroll { self?.stripScrolled(scroll) }
        }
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

    private(set) var pendingInvalidations = Set<Int>()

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
        guard let key = ChatLoomHistoryList.key(element.style.image), let control = ChatLoomHistoryListRowControl(host: self, key: key, size: element.frame.size) else { return nil }
        controls.setObject(control, forKey: NSNumber(value: key))
        return control
    }

    private func rootScrolled(_ scroll: Element) {
        if opened, !isAttached { startPrefetching() }
        interaction?.removeTooltip()
        interaction?.cancelLongHover()
        interaction?.native?.historyScrolled()
        drawnRows?.pointerMoved()
        flushPendingInvalidations()
        ChatLoomDrawnCardMediaControl.refreshPlayback()
        onScroll?()
    }

    private func bindDrawnRows(to view: LoomView, owner: ChatLoomDrawnRows) -> Bool {
        view.runtime.rowHeightHint = { _, item in Self.drawnHintHeight(item) }
        let lists = view.runtime.lazyForEaches
        guard lists.count == 1, let list = lists.first else { return false }
        return view.bindLazyRowResources(to: list, prepare: { [weak self] lifetime, value in
            guard let self, let row = Self.drawnRow(value), lifetime.key == .int(row.key),
                  let palette = self.drawnPalette else { return }
            let item = self.item(for: row.key)
            owner.begin(lifetime, key: row.key, revision: row.revision, palette: palette,
                        candidate: self.drawnCandidate(for: row.key, item: item))
        }, retire: { [weak self] lifetime in
            owner.end(lifetime)
            if case let .int(key) = lifetime.key { self?.forgetStrips(key) }
        })
    }

    #if !DEBUG
    private static let document = loadDocument("chat.history.list")

    private static let drawnDocument = loadDocument("chat.history.list.drawn")

    private static func loadDocument(_ id: String) -> Document? {
        do {
            return try LoomScreenSource.bundled(id: id, bundle: .module).bundledDocument()
        } catch {
            NSLog("Loom screen %@ failed to load: %@", id, String(describing: error))
            return nil
        }
    }

    #endif

    static func hintHeight(_ item: Value) -> CGFloat? {
        guard case let .record(record) = item, record.shape === rowShape, case let .double(height) = record.values[0] else { return nil }
        return CGFloat(height)
    }

    static func drawnHintHeight(_ item: Value) -> CGFloat? {
        if case let .int(packed) = item, packed >= packedKeyUnit {
            return CGFloat(packed / packedKeyUnit)
        }
        guard case let .record(record) = item, record.shape === drawnRowShape || record.shape === drawnSpacerShape,
              case let .double(height) = record.values[0] else { return nil }
        return CGFloat(height)
    }

    static func drawnRow(_ item: Value) -> (height: CGFloat, key: Int, revision: Int)? {
        guard let height = drawnHintHeight(item) else { return nil }
        if case let .int(packed) = item {
            return (height, packed % packedKeyUnit, 0)
        }
        guard case let .record(record) = item,
              record.shape === drawnRowShape,
              case let .int(key) = record.values[2], case let .int(revision) = record.values[3] else { return nil }
        return (height, key, revision)
    }

    static func drawnInsert(_ item: Value) -> Int {
        guard case let .record(record) = item, record.shape === drawnRowShape, case let .int(insert) = record.values[1] else { return 0 }
        return insert
    }

    static func drawnMorphs(_ item: Value) -> Bool {
        guard case let .record(record) = item, record.shape === drawnRowShape, case .record = record.values[4] else { return false }
        return true
    }

    static let drawnMorph: Value = .record(LoomRecord(["duration": .double(ChatLoomHistoryModel.duration), "curve": .string("easeOut")]))

    private static func drawnRow(height: CGFloat, key: Int, revision: Int, insert: Int = 0, morph: Bool = false) -> Value {
        .record(LoomRecord(shape: drawnRowShape, values: [.double(Double(height)), .int(insert), .int(key), .int(revision), morph ? drawnMorph : .null]))
    }

    private static let packedKeyUnit = 1 << 32
    private static let drawnSpacerShape = LoomShape.of(sorted: ["h", "k", "spacer"])

    private static func drawnHostedRow(height: CGFloat, key: Int, revision: Int) -> Value {
        guard key > 0, key < packedKeyUnit, let points = Int(exactly: height),
              points > 0, points < (1 << 21) else {
            return drawnRow(height: height, key: key, revision: revision)
        }
        return .int(points * packedKeyUnit + key)
    }

    private static let lazyMarginOverride = env("TG_CHAT_HISTORY_LAZY_MARGIN")
    private static let lazyKeepOverride = env("TG_CHAT_HISTORY_LAZY_KEEP")
    static let renderMargins: (create: CGFloat, keep: CGFloat) = (env("TG_CHAT_HISTORY_CREATE") ?? 0, env("TG_CHAT_HISTORY_KEEP") ?? 240)
    static let mediaFollowsScroll = ProcessInfo.processInfo.environment["TG_CHAT_HISTORY_FOLLOW"] != "0"
    static let retainsRecycled = ProcessInfo.processInfo.environment["TG_CHAT_HISTORY_RETAIN"] != "0"
    static let rowShape = LoomShape.of(sorted: ["h", "k"])
    static let drawnRowShape = LoomShape.of(sorted: ["h", "ins", "k", "r", "upd"])
    private static func isUnsupportedWarning(_ item: HostedRowItem?) -> Bool {
        item is ChatCompactUnsupportedItem
    }

    static func isCompactMessageRow(_ item: HostedRowItem?) -> Bool {
        item is ChatCompactTextItem || item is ChatCompactCardItem || item is ChatCompactAttachmentItem
            || item is ChatCompactMediaHostedRow || item is ChatCompactStickerLocationRow || item is ChatCompactServiceCardItem
            || item is ChatCompactUnsupportedItem
    }

    #if DEBUG || LOOM_BENCH
    private(set) var compactHostedViews = 0

    fileprivate func noteHostedView(_ item: HostedRowItem) {
        if Self.isCompactMessageRow(item) { compactHostedViews += 1 }
    }
    #endif

    static let hintsHeights = ProcessInfo.processInfo.environment["TG_CHAT_HISTORY_HINT"] != "0"

    private static func env(_ name: String) -> CGFloat? {
        ProcessInfo.processInfo.environment[name].flatMap { Double($0) }.map { CGFloat($0) }
    }

    var view: NSView { root }
    var loomView: LoomView? { root }
    var scrollElement: Element? { root.firstScroll() }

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

    func dequeue(_ cls: HostedRowView.Type, size: NSSize) -> HostedRowView {
        let id = ObjectIdentifier(cls)
        if let view = pool[id]?.popLast() {
            view.setFrameSize(size)
            view.isHidden = false
            return view
        }
        return cls.init(frame: size.bounds)
    }

    func enqueue(_ view: HostedRowView) {
        let id = ObjectIdentifier(type(of: view))
        if (pool[id]?.count ?? 0) < (drawnRows == nil ? 8 : 4) {
            if !ChatLoomHistoryList.retainsRecycled || !view.isHidden {
                view.removeFromSuperview()
            }
            pool[id, default: []].append(view)
        } else {
            view.removeFromSuperview()
        }
    }

    static func height(_ item: HostedRowItem) -> CGFloat {
        let h = item.height
        if h.isNaN || h.isInfinite { return 1 }
        return max(ceil(h), 1)
    }

    private var lastList: [HostedRowItem] = []
    private let refusals = ChatLoomRefusedRows()
    private var scheduledRefusalRepublish = false
    var presentedItems: [HostedRowItem] { lastList }
    private var scheduledCompactHeights = false
    private var unsupportedWarning = ChatUnsupportedWarningLoomLibrary()
    var stickRowsStartHidden = false

    #if LOOM_BENCH
    private(set) var benchmarkRuntimeRevision = 0
    var benchmarkRuntimeRowCount: Int { root.runtime.value(of: "rows")?.asList?.count ?? 0 }
    var benchmarkRealizedRowCount: Int { root.runtime.lazyForEaches.first?.children.count ?? 0 }
    var benchmarkPresentationPending: Bool {
        scheduledCompactHeights || pendingDrawnPublication != nil || root.hasPendingUpdate
    }

    func benchmarkInteractionCheck() -> ChatHistoryBenchmarkInteraction {
        var result = ChatHistoryBenchmarkInteraction()
        guard let owner = drawnRows else { return result }
        for key in owner.realizedKeys {
            guard let item = item(for: key) as? ChatHistoryMessageRow, let registration = owner.registration(for: key),
                  let content = drawnContent(item, registration: registration, key: key) else { continue }
            result.drawnRows += 1
            for hover in content.texts {
                let string = hover.layout.attributedString
                var ranges: [NSRange] = []
                string.enumerateAttribute(.link, in: NSRange(location: 0, length: string.length), options: []) { value, range, _ in
                    if value != nil, range.length > 0 { ranges.append(range) }
                }
                for range in ranges {
                    result.linkRows += 1
                    var clickPoint: CGPoint?
                    let size = hover.layout.layoutSize
                    var y: CGFloat = 1
                    while y < size.height, clickPoint == nil {
                        var x: CGFloat = 1
                        while x < size.width, clickPoint == nil {
                            let point = CGPoint(x: hover.frame.minX + x, y: hover.frame.minY + y)
                            if let link = ChatLoomDrawnRowInteraction.link(at: point, over: content.texts), link.layout === hover.layout,
                               NSIntersectionRange(link.range, range).length > 0 {
                                clickPoint = point
                            }
                            x += 2
                        }
                        y += 2
                    }
                    let label = (string.string as NSString).substring(with: range)
                    guard let point = clickPoint else {
                        result.failedLinks.append(label)
                        continue
                    }
                    result.linkHits += 1
                    result.linkClicks += 1
                    if benchmarkClickLink(key: key, at: point) {
                        result.linkOpens += 1
                    } else {
                        result.failedLinks.append(label)
                    }
                }
            }
            for hover in content.selectables {
                result.selectableTexts += 1
                let size = hover.layout.layoutSize
                hover.layout.selectAll(at: NSPoint(x: size.width / 2, y: size.height / 2))
                if hover.layout.selectedRange.range.location != NSNotFound && hover.layout.selectedRange.range.length > 0 {
                    result.selectedTexts += 1
                }
                hover.layout.clearSelect()
            }
        }
        return result
    }

    func benchmarkDrawnState(_ item: HostedRowItem) -> String {
        guard let key = keys[item.stableId] else { return "no-key" }
        let held = interaction?.flightHosts[key] ?? 0
        let value = positions[key].map { rows[rows.count - 1 - $0] }
        var spacer = false
        if let value, case let .record(record) = value { spacer = record.shape === Self.drawnSpacerShape }
        let row = item as? ChatHistoryMessageRow
        let content = row.flatMap { row in drawnRows?.registration(for: key).flatMap { drawnContent(row, registration: $0, key: key) } }
        return "key=\(key) held=\(held) spacer=\(spacer) registered=\(drawnRows?.registration(for: key) != nil) texts=\(content?.texts.count ?? -1) realized=\(realizedRowElement(key: key) != nil)"
    }

    func benchmarkReactionChips(_ item: HostedRowItem) -> (view: ObjectIdentifier, frames: [CGRect])? {
        guard let key = keys[item.stableId], let row = realizedRowElement(key: key),
              let layout = ChatLoomDrawnReactions.layout(item), !layout.reactions.isEmpty else { return nil }
        return (ObjectIdentifier(row), layout.reactions.map(\.rect))
    }

    func benchmarkPresentedFrame(_ item: HostedRowItem) -> CGRect? {
        guard let view = loomView, let root = view.layer, let key = drawnKey(for: item), let element = realizedRowElement(key: key) else { return nil }
        if let rowView = rowView(for: item), rowView.item === item, rowView.superview != nil, let layer = rowView.layer,
           let presented = layer.presentation(), let rootPresented = root.presentation() {
            return presented.convert(presented.bounds, to: rootPresented)
        }
        guard var frame = ChatLoomHistoryRowMotion.drawnTarget(of: element, view: view, root: root, presented: true)?.frame else { return nil }
        if element.renderObject as? CALayer == nil {
            frame.origin.y += benchmarkScrollResidual
        }
        return frame
    }

    func benchmarkRowLayers(_ item: HostedRowItem) -> [CALayer]? {
        guard let key = drawnKey(for: item), let element = realizedRowElement(key: key) else { return nil }
        return ChatLoomHistoryRowMotion.renderLayers(in: element)
    }

    #if LOOM_BENCH
    func benchmarkMediaImages(_ item: HostedRowItem) -> ChatHistoryBenchmarkMediaRow? {
        guard let key = keys[item.stableId], let row = realizedRowElement(key: key) else { return nil }
        var images: [ChatHistoryBenchmarkMediaRow.Image] = []
        row.forEachDescendant { element in
            let name = element.style.image
            guard element.kind == .image, name.hasPrefix(ChatLoomVisualStore.prefix) || name.hasPrefix(ChatLoomDrawnAudioLive.prefix + "thumb:") else { return }
            let layer = element.renderObject as? CALayer
            images.append(.init(name: name, layer: layer, filled: layer?.contents != nil, animated: layer?.animationKeys()?.isEmpty == false))
        }
        return ChatHistoryBenchmarkMediaRow(row: row, rowLayer: row.renderObject as? CALayer, images: images)
    }

    func benchmarkStatusImages(_ item: HostedRowItem) -> ChatHistoryBenchmarkMediaRow? {
        guard let key = keys[item.stableId], let row = realizedRowElement(key: key) else { return nil }
        var images: [ChatHistoryBenchmarkMediaRow.Image] = []
        row.forEachDescendant { element in
            let name = element.style.image
            guard element.kind == .image, name.hasPrefix("chatbubble.") else { return }
            let layer = element.renderObject as? CALayer
            images.append(.init(name: name, layer: layer, filled: layer?.contents != nil, animated: layer?.animationKeys()?.isEmpty == false))
        }
        return ChatHistoryBenchmarkMediaRow(row: row, rowLayer: row.renderObject as? CALayer, images: images)
    }
    #endif

    var benchmarkScrollState: String {
        guard let view = loomView, let scroll = scrollElement, let content = view.scrollContentLayers(of: scroll).first else { return "-" }
        return String(format: "m%.0f/c%.0f/p%.0f/a%d", scroll.scrollOffset.y, -content.position.y, -(content.presentation()?.position.y ?? content.position.y), content.animationKeys()?.count ?? 0)
    }

    var benchmarkScrollResidual: CGFloat {
        guard let view = loomView, let scroll = scrollElement else { return 0 }
        return scroll.scrollOffset.y - view.visualScrollOffset(of: scroll).y
    }

    func benchmarkClickLink(key: Int, at point: CGPoint) -> Bool {
        guard let window = root.window, let target = drawnTarget(key: key),
              let text = target.texts.first(where: { $0.frame.contains(point) }) else { return false }
        let interactions = text.layout.interactions
        let previous = interactions.processURL
        var opened = false
        interactions.processURL = { _ in opened = true }
        defer { interactions.processURL = previous }
        let location = root.convert(CGPoint(x: point.x + target.row.minX + target.dx, y: point.y + target.row.minY), to: nil)
        for type in [NSEvent.EventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) else { return false }
            window.sendEvent(event)
            if type == .mouseMoved {
                for _ in 0 ..< 30 { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
            }
        }
        for _ in 0 ..< 5 { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        return opened
    }

    func benchmarkRuntimeMatches(_ model: ChatLoomHistoryModel) -> Bool {
        guard let runtimeRows = root.runtime.value(of: "rows")?.asList,
              runtimeRows == rows, runtimeRows.count == model.count, lastList.count == model.count else { return false }
        return lastList.indices.allSatisfy { lastList[$0] === model.item(at: $0) }
    }
    #endif

    private func rowHeight(_ item: HostedRowItem) -> CGFloat {
        return ChatLoomHistoryList.height(item)
    }

    private func unchanged(_ list: [HostedRowItem]) -> Bool {
        guard list.count == lastList.count, list.count == order.count else { return false }
        let count = list.count
        for index in 0 ..< count where list[index] !== lastList[index] { return false }
        for index in 0 ..< count {
            let value = rows[count - 1 - index]
            guard (drawnRows == nil ? Self.hintHeight(value) : Self.drawnHintHeight(value)) == rowHeight(list[index]) else { return false }
        }
        return true
    }

    private func rowKey(for item: HostedRowItem, at index: Int) -> Int {
        if index < lastList.count, lastList[index] === item { return order[order.count - 1 - index] }
        return key(for: item)
    }

    static func refusalFallback(for item: HostedRowItem, size: NSSize) -> HostedRowItem? {
        guard let row = item as? ChatHistoryMessageRow else { return nil }
        return ChatHistoryContentFallbackItem.make(size, entry: row.entry, interaction: row.chatInteraction, presentation: row.presentation,
                                                   channelCommentButton: row.historyChannelCommentButton, lastResort: true)
    }

    private func refusalContext(_ width: DrawnWidth?) -> (width: CGFloat, palette: Int) {
        (width?.points ?? pendingDrawnPublication?.width.points ?? drawnWidth?.points ?? root.bounds.width, root.theme.identity)
    }

    private func withRefusalFallbacks(_ list: [HostedRowItem], width drawn: DrawnWidth?) -> [HostedRowItem] {
        let context = refusalContext(drawn)
        return refusals.resolve(list, width: context.width, palette: context.palette, isCompact: Self.isCompactMessageRow,
                                fallback: { Self.refusalFallback(for: $0, size: NSSize(width: context.width, height: 0)) })
    }

    private func refused(_ item: HostedRowItem) -> ChatLoomDrawnRows.Candidate {
        let context = refusalContext(nil)
        guard context.width.isFinite, context.width > 0, item.oldWidth == context.width, drawnWidth?.isSettled != false else { return .hosted }
        if refusals.record(item, width: context.width, palette: context.palette), !scheduledRefusalRepublish {
            scheduledRefusalRepublish = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduledRefusalRepublish = false
                self.set(newestFirst: self.lastList, animated: false)
            }
        }
        return .hosted
    }

    func set(newestFirst source: [HostedRowItem], animated: Bool, drawnWidth: DrawnWidth? = nil, measurement: Bool = false, selection: Bool = false, inserted: Set<AnyHashable> = [], morphing: Set<AnyHashable> = []) {
        let list = withRefusalFallbacks(source, width: drawnWidth)
        #if DEBUG || LOOM_BENCH
        ChatHistoryUpdateProbe.add(.listSets)
        #endif
        if let drawnRows {
            let width = drawnWidth ?? pendingDrawnPublication?.width ?? self.drawnWidth
                ?? DrawnWidth(points: root.bounds.width, epoch: 0, isSettled: true)
            var forced = pendingDrawnPublication?.forced ?? []
            if let key = focusTarget(in: list) { forced.insert(key) }
            pendingDrawnPublication = DrawnPublication(list: list, animated: animated, width: width,
                                                      measurement: measurement || pendingDrawnPublication?.measurement == true,
                                                      selection: selection || pendingDrawnPublication?.selection == true,
                                                      forced: forced,
                                                      inserted: inserted.union(pendingDrawnPublication?.inserted ?? []),
                                                      morphing: morphing.union(pendingDrawnPublication?.morphing ?? []))
            drainDrawnPublications(drawnRows)
            return
        }
        if unchanged(list) { return }
        var rows: [Value] = []
        #if LOOM_BENCH
        ChatHistoryUpdateProbe.add(.publicationRows, list.count)
        #endif
        rows.reserveCapacity(list.count)
        var order: [Int] = []
        order.reserveCapacity(list.count)
        var changed: [Int] = []
        for index in list.indices.reversed() {
            let item = list[index]
            let key = rowKey(for: item, at: index)
            let previousIndex = self.positions[key]
            if let previousIndex, lastList[previousIndex] !== item { changed.append(key) }
            order.append(key)
            let height = rowHeight(item)
            let cached = previousIndex.map { self.rows[self.rows.count - 1 - $0] }
            if let cached, Self.hintHeight(cached) == height {
                rows.append(cached)
            } else {
                rows.append(.record(LoomRecord(shape: Self.rowShape, values: [.double(Double(height)), .int(key)])))
            }
        }
        let sameOrder = order == self.order
        let updates = adopt(list, rows: rows, order: order, sameOrder: sameOrder, positions: sameOrder ? positions : RowPositions(order))
        publish(rows: rows, animated: animated, updates: updates, changed: changed, list: list)
    }

    private func drainDrawnPublications(_ owner: ChatLoomDrawnRows) {
        guard !publishingDrawnRows else { return }
        publishingDrawnRows = true
        defer { publishingDrawnRows = false }
        while let publication = pendingDrawnPublication {
            pendingDrawnPublication = nil
            publishDrawn(publication, owner: owner)
        }
    }

    private func scheduleDrawnCapacityRetry() {
        guard !scheduledCapacityRetry else { return }
        scheduledCapacityRetry = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduledCapacityRetry = false
            guard let owner = self.drawnRows, owner.availability != self.drawnAvailability,
                  !owner.capacityRejectedKeys.isEmpty else { return }
            self.set(newestFirst: self.lastList, animated: false)
        }
    }

    private func drawnCandidate(for key: Int, item: HostedRowItem?) -> ChatLoomDrawnRows.Candidate {
        if let item = item as? ChatLoomHistoryUserInfoItem, let width = drawnWidth {
            return .service(ChatLoomDrawnService.userInfo(item, width: width.points, height: Self.height(item)))
        }
        if let item = item as? ChatLoomHistoryHeaderItem, let width = drawnWidth {
            return .service(ChatLoomDrawnService.header(item, width: width.points, height: Self.height(item)))
        }
        if let item = item as? ChatLoomUnreadRowItem, let width = drawnWidth {
            return ChatLoomDrawnService.unread(item, width: width.points, height: Self.height(item)).map { .service($0) } ?? .hosted
        }
        if let item = item as? ChatLoomHistorySeparatorItem, let owner = drawnRows, let width = drawnWidth {
            let hidden = ChatLoomDrawnService.state(for: owner).floating.contains(ObjectIdentifier(item))
            if let date = item as? ChatLoomHistoryDateItem {
                let counter = owner.actionsState.dates.preparedCount(for: key, item: date, width: width.points)
                return ChatLoomDrawnService.date(date, width: width.points, height: Self.height(date), hidden: hidden, counter: counter).map { .service($0) } ?? .hosted
            }
            if let topic = item as? ChatLoomHistoryTopicItem {
                return .service(ChatLoomDrawnService.topic(topic, width: width.points, height: Self.height(topic), hidden: hidden))
            }
        }
        if let warning = item as? ChatCompactUnsupportedItem {
            let width = drawnWidth?.points ?? root.bounds.width
            if warning.oldWidth != width { measureCompact(warning, width: width) }
            let scale = root.window?.backingScaleFactor ?? warning.presentation.scaleFactor
            return unsupportedWarning.artwork(warning, palette: root.theme.identity, scale: scale).map { .unsupportedWarning($0) } ?? refused(warning)
        }
        if let fallback = item as? ChatHistoryContentFallbackItem, drawnRows?.families.contains(.service) == true {
            let width = drawnWidth?.points ?? root.bounds.width
            if fallback.oldWidth != width { measureCompact(fallback, width: width) }
            return .service(fallback.drawn())
        }
        if let item, Self.isCompactMessageRow(item) {
            return compactCandidate(for: key, item: item)
        }
        if interaction?.flightHosts[key] != nil { return .hosted }
        let reference = drawnReference(for: item)
        let eligible = drawnCandidateKeys?.contains(key) != false
        let promoted = interaction?.hosts(key) == true
        if let service = ChatLoomDrawnService.candidate(item, key: key, owner: drawnRows, host: self, width: drawnWidth, theme: reference, palette: drawnPalette, eligible: eligible, promoted: promoted) { return service }
        if let card = ChatLoomDrawnCard.candidate(item, key: key, list: self, owner: drawnRows, width: drawnWidth, theme: reference, palette: drawnPalette, eligible: eligible, promoted: promoted) { return card }
        return .hosted
    }

    private func compactCandidate(for key: Int, item: HostedRowItem) -> ChatLoomDrawnRows.Candidate {
        guard let owner = drawnRows else { return .hosted }
        let width = drawnWidth?.points ?? root.bounds.width
        if item.oldWidth != width { measureCompact(item, width: width) }
        switch item {
        case let text as ChatCompactTextItem:
            let layoutStarted = ChatHistoryTrace.enabled ? CACurrentMediaTime() : 0
            let prepared = text.textRowLayout(width: width, textOffset: owner.textOffset)
            if ChatHistoryTrace.enabled {
                ChatHistoryTrace.log("textRowLayout \(text.message.map { "\($0.id.peerId.toInt64()):\($0.id.id)" } ?? "-") chars \(text.text.length) \(String(format: "%.2f", (CACurrentMediaTime() - layoutStarted) * 1000)) ms")
            }
            guard let layout = prepared else { return .hosted }
            if layout.hidesBody {
                ChatCompactThinkingLine.observe(text, key: key, owner: owner, list: self)
            }
            return .bubble(ChatLoomTextBubble.make(layout))
        case let card as ChatCompactCardItem:
            return card.drawnBubble(width: width, textOffset: owner.textOffset,
                                    backingScale: root.window?.backingScaleFactor ?? card.presentation.scaleFactor).map { .bubble($0) } ?? refused(item)
        case let attachment as ChatCompactAttachmentItem:
            return ChatLoomDrawnAudio.make(attachment, width: width, textOffset: owner.textOffset, live: ChatLoomDrawnAudioLive.live(for: owner)).map { .audio($0) } ?? refused(item)
        case let sticker as ChatCompactStickerItem:
            return .sticker(sticker.drawnSticker(textOffset: owner.textOffset))
        case let service as ChatCompactServiceCardItem:
            return service.drawnCard(width: width).map { .card($0) } ?? refused(item)
        case let location as ChatCompactLocationItem:
            return ChatLoomVisualBubble.makeLocation(location, key: key, store: owner.visual).map { .visual($0) } ?? refused(item)
        case let media as ChatCompactMediaHostedRow:
            if media is ChatCompactMediaAudioItem || media is ChatCompactGroupedAudioItem {
                return media.audioRow(width: width, live: ChatLoomDrawnAudioLive.live(for: owner)).map { .audio($0) } ?? refused(item)
            }
            return ChatLoomVisualBubble.makeCompact(media, key: key, store: owner.visual, textOffset: owner.textOffset).map { .visual($0) } ?? refused(item)
        default:
            return .hosted
        }
    }

    private func measureCompact(_ item: HostedRowItem, width: CGFloat) {
        #if DEBUG || LOOM_BENCH
        ChatHistoryUpdateProbe.add(.rowsMeasured)
        #endif
        let height = Self.height(item)
        _ = item.makeSize(width, oldWidth: item.oldWidth)
        guard Self.height(item) != height, !scheduledCompactHeights else { return }
        scheduledCompactHeights = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduledCompactHeights = false
            #if LOOM_BENCH
            ChatHistoryUpdateProbe.add(.heightFlushes)
            let interval = ChatHistoryUpdateProbe.begin()
            defer { ChatHistoryUpdateProbe.endHeightFlush(interval) }
            #endif
            if self.republishMeasured?() == true {
                return
            }
            self.set(newestFirst: self.lastList, animated: false)
        }
    }

    var republishMeasured: (() -> Bool)?

    private struct SparsePublication {
        let head: Int
        let shift: Int
        let positions: [Int]
    }

    private var playbackRefreshScheduled = false

    private func scheduleMediaPlaybackRefresh() {
        guard !playbackRefreshScheduled else { return }
        playbackRefreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.playbackRefreshScheduled = false
            ChatLoomDrawnCardMediaControl.refreshPlayback()
        }
    }

    private func publishDrawn(_ publication: DrawnPublication, owner: ChatLoomDrawnRows) {
        scheduleMediaPlaybackRefresh()
        let list = publication.list
        let width = publication.width
        let palette = root.theme.identity
        let hostsAll = interaction?.hostsAllRows ?? false
        let gradientSize = list.lazy.compactMap { $0 as? ChatHistoryMessageRow }.first?.chatInteraction.getGradientOffsetRect().size
        let contextChanged = drawnWidth?.epoch != width.epoch || drawnWidth?.points != width.points || drawnPalette != palette
            || drawnHostsAll != hostsAll || (gradientSize != nil && drawnGradientSize != gradientSize)
        let selecting = (list.isEmpty || publication.selection || drawnSelection == nil)
            ? list.lazy.compactMap { $0 as? ChatHistoryMessageRow }.first.map { $0.chatInteraction.presentation.selectionState != nil }
            : drawnSelection
        let selectionChanged = drawnSelection != selecting
        let wasSelecting = drawnSelection == true
        drawnSelection = selecting
        drawnHostsAll = hostsAll
        if let gradientSize { drawnGradientSize = gradientSize }
        let forced = publication.forced
        let measurement = publication.measurement || (drawnWidth?.isSettled == false && width.isSettled)
        let stale = measurement && width.isSettled ? owner.staleKeys : []
        let retry = drawnAvailability != owner.availability ? owner.capacityRejectedKeys : []
        drawnAvailability = owner.availability
        drawnWidth = width
        drawnPalette = palette
        #if DEBUG || LOOM_BENCH
        if ChatHistoryTrace.enabled {
            ChatHistoryTrace.log("loom.publish rows=\(list.count) unchanged=\(unchanged(list)) context=\(contextChanged) forced=\(forced.count) stale=\(stale.count) retry=\(retry.count) inserted=\(publication.inserted.count) morphing=\(publication.morphing.count) measurement=\(publication.measurement)")
        }
        #endif
        guard contextChanged || selectionChanged || !forced.isEmpty || !stale.isEmpty || !retry.isEmpty || !insertSignalled.isEmpty || !publication.inserted.isEmpty || !publication.morphing.isEmpty || !unchanged(list) else { return }
        if wasSelecting, selecting != true { holdSelectionExit(owner) }
        if publication.clearsSignalsOnly, !contextChanged, !selectionChanged, forced.isEmpty, stale.isEmpty, retry.isEmpty,
           clearInsertSignals(list, owner: owner) {
            return
        }

        let candidateLimit = ChatLoomDrawnRows.candidateLimit
        let previousCandidates = drawnCandidateKeys
        var candidates: Set<Int>? = list.count > candidateLimit ? [] : nil
        var order: [Int] = []
        var rows: [Value] = []
        var changed: [Int] = []
        var updated: [(key: Int, revision: Int?)] = []
        lastDrawnRevision += 1
        let revision = lastDrawnRevision
        let previousSignals = insertSignalled
        var signals = Set<Int>()
        func process(_ index: Int, append: (Value) -> Void) {
            let item = list[index]
            let key = rowKey(for: item, at: index)
            let previousIndex = self.positions[key]
            let modelChanged = previousIndex.map { lastList[$0] !== item } ?? true
            let eligible = index < candidateLimit || Self.isCompactMessageRow(item)
            if eligible { candidates?.insert(key) }
            let eligibilityChanged = eligible != (previousCandidates?.contains(key) ?? true)
            if modelChanged, previousIndex != nil { changed.append(key) }
            order.append(key)

            let height = rowHeight(item)
            let cached = previousIndex.map { self.rows[self.rows.count - 1 - $0] }
            let flightHeld = interaction?.flightHosts[key] != nil && item is ChatCompactTextItem
            if item is ChatLoomHistorySpacerItem || flightHeld {
                if let cached, case let .record(record) = cached, record.shape === Self.drawnSpacerShape, Self.drawnHintHeight(cached) == height {
                    append(cached)
                } else {
                    append(.record(LoomRecord(shape: Self.drawnSpacerShape, values: [.double(Double(height)), .int(key), .bool(true)])))
                    if !flightHeld, owner.token(for: key) != nil { updated.append((key, nil)) }
                }
                return
            }
            let dirtyPresentation = modelChanged || eligibilityChanged || cached.flatMap(Self.drawnHintHeight) != height
                || (contextChanged && (owner.showsHostedBackdrops && item is ChatHistoryMessageRow || item is ChatCompactMediaHostedRow))
                || ((contextChanged || selectionChanged) && (eligible || item is ChatLoomHistoryServiceItem) && (item is ChatCompactTextItem || item is ChatCompactAttachmentItem || item is ChatCompactMediaHostedRow || ChatLoomDrawnService.handles(item) || ChatLoomVisualBubble.isCandidate(item) || ChatLoomDrawnSticker.candidate(item) || ChatLoomDrawnRich.owns(item) || ChatLoomDrawnCard.handles(item)))
                || (contextChanged && Self.isUnsupportedWarning(item) && owner.token(for: key) != nil)
                || (stale.contains(key) && item.oldWidth == width.points) || retry.contains(key) || forced.contains(key)
            let wasFlightHeld: Bool
            if case let .record(record)? = cached, record.shape === Self.drawnSpacerShape {
                wasFlightHeld = item is ChatCompactTextItem
            } else {
                wasFlightHeld = false
            }
            let insert = wasFlightHeld || publication.inserted.contains(item.stableId) ? revision : 0
            let morph = insert == 0 && publication.morphing.contains(item.stableId)
            if insert != 0 || morph {
                signals.insert(key)
                if !wasFlightHeld { scheduleInsertClear() }
            }
            let value: Value
            if !dirtyPresentation, let cached, insert == 0, !morph, !previousSignals.contains(key) {
                value = cached
            } else if !dirtyPresentation, let cached, let row = Self.drawnRow(cached) {
                value = Self.drawnRow(height: height, key: key, revision: row.revision, insert: insert, morph: morph)
            } else {
                let compact = !eligible && insert == 0 && !morph && !(owner.showsHostedBackdrops && item is ChatHistoryMessageRow)
                    && !ChatLoomDrawnService.handles(item) && !ChatLoomDrawnCard.handles(item)
                let realized = owner.token(for: key) != nil
                let refreshWarning = compact && realized
                    && (Self.isUnsupportedWarning(item) || previousIndex.map { Self.isUnsupportedWarning(lastList[$0]) } == true)
                if compact && !refreshWarning {
                    value = Self.drawnHostedRow(height: height, key: key, revision: revision)
                } else {
                    value = Self.drawnRow(height: height, key: key, revision: revision, insert: insert, morph: morph)
                }
                if realized {
                    let installedRevision = Self.drawnRow(value)?.revision
                    updated.append((key, installedRevision))
                }
            }
            append(value)
        }
        let fastPlan: SparsePublication? = {
            let shift = list.count - lastList.count
            guard ChatHistoryUpdateProbe.allowsSparsePublication, !contextChanged, !selectionChanged, stale.isEmpty, retry.isEmpty,
                  shift >= 0, shift <= 16, lastList.count == self.order.count, lastList.count == self.rows.count,
                  (previousCandidates == nil) == (list.count <= candidateLimit) else { return nil }
            let previousCount = lastList.count
            func sameKey(_ index: Int, _ previous: Int) -> Bool {
                list[index] === lastList[previous] || key(for: list[index]) == self.order[previousCount - 1 - previous]
            }
            var head = 0
            if shift > 0 {
                while head < previousCount, head < 32, sameKey(head, head) {
                    head += 1
                }
                guard head < 32 || head == previousCount else { return nil }
            }
            var result = Set<Int>()
            for index in lastList.indices {
                let current = index < head ? index : index + shift
                let same = list[current] === lastList[index]
                guard !same || Self.drawnHintHeight(self.rows[previousCount - 1 - index]) != rowHeight(list[current]) else { continue }
                guard result.count < 64, same || sameKey(current, index) else { return nil }
                result.insert(current)
            }
            if shift > 0, list.count > candidateLimit, head < candidateLimit {
                for index in candidateLimit ..< min(list.count, candidateLimit + shift) {
                    result.insert(index)
                }
            }
            func moved(_ index: Int) -> Int { index < head ? index : index + shift }
            for id in publication.inserted.union(publication.morphing) {
                guard let key = keys[id], let index = self.positions[key] else { continue }
                guard index < previousCount else { return nil }
                result.insert(moved(index))
            }
            for key in previousSignals.union(forced) {
                guard let index = self.positions[key], index < previousCount else { return nil }
                result.insert(moved(index))
            }
            guard result.count <= 64 else { return nil }
            return SparsePublication(head: head, shift: shift, positions: result.filter { $0 < head || $0 >= head + shift }.sorted())
        }()
        #if LOOM_BENCH
        ChatHistoryUpdateProbe.add(.publicationRows, fastPlan.map { $0.positions.count + $0.shift } ?? list.count)
        #endif
        if let fastPlan {
            order = self.order
            rows = self.rows
            let previousCount = lastList.count
            candidates = previousCandidates
            let stableOrder = order
            for index in fastPlan.positions.reversed() {
                let previousIndex = index < fastPlan.head ? index : index - fastPlan.shift
                let position = previousCount - 1 - previousIndex
                candidates?.remove(stableOrder[position])
                process(index) { rows[position] = $0 }
            }
            order = stableOrder
            if fastPlan.shift > 0 {
                var values: [Value] = []
                for index in (fastPlan.head ..< fastPlan.head + fastPlan.shift).reversed() {
                    process(index) { values.append($0) }
                }
                let insertedKeys = order[previousCount...]
                let at = previousCount - fastPlan.head
                order = Array(stableOrder[..<at]) + insertedKeys + stableOrder[at...]
                rows.insert(contentsOf: values, at: at)
            }
        } else {
            order.reserveCapacity(list.count)
            rows.reserveCapacity(list.count)
            for index in list.indices.reversed() {
                process(index) { rows.append($0) }
            }
        }
        insertSignalled = signals
        updated.reverse()
        let sameOrder = fastPlan.map { $0.shift == 0 } ?? (order == self.order)
        let positions = sameOrder ? self.positions : RowPositions(order)
        if !sameOrder {
            for key in owner.realizedKeyView where positions[key] == nil { updated.append((key, nil)) }
        }
        drawnCandidateKeys = candidates
        let updates = adopt(list, rows: rows, order: order, sameOrder: sameOrder, positions: positions, sparse: fastPlan)
        let count = owner.registry.count
        let cost = owner.registry.cost
        owner.stage(updated, palette: palette) { key in
            let item = positions[key].map { list[$0] }
            return self.drawnCandidate(for: key, item: item)
        }
        publish(rows: rows, animated: publication.animated, updates: updates, changed: changed, list: list)
        owner.finishPublication(previousCount: count, previousCost: cost)
        interaction?.native?.didPublish(list.lazy.compactMap { ($0 as? ChatHistoryMessageRow)?.chatInteraction }.first, animated: publication.animated || selectionChanged)
    }

    func verifyBodyFallback(key: Int, canary: String, missingID: String? = nil, inspect: () -> Bool) -> Bool {
        guard !publishingDrawnRows, let owner = drawnRows, let position = positions[key] else { return false }
        let index = order.count - 1 - position
        guard let row = Self.drawnRow(rows[index]), case var .record(bubble) = owner.presentation(key: key, revision: row.revision),
              case let .list(spans) = bubble["text"], case var .record(span) = spans.first else { return false }
        publishingDrawnRows = true
        span["text"] = .string(canary)
        if let missingID { span["host"] = .string(missingID) }
        bubble["text"] = .list([.record(span)])
        lastDrawnRevision += 1
        let revision = lastDrawnRevision
        owner.setVerification(key: key, revision: revision, value: .record(bubble))
        var verificationRows = rows
        verificationRows[index] = Self.drawnRow(height: row.height, key: key, revision: revision)
        let animation = root.structuralAnimation
        root.structuralAnimation = 0
        root.runtime.set("rows", .list(verificationRows))
        root.updateNow()
        defer {
            root.runtime.set("rows", .list(rows))
            root.updateNow()
            owner.setVerification(key: key, revision: revision, value: nil)
            root.structuralAnimation = animation
            publishingDrawnRows = false
            drainDrawnPublications(owner)
        }
        return inspect()
    }

    private func rowOperations(rows: [Value], order: [Int], sameOrder: Bool, sparse: SparsePublication?) -> [LoomListOp]? {
        let limit = 16
        let common = min(rows.count, self.rows.count)
        let delta = rows.count - self.rows.count
        guard sameOrder || (common > 0 && delta != 0 && abs(delta) <= limit) else { return nil }
        var head = common
        if let sparse {
            head = self.rows.count - sparse.head
        } else if !sameOrder {
            let previous = self.order
            head = 0
            while head < common, order[head] == previous[head] { head += 1 }
            var tail = 0
            while tail < common - head, order[order.count - 1 - tail] == previous[previous.count - 1 - tail] { tail += 1 }
            guard head + tail == common else { return nil }
        }

        var operations: [LoomListOp] = []
        if delta > 0 {
            for index in head ..< head + delta {
                operations.append(.insert(at: index, record: rows[index]))
            }
        } else if delta < 0 {
            for index in (head ..< head - delta).reversed() {
                operations.append(.remove(key: .int(self.order[index]), at: index))
            }
        }
        func appendUpdate(at index: Int) -> Bool {
            let previous = index < head ? index : index - delta
            guard !Self.identical(rows[index], self.rows[previous]) else { return true }
            guard operations.count < limit else { return false }
            operations.append(.update(key: .int(order[index]), record: rows[index], at: index))
            return true
        }
        if let sparse {
            for position in sparse.positions.reversed() {
                guard appendUpdate(at: rows.count - 1 - position) else { return nil }
            }
        } else {
            for index in 0 ..< rows.count where index < head || index >= head + max(delta, 0) {
                guard appendUpdate(at: index) else { return nil }
            }
        }
        return operations
    }

    private func adopt(_ list: [HostedRowItem], rows: [Value], order: [Int], sameOrder: Bool, positions: RowPositions,
                       sparse: SparsePublication? = nil) -> [LoomListOp]? {
        let updates = rowOperations(rows: rows, order: order, sameOrder: sameOrder, sparse: sparse)
        lastList = list
        if !sameOrder {
            self.positions = positions
            self.order = order
        }
        return updates
    }

    private func publish(rows: [Value], animated: Bool, updates: [LoomListOp]?, changed: [Int], list: [HostedRowItem]) {
        scheduleMediaPlaybackRefresh()
        if keys.count > list.count * 2 + 64 {
            var live = ChatLoomHistoryStableMap<Int>()
            for item in list {
                let id = item.stableId
                live[id] = keys[id]
            }
            keys = live
        }
        if updates?.isEmpty != true {
            self.rows = rows
            let structural = root.structuralAnimation
            if !animated { root.structuralAnimation = 0 }
            self.rows = Self.publishRows(rows, to: root.runtime, updates: updates)
            root.updateNow()
            #if LOOM_BENCH
            benchmarkRuntimeRevision &+= 1
            #endif
            if !animated { root.structuralAnimation = structural }
        }
        for key in changed {
            controls.object(forKey: NSNumber(value: key))?.refresh()
        }
        if !opened && !list.isEmpty {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.opened = true
                DispatchQueue.main.asyncAfter(deadline: .now() + ChatLoomHistoryList.prewarmDelay) { [weak self] in
                    self?.prewarmAfterOpen()
                }
            }
        }
    }

    static func publishRows(_ rows: [Value], to runtime: LoomRuntime, updates: [LoomListOp]?) -> [Value] {
        if rows.count <= VM.collectionLimit, let updates, runtime.applyListOps("rows", updates),
           let applied = runtime.value(of: "rows")?.asList, applied.count == rows.count {
            #if LOOM_BENCH
            ChatHistoryUpdateProbe.add(.runtimeOps, updates.count)
            #endif
            return applied
        }
        #if LOOM_BENCH
        ChatHistoryUpdateProbe.add(.runtimeResets)
        #endif
        runtime.set("rows", .list(rows))
        return rows
    }

    func scroll(by dy: CGFloat) {
        startPrefetching()
        guard let scroll = scrollElement else { return }
        root.scroll(scroll, by: dy)
    }

    func scrollToBottom(animated: Bool) {
        guard let scroll = scrollElement else { return }
        root.scroll(scroll, toOffset: max(0, scroll.contentSize.height - scroll.frame.height), animated: animated)
    }

    var onScroll: (() -> Void)?
    private var opened = false
    private var rowState: [String: Value] = [:]
    private var prefetching = false

    private static let prewarmDelay: Double = 0.5

    private func prewarmAfterOpen() {
        guard !isAttached, scrollElement != nil else { return }
        prewarmDateStick()
    }

    private func prewarmDateStick() {
        guard pool[ObjectIdentifier(ChatDateStickView.self)]?.isEmpty != false,
              let date = lastList.first(where: { $0 is ChatLoomHistoryDateItem }) else { return }
        let view = ChatDateStickView(frame: NSMakeRect(0, 0, date.width, ChatLoomHistoryList.height(date)))
        view.isHidden = true
        enqueue(view)
    }

    private func startPrefetching() {
        guard !prefetching else { return }
        prefetching = true
        root.renderMargins = ChatLoomHistoryList.renderMargins
    }

    @discardableResult
    func setInsets(top: CGFloat, bottom: CGFloat) -> Bool {
        guard insets.top != top || insets.bottom != bottom else { return false }
        insets = (top, bottom)
        root.setScrollInsets(top: top, bottom: bottom)
        return true
    }

    private var insets: (top: CGFloat, bottom: CGFloat) = (0, 0)

    func rowView(for item: HostedRowItem) -> HostedRowView? {
        let key: Int
        if let index = item._index, lastList.indices.contains(index), index < order.count, lastList[index] === item {
            key = order[order.count - 1 - index]
        } else if let existing = keys[item.stableId] {
            key = existing
        } else {
            return nil
        }
        return controls.object(forKey: NSNumber(value: key))?.rowView
    }

    var hasRowViews: Bool { controls.count != 0 }

    var visibleRowViews: [HostedRowView] {
        var result: [HostedRowView] = []
        for key in order {
            if let row = controls.object(forKey: NSNumber(value: key))?.rowView, row.window != nil {
                result.append(row)
            }
        }
        return result
    }
}

final class ChatLoomHistoryListRowControl: LoomNativeControl {
    private weak var host: ChatLoomHistoryList?
    private let key: Int
    private var row: HostedRowView
    private weak var element: Element?

    init?(host: ChatLoomHistoryList, key: Int, size: NSSize) {
        guard let item = host.item(for: key), let cls = item.viewClass() as? HostedRowView.Type else { return nil }
        self.host = host
        self.key = key
        let size = NSMakeSize(size.width > 0 ? size.width : item.width, size.height > 0 ? size.height : ChatLoomHistoryList.height(item))
        let row = host.dequeue(cls, size: size)
        self.row = row
        #if DEBUG || LOOM_BENCH
        host.noteHostedView(item)
        #endif
        row.frame = size.bounds
        row.set(item: item, animated: false)
        row.updateLayout(size: size, transition: .immediate)
        if host.stickRowsStartHidden, !host.showsDrawnStick(item), let stick = row as? ChatHistoryStickView, item is ChatHistoryDateSeparator || item is ChatHistoryTopicSeparator {
            stick.updateIsVisible(false, animated: false)
        }
        (item.owner as? ChatLoomHistoryModel)?.afterSetupItem?(row, item)
        row.needsLayout = true
    }

    deinit {
        host?.enqueue(row)
    }

    var view: NSView { row }
    var rowView: HostedRowView { row }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        self.element = element
        refresh(size: element.frame.size)
    }

    func frame(for rect: CGRect) -> CGRect {
        return rect
    }

    func refresh() {
        refresh(size: row.frame.size)
    }

    private func refresh(size: NSSize) {
        guard let host, let item = host.item(for: key) else { return }
        let size = NSMakeSize(size.width > 0 ? size.width : item.width, size.height > 0 ? size.height : ChatLoomHistoryList.height(item))
        if row.item === item {
            if row.frame.size != size {
                row.setFrameSize(size)
                row.updateLayout(size: size, transition: .immediate)
            }
            return
        }
        guard let cls = item.viewClass() as? HostedRowView.Type else { return }
        if type(of: row) != cls {
            let previous = row
            let next = host.dequeue(cls, size: size)
            next.frame = previous.frame
            if let superview = previous.superview {
                superview.addSubview(next, positioned: .above, relativeTo: previous)
            }
            host.enqueue(previous)
            row = next
            #if DEBUG || LOOM_BENCH
            host.noteHostedView(item)
            #endif
            row.set(item: item, animated: false)
            row.updateLayout(size: size, transition: .immediate)
            (item.owner as? ChatLoomHistoryModel)?.afterSetupItem?(row, item)
            row.needsLayout = true
            return
        }
        row.set(item: item, animated: false)
        row.updateLayout(size: size, transition: .immediate)
        row.needsLayout = true
    }
}

extension ChatLoomHistoryList {
    private func bindInteraction() {
        guard let interaction else { return }
        interaction.probe = { [weak self] key in self?.probe(key) }
        interaction.released = { [weak self] keys in self?.republish(forced: Set(keys)) }
        interaction.assistiveTechnologyChanged = { [weak self] in self?.republish(forced: []) }
        interaction.tooltipText = { [weak self] key in
            if let compact = self?.item(for: key) as? ChatCompactTextItem { return compact.countdownText ?? compact.fullDate }
            if let card = self?.item(for: key) as? ChatCompactCardItem { return card.countdownText ?? card.fullDate }
            if let attachment = self?.item(for: key) as? ChatCompactAttachmentItem { return attachment.fullDate }
            if let media = self?.item(for: key) as? ChatCompactMediaHostedRow { return media.fullDate }
            if let item = self?.item(for: key) as? ChatCompactStickerLocationRow { return item.fullDate }
            return nil
        }
        interaction.linkTooltipText = { _, _ in nil }
        interaction.linkIsCurrent = { [weak self] key, layout in
            guard let self, let registration = self.drawnRows?.registration(for: key) else { return false }
            return registration.texts.contains(where: { $0.layout === layout })
        }
        root.pointerCursor = { [weak self] point in self?.drawnCursor(at: point) }
        bindNative(interaction)
    }

    private func scheduleInsertClear() {
        guard !scheduledInsertClear else { return }
        scheduledInsertClear = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduledInsertClear = false
            guard !self.insertSignalled.isEmpty else { return }
            if self.pendingDrawnPublication == nil, let owner = self.drawnRows, let width = self.drawnWidth {
                self.pendingDrawnPublication = DrawnPublication(list: self.lastList, animated: false, width: width,
                                                               measurement: false, selection: false, clearsSignalsOnly: true)
                self.drainDrawnPublications(owner)
            } else {
                self.republish(forced: [])
            }
        }
    }

    private func clearInsertSignals(_ list: [HostedRowItem], owner: ChatLoomDrawnRows) -> Bool {
        guard list.count == lastList.count, rows.count == list.count, order.count == list.count else { return false }
        var replacements: [(index: Int, value: Value)] = []
        for key in insertSignalled {
            guard let position = positions[key], position < list.count, list[position] === lastList[position] else { return false }
            let item = list[position]
            guard !(item is ChatLoomHistorySpacerItem) else { return false }
            let index = rows.count - 1 - position
            let cached = rows[index]
            let height = rowHeight(item)
            guard let row = Self.drawnRow(cached), Self.drawnHintHeight(cached) == height else { return false }
            replacements.append((index, Self.drawnRow(height: height, key: key, revision: row.revision)))
        }
        #if LOOM_BENCH
        ChatHistoryUpdateProbe.add(.publicationRows, replacements.count)
        #endif
        insertSignalled = []
        lastDrawnRevision += 1
        var updated = rows
        var operations: [LoomListOp] = []
        for (index, value) in replacements.sorted(by: { $0.index < $1.index }) where !Self.identical(value, rows[index]) {
            updated[index] = value
            operations.append(.update(key: .int(order[index]), record: value, at: index))
        }
        let count = owner.registry.count
        let cost = owner.registry.cost
        owner.stage([], palette: root.theme.identity) { key in
            let item = self.positions[key].map { list[$0] }
            return self.drawnCandidate(for: key, item: item)
        }
        lastList = list
        if !operations.isEmpty {
            let structural = root.structuralAnimation
            root.structuralAnimation = 0
            rows = Self.publishRows(updated, to: root.runtime, updates: operations)
            root.updateNow()
            #if LOOM_BENCH
            benchmarkRuntimeRevision &+= 1
            #endif
            root.structuralAnimation = structural
        }
        owner.finishPublication(previousCount: count, previousCost: cost)
        interaction?.native?.didPublish(list.lazy.compactMap { ($0 as? ChatHistoryMessageRow)?.chatInteraction }.first, animated: false)
        return true
    }

    func republishDrawn(keys: Set<Int>) { republish(forced: keys) }

    private func republish(forced: Set<Int>) {
        guard let owner = drawnRows, let width = pendingDrawnPublication?.width ?? drawnWidth else { return }
        let pending = pendingDrawnPublication
        pendingDrawnPublication = DrawnPublication(list: pending?.list ?? lastList, animated: pending?.animated ?? false, width: width,
                                                   measurement: pending?.measurement ?? false, selection: pending?.selection ?? false,
                                                   forced: forced.union(pending?.forced ?? []),
                                                   inserted: pending?.inserted ?? [],
                                                   morphing: pending?.morphing ?? [])
        drainDrawnPublications(owner)
    }

    private func focusTarget(in list: [HostedRowItem]) -> Int? {
        guard let interaction, interaction.native == nil, let state = list.first?.chatHistory?.mergingTransition?.state else { return nil }
        let id: AnyHashable
        switch state {
        case let .center(target, _, _, focus, _), let .top(target, _, _, focus, _), let .bottom(target, _, _, focus, _):
            guard focus == TableScrollFocus(focus: true) else { return nil }
            id = target
        default:
            return nil
        }
        guard let item = list.first(where: { $0.stableId == id }) else { return nil }
        let key = self.key(for: item)
        interaction.hold([key], .focus)
        return key
    }

    private func probe(_ key: Int) -> ChatLoomDrawnRowPromotions.Probe? {
        guard let item = self.item(for: key) else { return nil }
        var probe = ChatLoomDrawnRowPromotions.Probe(selectingText: Self.hasTextSelection(item))
        guard let view = controls.object(forKey: NSNumber(value: key))?.rowView, view.item === item, view.window != nil else { return probe }
        probe.menuOpen = view.contextMenu != nil
        probe.animatingFocus = view.subviews.contains { $0 is HostedRowFocusView }
        return probe
    }

    private static func hasTextSelection(_ item: HostedRowItem) -> Bool {
        if let compact = item as? ChatCompactStickerItem { return compact.emoji?.selectedRange.hasSelectText == true }
        if let compact = item as? ChatCompactTextItem {
            if let blocks = compact.textLayout?.blocks { return blocks.contains { $0.text.selectedRange.range.location != NSNotFound } }
            return (compact.body?.selectedRange.range.location ?? NSNotFound) != NSNotFound
        }
        return false
    }

    private func holdSelectionExit(_ owner: ChatLoomDrawnRows) {
        guard let interaction, interaction.native == nil else { return }
        let keys = owner.realizedKeys.filter { owner.registration(for: $0) == nil && item(for: $0).map(ChatLoomDrawnRich.owns) == true }
        interaction.hold(keys.sorted(), .transition)
    }

    private static func tagged(_ row: Element, key: Int) -> Element? {
        let id = "m\(key)"
        var element = row
        for _ in 0 ..< 5 {
            if element.style.id == id { return element }
            guard let child = element.children.first else { return nil }
            element = child
        }
        return element.style.id == id ? element : nil
    }

    private func realizedRow(atWindowPoint point: NSPoint) -> (key: Int, rect: CGRect)? {
        realizedRow(at: root.convert(point, from: nil))
    }

    func item(atWindowPoint point: NSPoint) -> HostedRowItem? {
        guard let hit = realizedRow(atWindowPoint: point) else { return nil }
        return item(for: hit.key)
    }

    func scrollsHorizontally(atWindowPoint point: NSPoint) -> Bool {
        guard root.window != nil else { return false }
        let local = root.convert(point, from: nil)
        guard root.bounds.contains(local) else { return false }
        return root.deepestElement(at: local) { $0.kind == .hscroll && !$0.style.pager && $0.contentSize.width > $0.frame.width + 1 } != nil
    }

    func realizedRow(at local: CGPoint) -> (key: Int, rect: CGRect)? {
        guard root.window != nil, let list = root.runtime.lazyForEaches.first, let rows = list.lazyRows,
              let span = list.realizedSpan else { return nil }
        guard root.bounds.contains(local) else { return nil }
        for index in span where index >= 0 && index < rows.count && index < order.count {
            guard let row = rows[index], let element = Self.tagged(row, key: order[index]) else { continue }
            let rect = root.rect(of: element)
            if rect.contains(local) { return (order[index], rect) }
        }
        return nil
    }


    private func promote(keys: [Int], reason: ChatLoomDrawnRowPromotions.Reason) {
        guard let interaction, interaction.native == nil, let owner = drawnRows else { return }
        let held = keys.filter { (owner.registration(for: $0) != nil || interaction.promotions.contains($0)) && !Self.isCompactMessageRow(item(for: $0)) }
        guard !held.isEmpty else { return }
        let swapped = interaction.hold(held, reason).filter { owner.registration(for: $0) != nil }
        guard !swapped.isEmpty else { return }
        interaction.removeTooltip()
        interaction.cancelLongHover()
        republish(forced: Set(swapped))
    }

    func reload(_ item: HostedRowItem) {
        guard let key = keys[item.stableId] else { return }
        controls.object(forKey: NSNumber(value: key))?.refresh()
        if drawnRows != nil { republish(forced: [key]) }
    }

    func promote(_ item: HostedRowItem, reason: ChatLoomDrawnRowPromotions.Reason) {
        guard let key = keys[item.stableId] else { return }
        promote(keys: [key], reason: reason)
    }

    func promoteDrawnRows(newestFirst range: ClosedRange<Int>, reason: ChatLoomDrawnRowPromotions.Reason) {
        guard let owner = drawnRows, !order.isEmpty else { return }
        let keys = owner.realizedKeys.filter { key in
            guard owner.registration(for: key) != nil, let position = positions[key] else { return false }
            return range.contains(position)
        }
        promote(keys: keys.sorted(), reason: reason)
    }

    func holdCompactTextForFlight(_ item: ChatCompactTextItem) -> ChatLoomHistoryFlightHold? {
        guard let key = keys[item.stableId], let interaction, !publishingDrawnRows,
              drawnRows?.registration(for: key) != nil, realizedRowElement(key: key) != nil else { return nil }
        interaction.holdForFlight(key)
        republish(forced: [key])
        return ChatLoomHistoryFlightHold(list: self, key: key)
    }

    func compactTextFlightLayout(_ item: ChatCompactTextItem) -> ChatHistoryTextRowLayout? {
        guard let width = drawnWidth, width.isSettled, let owner = drawnRows else { return nil }
        return item.textRowLayout(width: width.points, textOffset: owner.textOffset)
    }

    fileprivate func releaseFlightHost(_ key: Int) {
        guard interaction?.releaseFlight(key) == true else { return }
        republish(forced: [key])
    }

    func interactiveRowView(for item: HostedRowItem) -> HostedRowView? {
        if let view = rowView(for: item) { return view }
        guard interaction?.native == nil else { return nil }
        promote(item, reason: .pointer)
        return rowView(for: item)
    }

    func prepareInteraction(for event: NSEvent) {
        guard interaction != nil, drawnRows != nil, let window = root.window, event.window === window else { return }
        switch event.type {
        case .leftMouseDown, .rightMouseDown:
            guard interaction?.native == nil, let hit = realizedRow(atWindowPoint: event.locationInWindow),
                  window.contentView?.hitTest(event.locationInWindow)?.isDescendant(of: root) == true else { return }
            let menu = event.type == .rightMouseDown || event.modifierFlags.contains(.control)
            promote(keys: [hit.key], reason: menu ? .menu : .pointer)
        case .mouseMoved:
            hover(event)
        default:
            break
        }
    }

    private func hover(_ event: NSEvent) {
        drawnDateHover(event)
        drawnRows?.pointerMoved()
        guard let interaction, let owner = drawnRows else { return }
        guard let hit = realizedRow(atWindowPoint: event.locationInWindow), let registration = owner.registration(for: hit.key),
              let item = self.item(for: hit.key) as? ChatHistoryMessageRow, let content = drawnContent(item, registration: registration, key: hit.key) else {
            interaction.hover(key: nil, tips: [], in: root)
            interaction.cancelLongHover()
            return
        }
        let tips = content.tips.map { $0.offsetBy(dx: hit.rect.minX + drawnOffset(hit.key), dy: hit.rect.minY) }
        interaction.hover(key: hit.key, tips: tips, in: root)
        let point = root.convert(event.locationInWindow, from: nil)
        let local = CGPoint(x: point.x - hit.rect.minX - drawnOffset(hit.key), y: point.y - hit.rect.minY)
        let exposed = root.window?.contentView?.hitTest(event.locationInWindow)?.isDescendant(of: root) == true
        let link = exposed ? ChatLoomDrawnRowInteraction.link(at: local, over: content.texts) : nil
        interaction.hoverLink(key: hit.key, link: link, in: root)
    }

    private func drawnCursor(at point: CGPoint) -> NSCursor? {
        guard let owner = drawnRows, let window = root.window,
              window.contentView?.hitTest(root.convert(point, to: nil))?.isDescendant(of: root) == true,
              let hit = realizedRow(at: point), let registration = owner.registration(for: hit.key) else { return nil }
        let local = CGPoint(x: point.x - hit.rect.minX - drawnOffset(hit.key), y: point.y - hit.rect.minY)
        if let log = self.item(for: hit.key) as? ChatCompactEventLogServiceItem {
            return log.hasLink(at: local) ? .pointingHand : nil
        }
        guard let item = self.item(for: hit.key) as? ChatHistoryMessageRow, let content = drawnContent(item, registration: registration, key: hit.key) else { return nil }
        return ChatLoomDrawnRowInteraction.cursor(at: local, over: content.texts)
    }

    struct DrawnContent {
        var texts: [ChatLoomDrawnRowInteraction.HoverText] = []
        var selectables: [ChatLoomDrawnRowInteraction.HoverText] = []
        var time: CGRect?
        var tips: [ChatLoomDrawnRowInteraction.PlacedTip] = []
    }

    private func drawnContent(_ item: ChatHistoryMessageRow, registration: ChatLoomTextBubble.Registered, key: Int) -> DrawnContent? {
        guard drawnRows != nil else { return nil }
        let selecting = item.chatInteraction.presentation.state == .selecting
        if !registration.texts.isEmpty {
            var content = DrawnContent()
            var stripOffsets: [String: CGFloat] = [:]
            for text in registration.texts {
                if selecting, text.richText != nil { continue }
                if text.role == .time {
                    content.time = text.frame
                    content.tips.append(.init(rect: text.frame, tip: .date))
                }
                let hover = text.hover(selecting: selecting) { id in
                    if let offset = stripOffsets[id] { return offset }
                    let offset = drawnPressable(key: key, id: id).map { root.visualScrollOffset(of: $0).x } ?? 0
                    stripOffsets[id] = offset
                    return offset
                }
                content.texts.append(hover)
                if text.selectable { content.selectables.append(hover) }
            }
            return content
        }
        return nil
    }
}

extension ChatLoomHistoryList: ChatLoomDrawnRowHost {
    fileprivate func bindNative(_ interaction: ChatLoomDrawnRowInteraction) {
        let native = ChatLoomDrawnRowNative()
        native.host = self
        interaction.native = native
        let previousUpdate = root.onUpdate
        root.onUpdate = { [weak native, weak self] metrics in
            previousUpdate?(metrics)
            if let self, self.isAttached { self.chainAttachedImages() }
            native?.historyRendered()
        }
        let previous = root.onEmit
        root.onEmit = { [weak self] name, arguments in
            if name == "widgetNetworkNotice" {
                guard let key = arguments.first?.asInt, let row = self?.drawnRowItem(for: key) as? ChatCompactWidgetMediaItem,
                      row.chatInteraction.presentation.selectionState == nil else { return }
                row.showNetworkNotice()
                return
            }
            if name == "richSlide" {
                guard arguments.count == 3, let key = arguments[0].asInt, let first = arguments[1].asInt,
                      let page = arguments[2].asInt,
                      let row = self?.drawnRowItem(for: key) as? any ChatLoomRichDocumentHost,
                      row.chatInteraction.presentation.selectionState == nil else { return }
                ChatLoomDrawnRichTextSlides.navigate(row, first: first, page: page)
                return
            }
            if name == "drawnReaction" {
                guard arguments.count == 3, let key = arguments[0].asInt, case let .string(id) = arguments[1],
                      case let .string(action) = arguments[2], let row = self?.drawnRowItem(for: key),
                      row.chatInteraction.presentation.selectionState == nil,
                      let reaction = ChatLoomDrawnReactions.reaction(in: row, id: id) else { return }
                if action == "hold", reaction.value.value == .stars {
                    reaction.starReact()
                } else if action == "tap" {
                    if reaction.mode == .tag, let event = NSApp.currentEvent, event.type == .leftMouseUp, let root = self?.root,
                       ChatLoomDrawnReactions.showMenu(reaction, event: event, root: root) {
                        return
                    }
                    reaction.action(reaction.value.value, false)
                }
                return
            }
            guard name == "drawnRow" else {
                previous?(name, arguments)
                return
            }
            guard let native = self?.interaction?.native, arguments.count == 3, let key = arguments[0].asInt,
                  case let .string(kind) = arguments[1] else { return }
            if kind == "menu" {
                if let event = self?.root.menuEvent {
                    _ = native.showMenu(key: key, event: event)
                }
            } else if kind == "action", let index = arguments[2].asInt {
                native.performAccessibilityAction(key: key, index: index)
            } else if let self, let row = self.drawnRowItem(for: key), let reply = row.compactReply,
                      row.chatInteraction.presentation.selectionState == nil {
                if kind == "reply" {
                    ChatCompactReply.activate(row, model: reply.model)
                } else if kind == "replyInfo", let summary = reply.model as? SummarizeReplyModel {
                    summary.showInfo()
                }
            }
        }
    }

    func drawnOffset(_ key: Int) -> CGFloat {
        interaction?.native?.offset(for: key) ?? 0
    }

    var drawnRoot: LoomView? { root }

    var drawnKeys: [Int] {
        order.filter { item(for: $0) is ChatHistoryMessageRow }
    }

    var drawnRealizedKeys: Set<Int> {
        drawnRows?.realizedKeys ?? []
    }

    func drawnKey(for item: HostedRowItem) -> Int? {
        keys[item.stableId]
    }

    func drawnRowItem(for key: Int) -> (any ChatHistoryMessageRow)? {
        item(for: key) as? ChatHistoryMessageRow
    }

    func drawnRowSize(for key: Int) -> CGSize? {
        guard let width = drawnWidth?.points, let index = positions[key], let height = Self.drawnHintHeight(rows[rows.count - 1 - index]) else { return nil }
        return CGSize(width: width, height: height)
    }

    func drawnImageName(_ image: CGImage) -> String? {
        drawnRows?.images.admit([image])?.first
    }

    func drawnReleaseImage(_ name: String) {
        drawnRows?.images.release(name)
    }

    func drawnHasTextSelection(key: Int, item: any ChatHistoryMessageRow) -> Bool {
        if let texts = drawnRows?.registration(for: key)?.texts, !texts.isEmpty {
            return texts.contains { $0.selectable && $0.layout.selectedRange.range.location != NSNotFound }
        }
        return false
    }

    func drawnTextOrigin(key: Int, layout: ChatDrawnSelectableText) -> CGPoint? {
        guard let owner = drawnRows, let registration = owner.registration(for: key), let item = self.item(for: key) as? ChatHistoryMessageRow,
              let content = drawnContent(item, registration: registration, key: key) else { return nil }
        return content.texts.first(where: { $0.layout === layout })?.frame.origin
    }

    func drawnTarget(atRoot point: CGPoint) -> ChatLoomDrawnRowTarget? {
        guard let hit = realizedRow(at: point), let element = realizedRowElement(key: hit.key),
              root.unprojectedFrame(of: element) == nil else { return nil }
        return drawnTarget(key: hit.key, rect: hit.rect)
    }

    func realizedRowElement(key: Int) -> Element? {
        guard let rows = root.runtime.lazyForEaches.first?.lazyRows, let index = positions[key].map({ order.count - 1 - $0 }),
              index < rows.count, let row = rows[index], let element = Self.tagged(row, key: key), element.rendered else { return nil }
        return element
    }

    func drawnRowRect(key: Int) -> CGRect? {
        realizedRowElement(key: key).map { root.rect(of: $0) }
    }

    #if DEBUG
    func labRowAnchor(for item: HostedRowItem) -> (layer: CALayer, offset: CGFloat)? {
        guard let key = drawnKey(for: item), let row = realizedRowElement(key: key) else { return nil }
        if let layer = row.renderObject as? CALayer, layer.superlayer != nil {
            return (layer, 0)
        }
        guard let scroll = scrollElement, let rootLayer = root.layer,
              let content = root.scrollContentLayers(of: scroll).first else { return nil }
        let rect = content.convert(root.rect(of: row), from: rootLayer)
        return (content, rect.minY - content.bounds.minY)
    }
    #endif

    func drawnTarget(key: Int) -> ChatLoomDrawnRowTarget? {
        drawnRowRect(key: key).flatMap { drawnTarget(key: key, rect: $0) }
    }

    func drawnPressable(key: Int, id: String) -> Element? {
        guard let rows = root.runtime.lazyForEaches.first?.lazyRows, let index = positions[key].map({ order.count - 1 - $0 }),
              index < rows.count, let row = rows[index], let element = Self.tagged(row, key: key) else { return nil }
        var found: Element?
        element.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    func drawnPressable(key: Int, atRoot point: CGPoint) -> Element? {
        guard let rows = root.runtime.lazyForEaches.first?.lazyRows, let index = positions[key].map({ order.count - 1 - $0 }),
              index < rows.count, let row = rows[index], let element = Self.tagged(row, key: key), element.rendered else { return nil }
        var found: Element?
        element.forEachDescendant { if $0.style.pressScale != 1, $0.rendered, root.rect(of: $0).contains(point) { found = $0 } }
        return found
    }

    func drawnTarget(for item: HostedRowItem) -> ChatLoomDrawnRowTarget? {
        drawnKey(for: item).flatMap { drawnTarget(key: $0) }
    }

    func isDrawn(_ item: HostedRowItem) -> Bool? {
        guard let key = drawnKey(for: item), let owner = drawnRows else { return false }
        guard owner.realizedKeys.contains(key) else { return nil }
        return owner.registration(for: key) != nil
    }

    private func drawnTarget(key: Int, rect: CGRect) -> ChatLoomDrawnRowTarget? {
        guard let owner = drawnRows, let registration = owner.registration(for: key), let item = self.item(for: key) as? ChatHistoryMessageRow,
              let width = drawnWidth?.points else { return nil }
        let bubble = item.drawnBubbleFrame(rowWidth: width)
        let content = drawnContent(item, registration: registration, key: key) ?? DrawnContent()
        return ChatLoomDrawnRowTarget(key: key, item: item, actions: item.historyRowActions, row: rect, dx: drawnOffset(key), bubble: bubble, time: content.time,
                                      texts: content.texts, body: content.selectables.first, selectables: content.selectables,
                                      regions: registration.regions, textRuns: registration.textRuns, anchors: registration.anchors)
    }

    func revealView(for item: HostedRowItem) -> ChatSwipeReveal? {
        interaction?.native?.reveal(for: item)
    }

    func drawnCanMultiselect(_ item: HostedRowItem, location: NSPoint) -> Bool? {
        guard interaction?.native != nil, rowView(for: item) == nil, let target = drawnTarget(for: item) else { return nil }
        if let widget = item as? ChatCompactWidgetMediaItem, widget.geometry.media.contains(target.local(root.convert(location, from: nil))) {
            return false
        }
        if let photo = item as? ChatCompactMediaItem, photo.isBubbled, photo.chatInteraction.mode == .history,
           photo.parent.id.namespace == Namespaces.Message.Cloud, photo.messages.count == 1,
           photo.captionMessage == nil, photo.media is TelegramMediaImage,
           let cell = drawnRows?.visual.regions[target.key]?.first(where: { $0.kind == .media }) {
            let point = target.local(root.convert(location, from: nil))
            return !cell.frame.contains(point)
        }
        return target.body != nil
    }

    var hasDrawnReveals: Bool { interaction?.native?.hasReveals == true }

    func drawnReveal(among items: [any ChatFloatingAvatarRow]) -> (item: any ChatFloatingAvatarRow, x: CGFloat)? {
        guard let native = interaction?.native else { return nil }
        for item in items {
            if let key = drawnKey(for: item), let x = native.revealOffset(for: key) { return (item, x) }
        }
        return nil
    }

    func focusAnimation(_ item: HostedRowItem, text: String?, range: NSRange?) -> Bool {
        interaction?.native?.focus(item, text: text, range: range) ?? false
    }

    func handleNative(_ event: NSEvent) -> Bool {
        guard let native = interaction?.native, root.window != nil else { return false }
        if let item = lastList.lazy.compactMap({ $0 as? ChatHistoryMessageRow }).first {
            native.observe(item.chatInteraction)
        }
        return native.handle(event)
    }
}

final class ChatLoomHistoryFlightHold {
    private weak var list: ChatLoomHistoryList?
    private let key: Int
    private var released = false

    fileprivate init(list: ChatLoomHistoryList, key: Int) {
        self.list = list
        self.key = key
    }

    func compactRowFrame(in view: NSView) -> NSRect? {
        guard compactItem != nil, let root = list?.drawnRoot, root.window === view.window, let frame = list?.drawnRowRect(key: key) else { return nil }
        return root.convert(frame, to: view)
    }

    var compactItem: ChatCompactTextItem? { list?.item(for: key) as? ChatCompactTextItem }

    deinit {
        release()
    }

    func release() {
        guard !released else { return }
        released = true
        list?.releaseFlightHost(key)
    }
}
