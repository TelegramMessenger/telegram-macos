import AppKit; import PlatformServices
import LoomCore
import struct RichTextEditorCore.Document
import LoomUI
import RichTextEditorCore

@available(macOS 12, *)
enum PendingFormatToggle { case bold, italic, strikethrough, underline, inlineCode, spoiler }

@available(macOS 12, *)
func makeBox(for block: Block, mapper: AttributedStringMapper, width: CGFloat) -> CanvasBlock? {
    switch block {
    case .paragraph(let p):  return BlockBox(paragraph: p, mapper: mapper, width: width)
    case .media:             return nil
    case .table(let t):      return TableBlockBox(table: t, mapper: mapper, width: width)
    case .code(let c):       return CodeBlockBox(code: c, mapper: mapper, width: width)
    case .pullQuote(let pq): return PullQuoteBox(pullQuote: pq, mapper: mapper, width: width)
    case .blockQuote(let bq): return BlockQuoteBox(blockQuote: bq, mapper: mapper, width: width)
    case .details:           return nil
    case .buttonRow(let r):  return ButtonRowBox(row: r, mapper: mapper, width: width)
    }
}

@available(macOS 12, *)
final class DocumentCanvasSession {
    let view: LoomView
    private var projectedViewport = CGRect.null

    var bounds: NSRect { view.bounds }
    var frame: NSRect {
        get { view.frame }
        set { view.frame = newValue }
    }
    var window: NSWindow? { view.window }
    var effectiveAppearance: NSAppearance { view.effectiveAppearance }
    var enclosingScrollView: NSScrollView? { view.enclosingScrollView }
    var needsLayout: Bool {
        get { view.needsLayout }
        set { view.needsLayout = newValue }
    }
    var needsDisplay: Bool {
        get { view.needsDisplay }
        set {
            if newValue { refreshContextualPaint() } else { view.needsDisplay = false }
        }
    }

    func setFrameSize(_ size: NSSize) { view.setFrameSize(size) }
    func layoutSubtreeIfNeeded() { view.layoutSubtreeIfNeeded() }
    func canvasPoint(fromWindow point: NSPoint) -> NSPoint { view.convert(point, from: nil) }
    func windowPoint(fromCanvas point: CGPoint) -> CGPoint { view.convert(point, to: nil) }

    let root = BlockStack()
    var boxes: [CanvasBlock] { get { root.boxes } set { root.boxes = newValue } }
    var mapper: AttributedStringMapper

    var explicitAccessibilityLabel: String?

    var editorAppearance: EditorAppearance = .default {
        didSet {
            let paletteToken = richTextSyntaxPaletteToken(editorAppearance)
            guard editorAppearance != oldValue || syntaxHighlightPaletteToken != paletteToken else { return }
            mapper = AttributedStringMapper(styleSheet: mapper.styleSheet, appearance: editorAppearance, emojiScale: mapper.emojiScale)
            syntaxHighlightPaletteToken = paletteToken
            if !boxes.isEmpty {
                rebuildBoxes(currentModelBlocks(), width: lastLayoutWidth)
                if let start = markedTextState?.range.location, let (region, local) = leafRegion(containingGlobal: start), local < region.length {
                    markedTextState?.attributes = region.layout.attributedString.attributes(at: local, effectiveRange: nil)
                }
            }
            view.layer?.backgroundColor = .clear
            needsDisplay = true
            refreshCaretPresentation()
        }
    }

    var onContentSizeChange: (() -> Void)?

    var onReturnKey: (() -> Bool)?

    var anchor = 0
    var head = 0
    typealias EditSnapshot = (blocks: [CanvasModelBlock], anchor: Int, head: Int)
    var markedTextState: (
        range: NSRange,
        attributes: [NSAttributedString.Key: Any],
        original: EditSnapshot
    )?
    var isUpdatingTextInput = false
    private lazy var markedTextPresentation = DocumentMarkedTextPresentation()
    lazy var listMarkerInk = DocumentListMarkerInk()

