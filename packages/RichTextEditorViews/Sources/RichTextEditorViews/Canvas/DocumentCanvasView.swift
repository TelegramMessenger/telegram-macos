#if os(macOS)
import Colors; import Foundation; import LoomCore; import LoomUI; import PlatformServices
import struct RichTextEditorCore.Document
import RichTextEditorCore

@available(macOS 12, *)
final class DocumentCanvasSession: DocumentEditor {
    let view: LoomView
    private var projectedViewport = CGRect.null

    var bounds: NSRect { view.bounds }
    override var hostWidth: CGFloat { view.bounds.width }
    var frame: NSRect {
        get { view.frame }
        set { view.frame = newValue }
    }
    var window: LoomHostWindow? { view.window }
    override var needsLayout: Bool {
        get { view.needsLayout }
        set { view.needsLayout = newValue }
    }
    override var needsDisplay: Bool {
        get { view.needsDisplay }
        set {
            if newValue { refreshContextualPaint() } else { view.needsDisplay = false }
        }
    }

    func setFrameSize(_ size: NSSize) { view.setFrameSize(size) }
    func layoutSubtreeIfNeeded() { view.layoutSubtreeIfNeeded() }
    func canvasPoint(fromWindow point: NSPoint) -> NSPoint { view.convert(point, from: nil) }
    func windowPoint(fromCanvas point: CGPoint) -> CGPoint { view.convert(point, to: nil) }

    private let markedInk = DocumentInk<DocumentMarkedText>()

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
    var mediaGroupTileProvider: (_ mediaID: String, _ spoiler: Bool, _ size: CGSize) -> HostedMediaBlock? = { _, _, _ in nil }
    var mediaGroupSliderUpdateProvider: ((_ mediaIDs: [String], _ spoilers: [Bool], _ width: CGFloat, _ current: HostedMediaBlock?) -> HostedMediaBlock?)?
    var mediaControlsProvider: ((MediaControlsContext) -> HostedMediaControls?)? { didSet { needsLayout = true } }
    var contextMenuRequested: ((_ location: NSPoint, _ media: EditorMediaContext?, _ hasSelection: Bool, _ event: PlatformInputEvent) -> Bool)?
    var menuPresenter: ((RichTextEditorMenuRequest) -> Void)?
    var selectionActions = EditorSelectionActions()
    var mediaGroupTileViews: [String: HostedMediaBlock] = [:]
    var mediaControlsViews: [String: HostedMediaControls] = [:]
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

    private var lastReportedContentHeight: CGFloat = -1

    let tableControls = DocumentInk<DocumentTableControls>()
    var isDraggingText = false
    var draggingTableKnob: TableRangeEnd?
    var textDragOrigin: CGPoint?
    var showsTableControls: Bool = true {
        didSet { guard oldValue != showsTableControls else { return }; needsDisplay = true }
    }

    func horizontallyScrollableTable(at point: CGPoint) -> TableBlockBox? {
        return boxes.compactMap { $0 as? TableBlockBox }.first { $0.frame.contains(point) && $0.maxScrollX > 0 }
    }

    @_implements(LoomDocumentTextInput, handleKey(_:))
    func handleDocumentKey(_ event: some LoomInputEvent) -> Bool {
        guard LoomView.keyName(event) == "return" else { return false }
        insertReturn(leavingBlock: event.eventModifiers.contains(.shift))
        return true
    }