    var emojiLayers: [String: HostedEmojiLayer] = [:]
    var emojiLayerProvider: ((_ id: String, _ size: CGSize) -> EditorEmojiLayer?)? {
        didSet {
            updateEmojiWindowObservers()
            needsLayout = true
        }
    }
    var emojiCullMargin: CGFloat = 50
    private var _emojiOverlay: LoomPresentationHost?
    var emojiOverlay: LoomPresentationHost {
        if let _emojiOverlay { return _emojiOverlay }
        let overlay = makeOverlay()
        if let upper = _spoilerOverlay {
            view.addSubview(overlay, positioned: .below, relativeTo: upper)
        } else if let upper = _mediaBlockHost {
            view.addSubview(overlay, positioned: .below, relativeTo: upper)
        } else {
            view.addSubview(overlay)
        }
        _emojiOverlay = overlay
        return overlay
    }

    var documentHasSpoilers = false
    var hasHiddenSpoilers = false
    var spoilerSelection: SpoilerSelection?
    var spoilerDustViews: [SpoilerKey: HostedSpoilerDust] = [:]
    var spoilerEffectProvider: ((CGSize) -> SpoilerEffect)?
    private var _spoilerOverlay: LoomPresentationHost?
    var spoilerOverlay: LoomPresentationHost {
        if let _spoilerOverlay { return _spoilerOverlay }
        let overlay = makeOverlay()
        if let lower = _emojiOverlay {
            view.addSubview(overlay, positioned: .above, relativeTo: lower)
        } else if let upper = _mediaBlockHost {
            view.addSubview(overlay, positioned: .below, relativeTo: upper)
        } else {
            view.addSubview(overlay)
        }
        _spoilerOverlay = overlay
        return overlay
    }

    var mediaBlockViews: [String: HostedMediaBlock] = [:]
    var mediaBlockViewProvider: (_ kind: String, _ mediaID: String, _ spoiler: Bool, _ width: CGFloat) -> HostedMediaBlock? = { _, _, _, _ in nil }
    var mediaBlockViewResize: ((HostedMediaBlock, CGFloat, CGFloat) -> Bool)?
    var mediaBlockViewWillRemove: ((HostedMediaBlock) -> Void)?
    var mediaGroupMosaic: ((_ mediaIDs: [String], _ width: CGFloat) -> [CGRect])?
    var mediaGroupTileProvider: (_ mediaID: String, _ spoiler: Bool, _ size: CGSize) -> HostedMediaBlock? = { _, _, _ in nil }
    var mediaGroupSliderUpdateProvider: ((_ mediaIDs: [String], _ spoilers: [Bool], _ width: CGFloat, _ current: HostedMediaBlock?) -> HostedMediaBlock?)?
    var mediaControlsProvider: ((MediaControlsContext) -> HostedMediaControls?)? { didSet { needsLayout = true } }
    var contextMenuRequested: ((_ location: CGPoint, _ media: EditorMediaContext?, _ hasSelection: Bool, _ event: PlatformInputEvent) -> Bool)?
    var menuPresenter: ((RichTextEditorMenuRequest) -> Void)?
    var selectionActions = EditorSelectionActions()
    var mediaGroupTileViews: [String: HostedMediaBlock] = [:]
    var mediaControlsViews: [String: HostedMediaControls] = [:]
    var selectedCollageTile: (group: BlockID, index: Int)?
    var mediaBlockCullMargin: CGFloat = 50
    private(set) var mediaSelectionSurface: CanvasMediaSelectionSurface?
    private var _mediaBlockHost: LoomView? { mediaSelectionSurface?.view }
    var mediaBlockHost: LoomView { ensureMediaSelectionSurface().view }

    func ensureMediaSelectionSurface() -> CanvasMediaSelectionSurface {
        if let mediaSelectionSurface { return mediaSelectionSurface }
        let surface = CanvasMediaSelectionSurface { [weak self] block, tile in
            guard let self else { return }
            if let tile {
                self.selectCollageTile(group: BlockID(block), index: tile)
            } else {
                self.selectMediaBlock(id: BlockID(block))
            }
        }
        let host = surface.view
        host.wantsLayer = true
        host.frame = bounds
        if let lower = _spoilerOverlay ?? _emojiOverlay {
            view.addSubview(host, positioned: .above, relativeTo: lower)
        } else {
            view.addSubview(host)
        }
        mediaSelectionSurface = surface
        return surface
    }

    private func makeOverlay() -> LoomPresentationHost {
        LoomPresentationHost(frame: bounds)
    }

    var lastLayoutWidth: CGFloat = 0
    var effectiveWidth: CGFloat { lastLayoutWidth > 0 ? lastLayoutWidth : (bounds.width > 0 ? bounds.width : 320) }
    private var lastReportedContentHeight: CGFloat = -1

    func clampGlobal(_ n: Int) -> Int { min(max(n, 0), documentSize) }

    func resolveBox(at pos: Int) -> (box: CanvasBlock, local: Int, index: Int)? {
        guard let first = boxes.first else { return nil }
        guard let index = root.lastNodeIndex(startingAtOrBefore: pos) else { return (first, 0, 0) }
        let box = boxes[index]
        if pos > box.textStart + box.textLength {
            if index + 1 < boxes.count { return (boxes[index + 1], 0, index + 1) }
            return (box, box.textLength, index)
        }
        return (box, max(0, pos - box.textStart), index)
    }
    private(set) var documentSize = 0
    var selFrom: Int { min(anchor, head) }
    var selTo: Int { max(anchor, head) }

    var tableSelection: (table: BlockID, kind: TableStructuralSelection)? {
        didSet { refreshTableSelectionInk() }
    }
    var tableSelectionInk: DocumentTableSelectionInk?
    let tableHandleInk = DocumentTableHandleInk()
    var isDraggingText = false
    var draggingTableKnob: TableRangeEnd?
    var textDragOrigin: CGPoint?
    var pasteboard: TextPasteboard = PlatformPasteboardAdapter()
    lazy var tokenizer = DocumentTokenizer(canvas: self)
    var undoManagerOverride: UndoManager?
    private let ownUndoManager = UndoManager()
    var effectiveUndoManager: UndoManager? { undoManagerOverride ?? ownUndoManager }
    var undoManager: UndoManager? { effectiveUndoManager }

    enum UndoCoalescing { case typing, deleting, none }
    var openUndoRun: (kind: UndoCoalescing, caret: Int)?
    func breakUndoCoalescing() { openUndoRun = nil }

    var contentMargin: CGFloat = CanvasMetrics.pageMargin {
        didSet { guard oldValue != contentMargin else { return }; needsLayout = true }
    }

    var showsTableControls: Bool = true {
        didSet { guard oldValue != showsTableControls else { return }; needsDisplay = true }
    }

    var hostPasteFragmentProvider: (() -> [Block]?)?
    var withPasteContext: ((() -> Void) -> Void)?

    func horizontallyScrollableTable(at point: CGPoint) -> TableBlockBox? {
        return boxes.compactMap { $0 as? TableBlockBox }.first { $0.frame.contains(point) && $0.maxScrollX > 0 }
    }

    func handleKey(_ event: NSEvent) -> Bool {
        guard event.keyCode == 36 || event.keyCode == 76 else { return false }
        insertReturn(leavingBlock: event.modifierFlags.contains(.shift))
        return true
    }