    func handleScroll(_ event: PlatformInputEvent) -> Bool {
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

    private var caretTimer: Timer?
    private var caretBeat = -1
    private var caretFrame = CGRect.null
    private let caretInk = DocumentInk<DocumentCaret>()
    private var canvasPaint: LoomContextPaint = .group([])
    var documentTheme = LoomTheme.light
    var documentThemeSource: (editor: EditorAppearance, host: AnyObject)?
    let decorations = (quotes: DocumentInk<DocumentDecorations>(), code: DocumentInk<DocumentDecorations>(),
                       marks: DocumentInk<DocumentDecorations>(), hints: DocumentInk<DocumentDecorations>())
    var decoratedBoxes: [CanvasBlock] = []

    var onCodeCopied: (() -> Void)?
    var onCodeHeaderClicked: (() -> Void)?

    private var clipViewBoundsObserver: NSObjectProtocol?
    private weak var observedClipView: AnyObject?

    override init(mapper: AttributedStringMapper = AttributedStringMapper()) {
        view = LoomView(document: LoomCore.Document(nodes: [Node(kind: .spacer)]), trust: .app, usesContextInk: true)
        super.init(mapper: mapper)
        view.backgroundToken = "clear"
        view.usesAppKitAccessibility = true
        view.documentTextInput = self
        view.onKeyboardFocus = { [weak self] focused in self?.focusChanged(focused) }
        view.onHostLayout = { [weak self] in self?.layout() }
        view.onHostPrimaryPointer = { [weak self] event, _ in (event as? PlatformInputEvent).map { self?.handlePointer($0) == true } ?? false }
        view.onHostScrollWheel = { [weak self] event in (event as? PlatformInputEvent).map { self?.handleScroll($0) == true } ?? false }
        view.onWindowChange = { [weak self] change in
            guard case .attachment = change else { return }
            self?.updateScrollBoundsObserver()
            self?.updateEmojiWindowObservers()
            self?.refreshContextualPaint()
        }
        view.onHostHide = { [weak self] in self?.cullEmojiLayers() }
        view.onHostUnhide = { [weak self] in
            self?.cullEmojiLayers()
            self?.refreshContextualPaint()
        }
        view.onHostAppearanceChange = { [weak self] in self?.refreshContextualPaint() }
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
            forName: Notification.Name("NSViewBoundsDidChangeNotification"),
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
    private weak var observedEmojiWindow: LoomHostWindow?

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

    func layout() {
        updateScrollBoundsObserver()
        let contentHeight = layoutBlocks()
        if let overlay = _emojiOverlay, overlay.frame != bounds { overlay.frame = bounds }
        syncEmojiViews()
        if let overlay = _spoilerOverlay, overlay.frame != bounds { overlay.frame = bounds }
        syncSpoilers()
        if let host = _mediaBlockHost, host.frame != bounds { host.frame = bounds }
        syncMediaBlockViews()
        syncMediaGroupViews()
        if abs(contentHeight - lastReportedContentHeight) > 0.5 {
            lastReportedContentHeight = contentHeight
            onContentSizeChange?()
        }
        refreshContextualPaint()
    }

    override func appearanceDidChange() { view.layer?.backgroundColor = .clear }
    override func takeFocus() { view.window?.makeFirstResponder(view) }
    override func discardMarkedText() { view.inputContext?.discardMarkedText() }

    override func recomputeDocumentHasSpoilers() {
        spoilerSelection = nil
        super.recomputeDocumentHasSpoilers()
    }

    override func selectionWillBeReported() {
        view.inputContext?.invalidateCharacterCoordinates()
        restartCaretBlink()
        syncSpoilerSelection()
        updateMediaSelectionHighlight()
    }

    override func postAccessibilitySelectionChanged() {
        Platform.current.accessibility.textChanged(in: view, selection: true)
    }

    override func postAccessibilityValueChanged() {
        Platform.current.accessibility.textChanged(in: view, selection: false)
    }

    override func dropHostedMedia(_ block: String, tile: Int?, controls: Bool) {
        if let tile { invalidateGroupTile("\(block)#\(tile)") } else { invalidateSingleMedia(block) }
        if controls { invalidateMediaControls(block) }
    }

    override func syncHostedMedia() {
        syncMediaBlockViews()
        syncMediaGroupViews()
    }

    private func refreshContextualPaint() {
        guard !bounds.isEmpty else { return }
        let visible = view.visibleRect.isEmpty ? bounds : view.visibleRect
        let viewport = CGRect(x: bounds.minX, y: visible.minY - 80, width: bounds.width, height: visible.height + 160)
        projectedViewport = viewport
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            refreshDocumentTheme()
            prepareDecorations(in: viewport)
            var paint = [decorations.quotes.paint, decorations.code.paint]
            if selFrom != selTo {
                let focused = window?.focusTarget === view
                let color = focused ? editorAppearance.selectionFocused : editorAppearance.selectionUnfocused
                let rectangles = selectionRects(globalFrom: selFrom, globalTo: selTo).filter { $0.intersects(viewport) }
                paint.append(contentsOf: rectangles.map { .fill(.rect($0), .coreGraphics(color.cgColor)) })
            }
            paint.append(contentsOf: root.contextualPaint(in: viewport))
            paint += [decorations.marks.paint, decorations.hints.paint]
            if let range = markedTextState?.range {
                let segments = selectionRects(globalFrom: range.location, globalTo: NSMaxRange(range))
                paint.append(markedInk.prepare(.init(segments: segments.map(DocumentFrame.init), viewport: DocumentFrame(viewport)),
                                               size: bounds.size, theme: documentTheme))
            }
            if let controls = tableControlsPaint() { paint.append(controls) }
            canvasPaint = .group(paint)
        }
        refreshCaret(invalidating: bounds)
    }

    private func refreshCaret(invalidating dirty: CGRect? = nil) {
        guard !bounds.isEmpty else { return }
        let frame = caretRect(forGlobal: head)
        let caret = caretInk.prepare(.init(frame: DocumentFrame(frame), anchor: anchor, head: head, focused: window?.focusTarget === view,
                                           tableSelected: tableSelection != nil, beat: caretBeat), size: bounds.size, theme: documentTheme)
        view.setContextualPaint(.group([canvasPaint, caret]), invalidating: dirty ?? caretFrame.union(frame).insetBy(dx: -1, dy: -1))
        caretFrame = frame
    }

    func startCaretBlink() {
        caretTimer?.invalidate()
        caretTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.caretBeat += 1
            self?.refreshCaret()
        }
        caretBeat = 0
        refreshCaret()
    }

    func stopCaretBlink() {
        caretTimer?.invalidate()
        caretTimer = nil
        caretBeat = -1
        refreshCaret()
    }

    func restartCaretBlink() { if window?.focusTarget === view { startCaretBlink() } }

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
        DispatchQueue.main.async { [weak self] in self?.refreshCaret() }
    }
}

@available(macOS 12, *)
extension DocumentCanvasSession: LoomDocumentTextInput {}
#endif