    func handleScroll(_ event: NSEvent) -> Bool {
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
            let point = canvasPoint(fromWindow: event.locationInWindow)
            if let table = horizontallyScrollableTable(at: point) {
                let clamped = max(0, min(table.maxScrollX, table.scrollX - event.scrollingDeltaX))
                if clamped != table.scrollX {
                    table.scrollX = clamped
                    table.recompute()
                    needsLayout = true
                    needsDisplay = true
                }
                return true
            }
        }
        return false
    }

    private func autoScrollCaretTableIntoView() {
        guard let index = root.lastNodeIndex(startingAtOrBefore: head),
              let table = boxes[index] as? TableBlockBox,
              table.maxScrollX > 0,
              let loc = table.cellLocation(containing: head) else {
            return
        }
        if table.scrollToReveal(column: loc.column) {
            table.recompute()
            needsLayout = true
            needsDisplay = true
        }
    }

    private var caretTimer: Timer?
    private var caretPresentation: DocumentCaretPresentation?
    var contextualBackgrounds: DocumentBlockBackgroundInk?
    let pullQuoteInk = DocumentPullQuoteInk()

    var pendingFormatToggles: Set<PendingFormatToggle> = []
    var isCollapsedTextCaret: Bool { tableSelection == nil && selFrom == selTo }
    var onSelectionOrFormatChange: (() -> Void)?
    var onCaretMoved: (() -> Void)?
    var onCodeCopied: (() -> Void)?
    var onCodeHeaderClicked: (() -> Void)?

    var syntaxHighlighter: ((String, String, @escaping ([RichTextSyntaxToken]?) -> Void) -> Void)?
    var syntaxHighlightCache: [CodeHighlightSpec: CachedSyntaxHighlight] = [:]
    var inFlightSyntaxHighlightSpecs: [CodeHighlightSpec: String] = [:]
    var syntaxHighlightPaletteToken: String = richTextSyntaxPaletteToken(.default)
    var syntaxHighlightDebounceInterval: TimeInterval = 0.3
    var pendingSyntaxHighlightWork: DispatchWorkItem?
    var codeHighlightRepaintCount: Int = 0
    var buttonEditRequested: ((_ button: ButtonRef, _ isBlockPill: Bool, _ completion: @escaping (ButtonRef?) -> Void) -> Void)? {
        didSet { stampButtonRowAffordances() }
    }

    func currentCaretRect() -> CGRect { caretRect(forGlobal: head) }

    private var clipViewBoundsObserver: NSObjectProtocol?
    private weak var observedClipView: NSClipView?

    init(mapper: AttributedStringMapper = AttributedStringMapper()) {
        self.mapper = mapper
        self.editorAppearance = mapper.appearance
        view = LoomView(document: LoomCore.Document(nodes: [Node(kind: .spacer)]), trust: .app, usesContextInk: true)
        ownUndoManager.levelsOfUndo = 100
        view.backgroundToken = "clear"
        view.usesAppKitAccessibility = true
        view.documentTextInput = self
        view.onKeyboardFocus = { [weak self] focused in self?.focusChanged(focused) }
        view.onHostLayout = { [weak self] in self?.layout() }
        view.onHostPrimaryPointer = { [weak self] event, _ in self?.handlePointer(event) == true }
        view.onHostScrollWheel = { [weak self] event in self?.handleScroll(event) == true }
        view.onWindowChange = { [weak self] change in
            guard case .attachment = change else { return }
            self?.updateScrollBoundsObserver()
            self?.updateEmojiWindowObservers()
            self?.refreshCaretPresentation()
            self?.refreshContextualPaint()
        }
        view.onHostHide = { [weak self] in self?.cullEmojiLayers() }
        view.onHostUnhide = { [weak self] in
            self?.cullEmojiLayers()
            self?.refreshContextualPaint()
        }
        view.onHostAppearanceChange = { [weak self] in
            guard let self else { return }
            prepareContextualBlockBackgrounds()
            refreshTableSelectionInk()
            refreshCaretPresentation()
            refreshContextualPaint()
        }
    }

    private func updateScrollBoundsObserver() {
        let clipView = view.enclosingScrollView?.contentView
        if clipView === observedClipView {
            return
        }
        if let observer = clipViewBoundsObserver {
            NotificationCenter.default.removeObserver(observer)
            clipViewBoundsObserver = nil
        }
        observedClipView = clipView
        guard let clipView else { return }
        clipView.postsBoundsChangedNotifications = true
        clipViewBoundsObserver = NotificationCenter.default.addObserver(
            forName: NSClipView.boundsDidChangeNotification,
            object: clipView,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.cullEmojiLayers()
            self.cullMediaBlockViews()
            if !self.projectedViewport.contains(self.view.visibleRect) { self.refreshContextualPaint() }
        }
    }

    private var emojiWindowObservers: [NSObjectProtocol] = []
    private weak var observedEmojiWindow: NSWindow?

    private func updateEmojiWindowObservers() {
        let target = emojiLayerProvider == nil ? nil : window
        if target !== observedEmojiWindow {
            let center = NotificationCenter.default
            emojiWindowObservers.forEach { center.removeObserver($0) }
            emojiWindowObservers = []
            observedEmojiWindow = target
            if let target {
                emojiWindowObservers = [Platform.current.application.notification(.windowDidBecomeKey), Platform.current.application.notification(.windowDidResignKey), Platform.current.application.notification(.windowDidResize)].map { name in
                    center.addObserver(forName: name, object: target, queue: nil) { [weak self] _ in self?.cullEmojiLayers() }
                }
            }
        }
        cullEmojiLayers()
    }

    deinit {
        emojiWindowObservers.forEach { NotificationCenter.default.removeObserver($0) }
        if let observer = clipViewBoundsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        for hosted in mediaBlockViews.values { mediaBlockViewWillRemove?(hosted) }
        for hosted in mediaGroupTileViews.values { mediaBlockViewWillRemove?(hosted) }
        for hosted in mediaControlsViews.values { hosted.view.removeFromSuperview() }
        caretTimer?.invalidate()
    }

    func setBlocks(_ blocks: [Block], width: CGFloat) {
        setModelBlocks(blocks.map { .core($0) }, width: width)
    }

    func setModelBlocks(_ blocks: [CanvasModelBlock], width: CGFloat) {
        unmark()
        rebuildBoxes(blocks, width: width)
    }

    private func rebuildBoxes(_ blocks: [CanvasModelBlock], width: CGFloat) {
        if width > 0 { lastLayoutWidth = width }
        breakUndoCoalescing()
        boxes = blocks.compactMap { modelBlock -> CanvasBlock? in
            switch modelBlock {
            case .core(let block):
                return makeBox(for: block, mapper: mapper, width: width)
            case .media(let m):
                return MediaBlockBox(media: m, mapper: mapper, width: width)
            case .mediaGroup(let g):
                let box = MediaGroupBlockBox(group: g, mapper: mapper, width: width)
                box.mosaicProvider = mediaGroupMosaic
                return box
            }
        }
        recomputeSpans()
        anchor = min(anchor, documentSize); head = min(head, documentSize)
        recomputeDocumentHasSpoilers()
        reapplyCachedSyntaxHighlights()
        scheduleSyntaxHighlightPass()
        invalidateIntrinsicContentSize(); needsLayout = true; needsDisplay = true
    }

    func setOutgoingBlocks(_ blocks: [RichTextOutgoingBlock], width: CGFloat) {
        let model: [CanvasModelBlock] = blocks.compactMap { block in
            switch block {
            case .paragraph, .table, .code, .pullQuote, .blockQuote, .buttonRow:
                return block.coreBlock.map(CanvasModelBlock.core)
            case let .media(kind, mediaID, caption, spoiler):
                guard let k = MediaKind(rawValue: kind) else { return nil }
                return .media(MediaBlock(id: BlockID.generate(), kind: k, mediaID: mediaID, caption: caption, spoiler: spoiler))
            case let .mediaGroup(kind, mediaIDs, caption, spoilers):
                guard let k = MediaGroupKind(rawValue: kind) else { return nil }
                return .mediaGroup(MediaGroupBlock(id: BlockID.generate(), kind: k, mediaIDs: mediaIDs, caption: caption, spoilers: spoilers))
            }
        }
        setModelBlocks(model.isEmpty ? [.core(.paragraph(ParagraphBlock(id: BlockID.generate())))] : model, width: width)
    }

    func currentModelBlocks() -> [CanvasModelBlock] { boxes.map { $0.currentModelBlock() } }

    func currentBlocks() -> [Block] {
        currentModelBlocks().compactMap { if case .core(let b) = $0 { return b } else { return nil } }
    }

    func outgoingBlocks() -> [RichTextOutgoingBlock] {
        currentModelBlocks().compactMap { block in
            switch block {
            case .core(let core):
                return RichTextOutgoingBlock(core: core)
            case .media(let m):
                return .media(kind: m.kind.rawValue, mediaID: m.mediaID, caption: m.caption, spoiler: m.spoiler)
            case .mediaGroup(let g):
                return .mediaGroup(kind: g.kind.rawValue, mediaIDs: g.mediaIDs, caption: g.caption, spoilers: g.spoilers)
            }
        }
    }

    func recomputeSpans() {
        documentSize = root.recompute(baseOffset: 0)
        for case let t as TableBlockBox in boxes { t.recompute() }
        for case let bq as BlockQuoteBox in boxes { bq.recompute() }
        stampButtonRowAffordances()
    }

    func recomputeSpans(afterEditing box: CanvasBlock) {
        if box is BlockBox, let editedIndex = root.boxes.firstIndex(where: { $0 === box }) {
            var pos = box.nodeStart - 1
            for index in editedIndex ..< root.boxes.count {
                let current = root.boxes[index]
                let expectedStart = pos + 1
                if current.nodeStart != expectedStart {
                    current.nodeStart = expectedStart
                    if let t = current as? TableBlockBox {
                        t.recompute()
                    } else if let bq = current as? BlockQuoteBox {
                        bq.recompute()
                    }
                }
                pos += current.nodeSize
            }
            documentSize = pos
        } else {
            recomputeSpans()
        }
    }

    func stampButtonRowAffordances() {
        let shows = buttonEditRequested != nil
        forEachButtonRow { $0.showsMenuAffordance = shows }
    }

    func allLeafRegions() -> [LeafTextRegion] { root.leafRegions() }

    func forEachTextRange(from: Int, to: Int, _ visit: (LeafTextRegion, Range<Int>) -> Void) {
        guard from < to else { return }
        let first = root.lastNodeIndex(startingAtOrBefore: from) ?? 0
        for index in first ..< boxes.count {
            let box = boxes[index]
            if box.nodeStart >= to { break }
            for region in box.leafRegions() {
                if let range = region.localRange(from: from, to: to) { visit(region, range) }
            }
        }
    }

    func leafRegion(containingGlobal pos: Int) -> (region: LeafTextRegion, local: Int)? {
        guard let index = root.lastNodeIndex(startingAtOrBefore: pos) else { return nil }
        for r in boxes[index].leafRegions() where pos >= r.globalStart && pos <= r.globalStart + r.length {
            return (r, pos - r.globalStart)
        }
        return nil
    }

    func isCodeLanguagePosition(_ pos: Int) -> Bool {
        guard let ref = leafRegion(containingGlobal: pos)?.region.ref else { return false }
        if case .codeLanguage = ref { return true }
        return false
    }

    func boxIndex(of box: CanvasBlock) -> Int? { boxes.firstIndex { $0 === box } }

    var documentSizeValue: Int { documentSize }

    func setParagraphsWidthIfNeeded(_ width: CGFloat) {
        let content = max(width - contentMargin * 2, 1)
        guard let first = boxes.first, abs(first.frame.width - content) > 0.5 || first.frame.width == 0 else { return }
        for box in boxes { box.setWidth(content) }
        recomputeSpans()
        needsLayout = true
    }

    func layout() {
        updateScrollBoundsObserver()
        if bounds.width > 0 { lastLayoutWidth = bounds.width }
        for case let media as MediaControlsProviding in boxes { media.contentMargin = contentMargin }
        let contentHeight = root.layout(origin: CGPoint(x: contentMargin, y: 0),
                                        width: max(bounds.width - contentMargin * 2, 1))
        for case let t as TableBlockBox in boxes { t.recompute() }
        for case let bq as BlockQuoteBox in boxes { bq.recompute() }
        refreshTableSelectionInk()
        if let overlay = _emojiOverlay, overlay.frame != bounds { overlay.frame = bounds }
        syncEmojiViews()
        if let overlay = _spoilerOverlay, overlay.frame != bounds { overlay.frame = bounds }
        syncSpoilers()
        if let host = _mediaBlockHost, host.frame != bounds { host.frame = bounds }
        syncMediaBlockViews()
        syncMediaGroupViews()
        prepareContextualBlockBackgrounds()
        if abs(contentHeight - lastReportedContentHeight) > 0.5 {
            lastReportedContentHeight = contentHeight
            onContentSizeChange?()
        }
        refreshCaretPresentation()
        refreshContextualPaint()
    }

    var documentHeight: CGFloat { root.currentHeight }

    func invalidateIntrinsicContentSize() {
        onContentSizeChange?()
    }

    private func refreshContextualPaint() {
        guard !bounds.isEmpty else { return }
        let visible = view.visibleRect.isEmpty ? bounds : view.visibleRect
        let viewport = CGRect(x: bounds.minX, y: visible.minY - 80, width: bounds.width, height: visible.height + 160)
        projectedViewport = viewport
        effectiveAppearance.performAsCurrentDrawingAppearance {
            var paint = blockquotePaint(in: viewport)
            if selFrom != selTo {
                let focused = window?.firstResponder === view
                let color = focused ? editorAppearance.selectionFocused : editorAppearance.selectionUnfocused
                let rectangles = selectionRects(globalFrom: selFrom, globalTo: selTo).filter { $0.intersects(viewport) }
                paint.append(contentsOf: rectangles.map { .fill(.rect($0), .appKit(color)) })
            }
            paint.append(contentsOf: root.contextualPaint(in: viewport))
            if let range = markedTextState?.range {
                let segments = selectionRects(globalFrom: range.location, globalTo: NSMaxRange(range))
                if let mark = markedTextPresentation.paint(size: bounds.size, segments: segments, viewport: viewport,
                                                            color: editorAppearance.defaultForeground.cgColor) {
                    paint.append(mark)
                }
            }
            paint.append(contentsOf: listMarkerPaint(in: viewport))
            if let outline = tableSelectionOutlinePaint { paint.append(outline) }
            if let handles = tableHandlePaint() { paint.append(handles) }
            if let knobs = tableResizeKnobPaint { paint.append(knobs) }
            paint.append(contentsOf: placeholderPaint(in: viewport))
            view.setContextualPaint(.group(paint))
        }
    }

    func selectionRects(globalFrom: Int, globalTo: Int) -> [CGRect] {
        var rects: [CGRect] = []
        forEachTextRange(from: globalFrom, to: globalTo) { r, range in
            for seg in r.layout.selectionRects(start: range.lowerBound, end: range.upperBound) {
                rects.append(seg.offsetBy(dx: r.canvasOrigin.x, dy: r.canvasOrigin.y))
            }
        }
        return rects
    }

    func closestGlobalPosition(to point: CGPoint) -> Int { root.closestPosition(toCanvasPoint: point) }

    func isGapPosition(_ pos: Int) -> Bool {
        imageBox(atGap: pos) != nil
    }

    func imageBox(atGap pos: Int) -> (box: MediaBlockBox, index: Int)? {
        guard let index = root.lastNodeIndex(startingAtOrBefore: pos) else { return nil }
        let box = boxes[index]
        guard box.nodeStart == pos, let media = box as? MediaBlockBox else { return nil }
        return (media, index)
    }

    func setCaret(global pos: Int) {
        clearTableSelection()
        pendingFormatToggles.removeAll()
        anchor = pos; head = pos
        needsDisplay = true; notifySelectionChanged()
    }

    func setSelectionHead(global pos: Int) {
        clearTableSelection()
        pendingFormatToggles.removeAll()
        head = pos
        needsDisplay = true; notifySelectionChanged()
    }

    func notifySelectionChanged(caretMoved: Bool = true) {
        if !isUpdatingTextInput {
            unmark()
        }
        view.inputContext?.invalidateCharacterCoordinates()
        restartCaretBlink()
        syncSpoilerSelection()
        updateMediaSelectionHighlight()
        if tableSelection != nil { refreshTableSelectionInk() }
        onSelectionOrFormatChange?()
        postAccessibilitySelectionChanged()
        if caretMoved {
            autoScrollCaretTableIntoView()
            onCaretMoved?()
        }
    }

    private func refreshCaretPresentation(blink: String? = nil) {
        guard let caretPresentation, let layer = view.layer else { return }
        let focused = window?.firstResponder === view
        var color = NSColor.clear.cgColor
        view.effectiveAppearance.performAsCurrentDrawingAppearance { color = editorAppearance.caretColor.cgColor }
        caretPresentation.update(in: layer, bounds: bounds, rect: caretRect(forGlobal: head), color: color,
                                 focused: focused, collapsed: selFrom == selTo, tableSelected: tableSelection != nil, blink: blink)
    }

    func startCaretBlink() {
        if caretPresentation == nil { caretPresentation = DocumentCaretPresentation(window: window) }
        caretTimer?.invalidate()
        caretTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.refreshCaretPresentation(blink: "tick")
        }
        refreshCaretPresentation(blink: "start")
    }

    func stopCaretBlink() {
        caretTimer?.invalidate()
        caretTimer = nil
        refreshCaretPresentation(blink: "stop")
    }

    func restartCaretBlink() { if window?.firstResponder === view { startCaretBlink() } }

    private func focusChanged(_ focused: Bool) {
        if focused {
            startCaretBlink()
        } else {
            stopCaretBlink()
            clearTableSelection()
            isDraggingText = false
            draggingTableKnob = nil
            breakUndoCoalescing()
        }
        needsDisplay = true
        DispatchQueue.main.async { [weak self] in self?.refreshCaretPresentation() }
    }
}
