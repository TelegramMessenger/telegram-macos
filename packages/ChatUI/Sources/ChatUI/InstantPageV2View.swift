import Cocoa
import TelegramCore
import Postbox
import TGUIKit
import TelegramMedia
import InputTextView
import InstantPageRendering
import MessageUtils
import Strings
import TelegramContext
import InlineStickers
import TelegramMediaUtils
import TelegramUtils
import TelegramTheme
import InlineStickerLayer
import InputView

private final class InstantPageV2DetailsChevronLayer: CALayer {
    static let size = CGSize(width: 18.0, height: 18.0)

    private static let animationKeyPath = "flipScale"

    @NSManaged private var flipScale: CGFloat

    var color: NSColor {
        didSet {
            if oldValue != self.color {
                self.setNeedsDisplay()
            }
        }
    }

    override class func needsDisplay(forKey key: String) -> Bool {
        if key == InstantPageV2DetailsChevronLayer.animationKeyPath {
            return true
        }
        return super.needsDisplay(forKey: key)
    }

    init(color: NSColor, expanded: Bool) {
        self.color = color
        super.init()

        let size = InstantPageV2DetailsChevronLayer.size
        self.bounds = CGRect(origin: .zero, size: size)
        self.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        self.isGeometryFlipped = true
        self.contentsScale = System.backingScale
        self.disableActions()
        self.setModelScale(expanded ? -1.0 : 1.0)
        self.setNeedsDisplay()
    }

    override init(layer: Any) {
        self.color = (layer as? InstantPageV2DetailsChevronLayer)?.color ?? .clear
        super.init(layer: layer)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(in ctx: CGContext) {
        super.draw(in: ctx)
        let center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.scaleBy(x: self.flipScale, y: self.flipScale)
        ctx.translateBy(x: -center.x, y: -center.y)
        ctx.setStrokeColor(self.color.cgColor)
        ctx.setLineWidth(2.0)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.move(to: CGPoint(x: center.x - 5.0, y: center.y + 2.5))
        ctx.addLine(to: CGPoint(x: center.x, y: center.y - 2.5))
        ctx.addLine(to: CGPoint(x: center.x + 5.0, y: center.y + 2.5))
        ctx.strokePath()
        ctx.restoreGState()
    }

    func setExpanded(_ expanded: Bool, animated: Bool, duration: Double) {
        let target: CGFloat = expanded ? -1.0 : 1.0
        if animated {
            let source = self.presentation()?.flipScale
                ?? self.flipScale
            self.setModelScale(target)
            self.animate(
                from: NSNumber(value: Double(source)),
                to: NSNumber(value: Double(target)),
                keyPath: InstantPageV2DetailsChevronLayer.animationKeyPath,
                timingFunction: .spring,
                duration: duration
            )
        } else {
            self.removeAnimation(forKey: InstantPageV2DetailsChevronLayer.animationKeyPath)
            self.setModelScale(target)
            self.setNeedsDisplay()
        }
    }

    private func setModelScale(_ scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.flipScale = scale
        CATransaction.commit()
    }
}

private final class InstantPageV2DetailsHeaderView: View {
    private static let animationDuration: Double = 0.4

    private let chevronLayer: InstantPageV2DetailsChevronLayer
    private(set) var isExpanded: Bool

    init(frame: CGRect, color: NSColor, expanded: Bool) {
        self.chevronLayer = InstantPageV2DetailsChevronLayer(color: color, expanded: expanded)
        self.isExpanded = expanded
        super.init(frame: frame)
        self.wantsLayer = true
        self.layer?.backgroundColor = NSColor.clear.cgColor
        self.layer?.addSublayer(self.chevronLayer)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    func update(frame: CGRect, color: NSColor, center: CGPoint, expanded: Bool) {
        self.frame = frame
        self.chevronLayer.color = color
        self.chevronLayer.position = center
        self.setExpanded(expanded, animated: false)
    }

    func setExpanded(_ expanded: Bool, animated: Bool) {
        guard self.isExpanded != expanded else { return }
        self.isExpanded = expanded
        self.chevronLayer.setExpanded(
            expanded,
            animated: animated,
            duration: InstantPageV2DetailsHeaderView.animationDuration
        )
    }
}

public final class InstantPageV2View: View, NSViewToolTipOwner, HorizontalScrollConsuming {

    private enum InteractiveTarget {
        case button(InstantPageInlineButtonAttachment)
        case link(InstantPageUrlItem)
        case unsupported(InstantPageV2UnsupportedItem)
    }

    public func consumesHorizontalScroll(atWindowPoint windowPoint: NSPoint) -> Bool {
        let local = self.convert(windowPoint, from: nil)
        guard let i = self.tableIndex(at: local), i < self.tableScrollOffsets.count else { return false }
        return self.tableMaxOffset(i) > 0
    }


    public func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        // A button pill first: hovering it reveals the URL it would open (external links especially) —
        // a pill's label hides its destination the way a text link's label does.
        if case let .button(attachment)? = self.interactiveTarget(at: point),
           let url = InstantPageV2View.buttonTooltipURL(attachment.button.action) {
            return url.removingPercentEncoding?.prefixWithDots(70) ?? url
        }
        if let link = self.linkItem(at: point) {
            if link.tonAddress != nil {
                return ""
            }
            // Peer mentions carry an internal `tg://user?id=` URL; show the visible name instead.
            if link.url.hasPrefix("tg://user?id="), let text = self.linkDisplayText(at: point) {
                return text
            }
            return link.url.removingPercentEncoding?.prefixWithDots(70) ?? link.url
        }
        return ""
    }

    /// The destination a button tooltip should disclose: `.url` / `.urlAuth` open a link and
    /// `.openWebView` loads one — other actions (callback, copy, disabled…) have no URL to preview.
    private static func buttonTooltipURL(_ action: ReplyMarkupButtonAction) -> String? {
        switch action {
        case let .url(url): return url
        case let .urlAuth(url, _): return url
        case let .openWebView(url, _): return url
        default: return nil
        }
    }

    private var codeHighlights: [InstantPageCodeHighlight] = [] {
        didSet {
            let current = Set(self.codeHighlights.map(ObjectIdentifier.init))
            for highlight in oldValue where !current.contains(ObjectIdentifier(highlight)) {
                highlight.removeObserver(owner: self)
            }
        }
    }
    private var codeHighlightRefreshPending = false
    private var codeHighlightObserver: NSObjectProtocol?
    private var currentLayout: InstantPageV2Layout?
    private var currentTheme: InstantPageTheme?

    private var detailsBodies: [Int: InstantPageV2View] = [:]
    private var mediaViews: [Int: ChatMediaContentView] = [:]
    private var slideshowViews: [Int: InstantPageV2SlideshowView] = [:]

    private var thinkingViews: [Int: InstantPageV2ThinkingView] = [:]
    private var thinkingViewsByItemIndex: [Int: InstantPageV2ThinkingView] = [:]

    public var mediaContentConfig: ((Media, CGSize, Int, Bool) -> (parent: Message, parameters: ChatMediaLayoutParameters)?)?
    private var detailsHeaders: [Int: InstantPageV2DetailsHeaderView] = [:]

    private var inkViews: [InvisibleInkDustView] = []
    private var spoilersRevealed: Bool = false
    private var revealedMediaIndices: Set<Int> = []

    public var context: (any AccountContextProtocol)? {
        didSet {
            if context !== oldValue, let layout = self.currentLayout, let theme = self.currentTheme {
                self.reconcileSubviews(layout: layout, theme: theme)
            }
        }
    }

    private var inlineStickerItemViews: [InlineStickerItemLayer.Key: InlineStickerItemLayer] = [:]
    private let emojiContainer: View = View()
    private var tableEmojiContainers: [Int: View] = [:]
    private var isLite: Bool = false

    private var tableScrollOffsets: [CGFloat] = []
    private var tableScrollerDrag: (index: Int, startMouseX: CGFloat, startOffset: CGFloat)?

    private var hasLocalSelection: Bool = false
    public var canCopy: Bool = true

    public var selectionColor: NSColor?

    public var openMedia: ((InstantPageMedia) -> Void)?
    public var openUrl: ((InstantPageUrlItem, _ confirm: Bool) -> Void)?
    public var buttonTapped: ((InstantPageButton) -> Void)?
    public var unsupportedTapped: (() -> Void)?

    fileprivate var pressedUnsupported: Bool = false

    fileprivate var pressedButtonAttachment: InstantPageInlineButtonAttachment? {
        didSet {
            if oldValue !== self.pressedButtonAttachment {
                oldValue?.isPressed = false
                self.pressedButtonAttachment?.isPressed = true
                self.needsDisplay = true
                self.setThinkingContentNeedsDisplay()
            }
        }
    }

    private var cursorTrackingArea: NSTrackingArea?

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.layer?.masksToBounds = false
        self.emojiContainer.userInteractionEnabled = false
        self.emojiContainer.frame = self.bounds
        self.emojiContainer.layer?.masksToBounds = false
        self.emojiContainer.layerContentsRedrawPolicy = .never
        self.emojiContainer.isEventLess = true
        self.addSubview(self.emojiContainer)
        self.codeHighlightObserver = NotificationCenter.default.addObserver(forName: instantPageCodeHighlightDidUpdate, object: nil, queue: .main) { [weak self] notification in
            guard let keys = notification.object as? Set<InstantPageCodeHighlightKey> else {
                return
            }
            self?.refreshCodeHighlights(keys: keys)
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        self.updateInlineEmojiObservers()
        self.updateInlineEmojiPlayback()
    }

    public override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        self.updateInlineEmojiObservers()
        self.updateInlineEmojiPlayback()
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        self.emojiContainer.frame = self.bounds
    }

    private weak var _observedWindow: NSWindow?
    private weak var _observedContentView: NSView?
    private weak var _observedDocumentView: NSView?
    private var _observersRegistered: Bool = false

    private func updateInlineEmojiObservers() {
        guard let w = self.window else { return }
        let cv = self.enclosingScrollView?.contentView
        let dv = self.enclosingScrollView?.documentView
        if _observersRegistered && _observedWindow === w && _observedContentView === cv && _observedDocumentView === dv {
            return
        }
        let center = NotificationCenter.default
        if _observersRegistered {
            center.removeObserver(self)
        }
        center.addObserver(self, selector: #selector(updateInlineEmojiPlayback), name: NSWindow.didBecomeKeyNotification, object: w)
        center.addObserver(self, selector: #selector(updateInlineEmojiPlayback), name: NSWindow.didResignKeyNotification, object: w)
        if let cv = cv {
            center.addObserver(self, selector: #selector(updateInlineEmojiPlayback), name: NSView.boundsDidChangeNotification, object: cv)
        }
        if let dv = dv {
            center.addObserver(self, selector: #selector(updateInlineEmojiPlayback), name: NSView.frameDidChangeNotification, object: dv)
        }
        center.addObserver(self, selector: #selector(updateInlineEmojiPlayback), name: NSView.frameDidChangeNotification, object: self)
        _observedWindow = w
        _observedContentView = cv
        _observedDocumentView = dv
        _observersRegistered = true
    }

    deinit {
        if let codeHighlightObserver {
            NotificationCenter.default.removeObserver(codeHighlightObserver)
        }
        NotificationCenter.default.removeObserver(self)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = self.cursorTrackingArea {
            self.removeTrackingArea(existing)
            self.cursorTrackingArea = nil
        }
        let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect, .cursorUpdate]
        let area = NSTrackingArea(rect: self.bounds, options: options, owner: self, userInfo: nil)
        self.addTrackingArea(area)
        self.cursorTrackingArea = area
    }

    public override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        updateCursor(with: event)
    }

    public override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateCursor(with: event)
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        NSCursor.arrow.set()
    }

    public override func cursorUpdate(with event: NSEvent) {
        updateCursor(with: event)
    }

    public override func mouseDown(with event: NSEvent) {
        let local = self.convert(event.locationInWindow, from: nil)
        let interactiveTarget = self.interactiveTarget(at: local)
        if event.clickCount >= 1, case let .button(attachment)? = interactiveTarget {
            if attachment.isEnabled {
                self.pressedButtonAttachment = attachment
                self.displayIfNeeded()
            }
            return
        }
        if event.clickCount >= 1, self.unsupportedItem(at: local) != nil {
            self.pressedUnsupported = true
            return
        }
        for i in 0..<self.tableScrollOffsets.count {
            guard let rects = self.tableScrollerRects(i) else { continue }
            if rects.track.contains(local) {
                var startOffset = self.tableScrollOffsets[i]
                let onThumb = rects.thumb.contains(local)
                if !onThumb {
                    let trackWidth = rects.track.width - rects.thumb.width
                    let normalized = trackWidth > 0 ? max(0, min(1, (local.x - rects.track.minX - rects.thumb.width / 2) / trackWidth)) : 0
                    startOffset = normalized * self.tableMaxOffset(i)
                    _ = self.setTableScrollOffset(startOffset, at: i)
                }
                self.tableScrollerDrag = (i, local.x, startOffset)
                self.trackScrollerDrag(index: i, startMouseX: local.x, startOffset: startOffset)
                return
            }
        }
        if !self.spoilersRevealed, let layout = self.currentLayout {
            let rects = self.collectSpoilerRects(layout: layout, originInView: .zero)
            if rects.contains(where: { $0.contains(local) }) {
                self.revealSpoilers()
                return
            }
        }
        if self.canCopy, let layout = self.currentLayout {
            if event.clickCount == 2, self.selectWord(at: local, in: layout) {
                return
            }
            if event.clickCount == 3, self.selectParagraph(at: local, in: layout) {
                return
            }
        }
        if self.canCopy, event.clickCount == 1, let layout = self.currentLayout {
            for item in layout.items {
                if case let .codeBlock(block) = item, block.headerHeight > 0 {
                    let headerRect = CGRect(x: block.frame.minX, y: block.frame.minY,
                                            width: block.frame.width, height: block.headerHeight)
                    if headerRect.contains(local) {
                        copyToClipboard(block.textItem.attributedString.string)
                        if let window = self.window as? Window {
                            showModalText(for: window, text: localizedString("Share.Link.Copied"))
                        }
                        return
                    }
                }
            }
        }
        if event.clickCount == 1, case let .link(link)? = interactiveTarget {
            if self.hasLocalSelection {
                self.clearBubbleSelection()
            }
            // A `#` link is an in-page anchor only if the layout actually has that anchor; otherwise
            // (e.g. a `#hashtag`) fall through to normal link handling via openUrl → inApp.
            if link.url.hasPrefix("#"), self.handleAnchorTap(name: String(link.url.dropFirst()), at: local) {
                return
            }
            let confirm = self.isLinkHidden(at: local)
            self.openUrl?(link, confirm)
            return
        }
        if event.clickCount == 1, self.hasLocalSelection {
            self.clearBubbleSelection()
        }
        // Mirror TextView: a click drops any existing selection across all selectable targets.
        selectManager.removeAll()
        super.mouseDown(with: event)
    }

    public override func mouseUp(with event: NSEvent) {
        if self.pressedUnsupported {
            self.pressedUnsupported = false
            let local = self.convert(event.locationInWindow, from: nil)
            if self.unsupportedItem(at: local) != nil {
                self.unsupportedTapped?()
            }
            return
        }
        if let pressed = self.pressedButtonAttachment {
            self.pressedButtonAttachment = nil
            let local = self.convert(event.locationInWindow, from: nil)
            if case let .button(attachment)? = self.interactiveTarget(at: local), attachment === pressed {
                self.buttonTapped?(pressed.button)
            }
            return
        }
        super.mouseUp(with: event)
    }

    private func selectWord(at point: NSPoint, in layout: InstantPageV2Layout) -> Bool {
        guard let hit = self.hitTextItem(at: point) else { return false }
        let textItem = hit.textItem
        let line = hit.line
        let localX = (point.x - hit.textOriginInView.x) - hit.textItem.alignedLineFrame(line).minX
        let charIndex = CTLineGetStringIndexForPosition(line.line, NSMakePoint(localX, 0))
        guard charIndex >= 0, charIndex < textItem.attributedString.length else { return false }
        let range = self.wordRange(in: textItem.attributedString, around: charIndex)
        guard range.length > 0 else { return false }
        self.installLocalSelection(textItem: textItem, range: range)
        return true
    }

    private func selectParagraph(at point: NSPoint, in layout: InstantPageV2Layout) -> Bool {
        guard let hit = self.hitTextItem(at: point) else { return false }
        let textItem = hit.textItem
        let range = NSRange(location: 0, length: textItem.attributedString.length)
        guard range.length > 0 else { return false }
        self.installLocalSelection(textItem: textItem, range: range)
        return true
    }

    private func installLocalSelection(textItem: InstantPageTextItem, range: NSRange) {
        selectManager.removeAll()
        self.applySelectRects(to: textItem, range: range)
        self.hasLocalSelection = true
        self.needsDisplay = true
        self.setThinkingContentNeedsDisplay()
    }

    private struct TextHit {
        let textItem: InstantPageTextItem
        let line: InstantPageTextLine
        let textOriginInView: CGPoint
    }

    private func hitTextItem(at point: NSPoint) -> TextHit? {
        guard let layout = self.currentLayout else { return nil }
        var entities: [LogicalEntity] = []
        collectEntities(layout: layout, originInView: .zero, into: &entities)
        for entity in entities {
            if case let .text(textItem, line) = entity.kind, entity.frameInView.contains(point) {
                return TextHit(textItem: textItem, line: line, textOriginInView: entity.textOriginInView)
            }
        }
        return nil
    }

    /// The visible text of the link run under `point` (e.g. a mention's display name), or nil if the
    /// point isn't over a `.URL`-attributed run.
    private func linkDisplayText(at point: NSPoint) -> String? {
        guard let hit = self.hitTextItem(at: point) else { return nil }
        let line = hit.line
        let localX = (point.x - hit.textOriginInView.x) - hit.textItem.alignedLineFrame(line).minX
        let charIndex = CTLineGetStringIndexForPosition(line.line, NSMakePoint(localX, 0))
        let attr = hit.textItem.attributedString
        guard charIndex >= 0, charIndex < attr.length else { return nil }
        var effectiveRange = NSRange(location: 0, length: 0)
        guard attr.attribute(.URL, at: charIndex, effectiveRange: &effectiveRange) != nil, effectiveRange.length > 0 else { return nil }
        return (attr.string as NSString).substring(with: effectiveRange)
    }

    /// Mirrors `TextView.selectWord`: starts at the clicked character and expands left and right
    /// across alphanumerics + underscore until a non-word boundary. A click on a non-word
    /// character returns an empty range so the caller can fall through.
    private func wordRange(in string: NSAttributedString, around index: Int) -> NSRange {
        let nsString = string.string as NSString
        guard index >= 0, index < nsString.length else { return NSRange(location: 0, length: 0) }
        let initial = nsString.substring(with: NSRange(location: index, length: 1))
        if !isWordCharacter(initial) {
            return NSRange(location: 0, length: 0)
        }
        var lo = index
        var hi = index
        while lo > 0 {
            let prev = nsString.substring(with: NSRange(location: lo - 1, length: 1))
            if isWordCharacter(prev) { lo -= 1 } else { break }
        }
        while hi + 1 < nsString.length {
            let next = nsString.substring(with: NSRange(location: hi + 1, length: 1))
            if isWordCharacter(next) { hi += 1 } else { break }
        }
        return NSRange(location: lo, length: hi - lo + 1)
    }

    private func isWordCharacter(_ ch: String) -> Bool {
        let tidy = ch.trimmingCharacters(in: .alphanumerics)
        return tidy.isEmpty || tidy == "_" || tidy == "\u{FFFD}"
    }

    private func trackScrollerDrag(index: Int, startMouseX: CGFloat, startOffset: CGFloat) {
        guard let window = self.window else {
            self.tableScrollerDrag = nil
            return
        }
        let maxOffset = self.tableMaxOffset(index)
        while let event = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if event.type == .leftMouseUp {
                break
            }
            guard let rects = self.tableScrollerRects(index) else { continue }
            let trackWidth = rects.track.width - rects.thumb.width
            guard trackWidth > 0 else { continue }
            let local = self.convert(event.locationInWindow, from: nil)
            let pixelDelta = local.x - startMouseX
            let normalizedDelta = pixelDelta / trackWidth
            let newOffset = max(0, min(maxOffset, startOffset + normalizedDelta * maxOffset))
            _ = self.setTableScrollOffset(newOffset, at: index)
        }
        self.tableScrollerDrag = nil
        self.needsDisplay = true
        self.refreshTableDependentOverlays()
    }

    private func revealSpoilers() {
        self.spoilersRevealed = true
        for ink in self.inkViews {
            ink.update(revealed: true)
        }
        let toRemove = self.inkViews
        self.inkViews.removeAll()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            for view in toRemove {
                view.removeFromSuperview()
            }
        }
        self.needsDisplay = true
        if let layout = self.currentLayout {
            self.propagateSpoilerReveal(layout: layout)
        }
        self.setThinkingContentNeedsDisplay()
    }

    private func updateCursor(with event: NSEvent) {
        let local = self.convert(event.locationInWindow, from: nil)
        for i in 0..<self.tableScrollOffsets.count {
            if let rects = self.tableScrollerRects(i), rects.track.contains(local) {
                (self.tableScrollerDrag != nil ? NSCursor.closedHand : NSCursor.openHand).set()
                return
            }
        }
        if case let .button(attachment)? = self.interactiveTarget(at: local), !attachment.isEnabled {
            NSCursor.arrow.set()
        } else if self.interactiveTarget(at: local) != nil || self.isPointOverUnrevealedSpoiler(local) {
            NSCursor.pointingHand.set()
        } else if self.isPointOverText(local) {
            NSCursor.iBeam.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    /// The torn band whose "Update" pill is under `point`, if any. Only that pill is the hit area, exactly
    /// like the row in a plain unsupported message — the rest of the band falls through to text handling.
    private func unsupportedItem(at point: NSPoint) -> InstantPageV2UnsupportedItem? {
        if case let .unsupported(item)? = self.interactiveTarget(at: point) {
            return item
        }
        return nil
    }

    private func interactiveTarget(at point: NSPoint) -> InteractiveTarget? {
        guard let layout = self.currentLayout else { return nil }
        return self.findInteractiveTarget(
            in: layout,
            at: point,
            originInView: .zero,
            clipRect: nil
        )
    }

    private func findInteractiveTarget(
        in layout: InstantPageV2Layout,
        at point: NSPoint,
        originInView: CGPoint,
        clipRect: NSRect?
    ) -> InteractiveTarget? {
        for item in layout.items {
            switch item {
            case let .unsupported(item):
                let frame = item.layout.pillRect(in: item.frame).offsetBy(dx: originInView.x, dy: originInView.y)
                if (clipRect.map { $0.contains(point) } ?? true), frame.contains(point) {
                    return .unsupported(item)
                }
            case let .buttonRow(row):
                for entry in row.buttons {
                    let frame = entry.frame.offsetBy(
                        dx: originInView.x + row.frame.minX,
                        dy: originInView.y + row.frame.minY
                    )
                    if (clipRect.map { $0.intersects(frame) } ?? true), frame.contains(point) {
                        return .button(entry.attachment)
                    }
                }
            case let .text(textItem):
                let textOrigin = CGPoint(
                    x: originInView.x + textItem.frame.minX,
                    y: originInView.y + textItem.frame.minY
                )
                if let target = self.findInteractiveTarget(
                    in: textItem.textItem,
                    at: point,
                    textOriginInView: textOrigin,
                    clipRect: clipRect
                ) {
                    return target
                }
            case let .codeBlock(block):
                let textOrigin = CGPoint(
                    x: originInView.x + block.frame.minX + block.textItem.frame.minX,
                    y: originInView.y + block.frame.minY + block.textItem.frame.minY
                )
                if let target = self.findInteractiveTarget(
                    in: block.textItem,
                    at: point,
                    textOriginInView: textOrigin,
                    clipRect: clipRect
                ) {
                    return target
                }
            case let .details(details):
                let textOrigin = CGPoint(
                    x: originInView.x + details.frame.minX + details.titleTextItem.frame.minX,
                    y: originInView.y + details.frame.minY + details.titleTextItem.frame.minY
                )
                if let target = self.findInteractiveTarget(
                    in: details.titleTextItem,
                    at: point,
                    textOriginInView: textOrigin,
                    clipRect: clipRect
                ) {
                    return target
                }
            case let .table(table):
                let tableViewport = NSRect(
                    x: originInView.x + table.frame.minX,
                    y: originInView.y + table.frame.minY,
                    width: table.frame.width,
                    height: table.frame.height
                )
                let tableClip = clipRect.map { $0.intersection(tableViewport) } ?? tableViewport
                guard !tableClip.isNull, tableClip.contains(point) else { continue }

                let scrollX = clipRect == nil ? self.scrollOffset(forTopLevel: table) : 0.0
                let tableMinX = table.frame.minX - scrollX
                if let titleLayout = table.titleSubLayout, let titleFrame = table.titleFrame {
                    let titleOrigin = CGPoint(
                        x: originInView.x + table.frame.minX + titleFrame.minX,
                        y: originInView.y + table.frame.minY + titleFrame.minY
                    )
                    if let target = self.findInteractiveTarget(
                        in: titleLayout,
                        at: point,
                        originInView: titleOrigin,
                        clipRect: tableClip
                    ) {
                        return target
                    }
                }
                let gridOffsetY: CGFloat = table.titleFrame?.height ?? 0.0
                for cell in table.cells {
                    guard let subLayout = cell.subLayout else { continue }
                    let cellOrigin = CGPoint(
                        x: originInView.x + tableMinX + cell.frame.minX,
                        y: originInView.y + table.frame.minY + cell.frame.minY + gridOffsetY
                    )
                    if let target = self.findInteractiveTarget(
                        in: subLayout,
                        at: point,
                        originInView: cellOrigin,
                        clipRect: tableClip
                    ) {
                        return target
                    }
                }
            default:
                break
            }
        }
        return nil
    }

    private func findInteractiveTarget(
        in textItem: InstantPageTextItem,
        at point: NSPoint,
        textOriginInView: CGPoint,
        clipRect: NSRect?
    ) -> InteractiveTarget? {
        guard clipRect.map({ $0.contains(point) }) ?? true else { return nil }
        if textItem.hasButtons {
            for line in textItem.lines where !line.buttonItems.isEmpty {
                let lineFrame = textItem.alignedLineFrame(line)
                for buttonItem in line.buttonItems {
                    let frame = buttonItem.frame
                        .offsetBy(dx: lineFrame.minX + textOriginInView.x, dy: textOriginInView.y)
                    if frame.contains(point) {
                        return .button(buttonItem.attachment)
                    }
                }
            }
        }
        let localPoint = NSPoint(
            x: point.x - textOriginInView.x,
            y: point.y - textOriginInView.y
        )
        if let link = textItem.linkAt(point: localPoint) {
            return .link(link)
        }
        return nil
    }

    private func isPointOverUnrevealedSpoiler(_ point: NSPoint) -> Bool {
        guard !self.spoilersRevealed, let layout = self.currentLayout else { return false }
        for rect in self.collectSpoilerRects(layout: layout, originInView: .zero) {
            if rect.contains(point) { return true }
        }
        return false
    }

    private func isPointOverText(_ point: NSPoint) -> Bool {
        guard let layout = self.currentLayout else { return false }
        var entities: [LogicalEntity] = []
        collectEntities(layout: layout, originInView: .zero, into: &entities)
        for entity in entities {
            if entity.frameInView.contains(point) { return true }
        }
        return false
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func invalidateCodeHighlightPresentation() {
        self.needsDisplay = true
    }

    private func refreshCodeHighlights(keys: Set<InstantPageCodeHighlightKey>? = nil) {
        for highlight in self.codeHighlights where keys?.contains(highlight.key) ?? true {
            highlight.refresh(owner: self) { [weak self, weak highlight] changed in
                guard changed, let self, let highlight,
                      self.codeHighlights.contains(where: { $0 === highlight }),
                      !self.codeHighlightRefreshPending else {
                    return
                }
                self.codeHighlightRefreshPending = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in
                    guard let self else {
                        return
                    }
                    self.codeHighlightRefreshPending = false
                    self.invalidateCodeHighlightPresentation()
                }
            }
        }
    }

    public func update(layout: InstantPageV2Layout, theme: InstantPageTheme) {
        self.currentLayout = layout
        self.currentTheme = theme
        self.codeHighlights = layout.codeHighlights
        self.refreshCodeHighlights()
        self.synchronizeTableScrollOffsets(with: layout)
        self.reconcileSubviews(layout: layout, theme: theme)
        self.needsDisplay = true
    }

    private func setThinkingContentNeedsDisplay() {
        for view in self.thinkingViews.values {
            view.setContentNeedsDisplay()
        }
    }

    /// Hosts the chat's own `ChatMediaContentView` subclasses for top-level photo / video / map /
    /// cover-image items, so they render and open exactly like chat media: photo & video open the
    /// gallery, music/voice play in the player, maps open the map view. The chat-message context
    /// (parent message + gallery parameters) is supplied by `mediaContentConfig`. Audio and the
    /// various embeds that the layout turns into `.mediaPlaceholder` stay grey boxes, matching iOS.
    /// Media nested in tables/details bodies is handled by the respective child views.
    private func reconcileMediaViews(layout: InstantPageV2Layout) {
        guard let context = self.context, let config = self.mediaContentConfig else {
            for (_, view) in self.mediaViews { view.removeFromSuperview() }
            self.mediaViews.removeAll()
            return
        }
        var active: Set<Int> = []
        for item in layout.items {
            let media: Media
            let frame: CGRect
            let index: Int
            let cornerRadius: CGFloat
            let itemSpoiler: Bool
            let isFile: Bool
            switch item {
            case let .mediaImage(m):        media = m.media.media; frame = m.frame; index = m.media.index; cornerRadius = m.cornerRadius; itemSpoiler = m.spoiler; isFile = false
            case let .mediaVideo(m):        media = m.media.media; frame = m.frame; index = m.media.index; cornerRadius = m.cornerRadius; itemSpoiler = m.spoiler; isFile = m.isFile
            case let .mediaMap(m):          media = m.media.media; frame = m.frame; index = m.media.index; cornerRadius = m.cornerRadius; itemSpoiler = false; isFile = false
            default:                        continue
            }
            guard let (parent, parameters) = config(media, frame.size, index, isFile) else { continue }
            // Media spoiler: render the dust until the user taps it (per-item reveal, like the chat's).
            if itemSpoiler, !self.revealedMediaIndices.contains(index) {
                parameters.forceSpoiler = true
                parameters.revealMedia = { [weak self] _ in
                    guard let self = self, let layout = self.currentLayout else { return }
                    self.revealedMediaIndices.insert(index)
                    self.reconcileMediaViews(layout: layout)
                }
            }
            // Measure the parameters' text labels for the hosting width (audio title/duration, file
            // name, etc.) — the standard row item does this in makeContentSize; reconcile must too,
            // or e.g. ChatMusicContentView shows no title/artist. No-op for params without labels.
            _ = parameters.makeLabelsForWidth(frame.size.width)
            active.insert(index)
            let contentClass: ChatMediaContentView.Type
            if isFile, media is TelegramMediaFile {
                contentClass = ChatFileContentView.self
            } else {
                contentClass = ChatLayoutUtils.contentNode(for: media)
            }
            let view: ChatMediaContentView
            if let existing = self.mediaViews[index], existing.isKind(of: contentClass) {
                view = existing
            } else {
                self.mediaViews[index]?.removeFromSuperview()
                view = contentClass.init(frame: frame)
                self.addSubview(view)
                self.mediaViews[index] = view
            }
            // Square corners for full-bleed (bubble) photo/video/collage media — the layout sets the
            // item corner radius to 0 in that case. Must be set before update (it drives the rendered
            // image's corner radii). Maps square themselves via the map params.
            (view as? ChatInteractiveContentView)?.squareCorners = cornerRadius <= 0
            view.update(with: media, size: frame.size, context: context, parent: parent, parameters: parameters, animated: false)
            view.frame = frame
            view.updateLayout(size: frame.size, transition: .immediate)
        }
        for (index, view) in self.mediaViews where !active.contains(index) {
            view.removeFromSuperview()
            self.mediaViews.removeValue(forKey: index)
        }
    }

    private func reconcileSlideshows(layout: InstantPageV2Layout) {
        guard let context = self.context, let config = self.mediaContentConfig else {
            for view in self.slideshowViews.values { view.removeFromSuperview() }
            self.slideshowViews.removeAll()
            return
        }
        var active: Set<Int> = []
        for item in layout.items {
            guard case let .mediaPlaceholder(p) = item, !p.slideshowMedias.isEmpty,
                  let key = p.slideshowMedias.first?.index else { continue }
            active.insert(key)
            let view: InstantPageV2SlideshowView
            if let existing = self.slideshowViews[key] {
                view = existing
            } else {
                view = InstantPageV2SlideshowView(frame: p.frame)
                self.addSubview(view)
                self.slideshowViews[key] = view
            }
            view.frame = p.frame
            view.cornerRadius = p.cornerRadius
            view.configure(medias: p.slideshowMedias, context: context, config: config, size: p.frame.size)
        }
        for (key, view) in self.slideshowViews where !active.contains(key) {
            view.removeFromSuperview()
            self.slideshowViews.removeValue(forKey: key)
        }
    }

    /// Hosts every top-level thinking block in a single masked subtree so its Core Text content and
    /// inline emoji share the same continuously moving alpha gradient.
    private func reconcileThinkingShimmers(layout: InstantPageV2Layout, theme: InstantPageTheme) {
        var activeOccurrences: Set<Int> = []
        var viewsByItemIndex: [Int: InstantPageV2ThinkingView] = [:]
        var occurrence = 0

        for (itemIndex, item) in layout.items.enumerated() {
            guard case let .text(textItem) = item, textItem.isThinking else {
                continue
            }
            activeOccurrences.insert(occurrence)
            let view: InstantPageV2ThinkingView
            if let existing = self.thinkingViews[occurrence] {
                view = existing
            } else {
                view = InstantPageV2ThinkingView(item: textItem, theme: theme)
                view.setRevealed(true, animated: false)
                self.thinkingViews[occurrence] = view
                self.addSubview(view)
            }
            view.update(item: textItem, theme: theme)
            viewsByItemIndex[itemIndex] = view
            occurrence += 1
        }

        for (key, view) in self.thinkingViews where !activeOccurrences.contains(key) {
            view.removeFromSuperview()
            self.thinkingViews.removeValue(forKey: key)
        }
        self.thinkingViewsByItemIndex = viewsByItemIndex
    }

    /// Returns the horizontal scroll offset for `table` if it's a top-level table in the current
    /// layout; 0 otherwise. Tables nested inside other tables don't scroll.
    private func scrollOffset(forTopLevel table: InstantPageV2TableItem) -> CGFloat {
        guard let layout = self.currentLayout else { return 0 }
        var idx = 0
        for item in layout.items {
            if case let .table(t) = item {
                if t.frame.origin == table.frame.origin && t.cells.count == table.cells.count {
                    return idx < self.tableScrollOffsets.count ? self.tableScrollOffsets[idx] : 0
                }
                idx += 1
            }
        }
        return 0
    }

    private static func countTopLevelTables(in layout: InstantPageV2Layout) -> Int {
        var n = 0
        for item in layout.items { if case .table = item { n += 1 } }
        return n
    }

    private func synchronizeTableScrollOffsets(with layout: InstantPageV2Layout) {
        let tableCount = Self.countTopLevelTables(in: layout)
        guard self.tableScrollOffsets.count == tableCount else {
            self.tableScrollOffsets = Array(repeating: 0, count: tableCount)
            return
        }
        for i in self.tableScrollOffsets.indices {
            self.tableScrollOffsets[i] = max(0, min(self.tableMaxOffset(i), self.tableScrollOffsets[i]))
        }
    }

    @discardableResult
    private func setTableScrollOffset(_ offset: CGFloat, at index: Int) -> Bool {
        guard self.tableScrollOffsets.indices.contains(index) else { return false }
        let clamped = max(0, min(self.tableMaxOffset(index), offset))
        guard clamped != self.tableScrollOffsets[index] else { return false }
        self.tableScrollOffsets[index] = clamped
        self.needsDisplay = true
        self.refreshTableDependentOverlays()
        return true
    }

    private func refreshTableDependentOverlays() {
        guard let layout = self.currentLayout, let theme = self.currentTheme else { return }
        self.reconcileSpoilerInks(layout: layout, theme: theme)
        self.reconcileInlineEmoji(layout: layout, theme: theme)
        self.reconcileLinkTooltips(layout: layout)
    }

    private func tableIndex(at point: NSPoint) -> Int? {
        guard let layout = self.currentLayout else { return nil }
        var idx = 0
        for item in layout.items {
            if case let .table(table) = item {
                if table.frame.contains(point) { return idx }
                idx += 1
            }
        }
        return nil
    }

    private func tableMaxOffset(_ i: Int) -> CGFloat {
        guard let layout = self.currentLayout else { return 0 }
        var idx = 0
        for item in layout.items {
            if case let .table(table) = item {
                if idx == i {
                    return table.isHorizontallyScrollable ? table.contentSize.width - table.frame.width : 0
                }
                idx += 1
            }
        }
        return 0
    }

    private func tableIndex(forFrame frame: CGRect) -> Int? {
        guard let layout = self.currentLayout else { return nil }
        var idx = 0
        for item in layout.items {
            if case let .table(t) = item {
                if t.frame == frame { return idx }
                idx += 1
            }
        }
        return nil
    }

    private func tableScrollerRects(_ i: Int) -> (track: NSRect, thumb: NSRect)? {
        guard let layout = self.currentLayout else { return nil }
        var idx = 0
        for item in layout.items {
            if case let .table(table) = item {
                if idx == i {
                    guard table.isHorizontallyScrollable else { return nil }
                    let trackInset: CGFloat = 4
                    let trackY = table.frame.maxY - v2TableScrollerHeight + trackInset
                    let trackHeight = v2TableScrollerHeight - trackInset * 2
                    let track = NSRect(
                        x: table.frame.minX + trackInset,
                        y: trackY,
                        width: table.frame.width - trackInset * 2,
                        height: trackHeight
                    )
                    let visibleRatio = max(0.12, min(1.0, table.frame.width / table.contentSize.width))
                    let thumbWidth = max(28, track.width * visibleRatio)
                    let maxOffset = self.tableMaxOffset(i)
                    let normalized = maxOffset > 0 ? self.tableScrollOffsets[i] / maxOffset : 0
                    let thumbX = track.minX + (track.width - thumbWidth) * normalized
                    let thumb = NSRect(x: thumbX, y: track.minY, width: thumbWidth, height: track.height)
                    return (track, thumb)
                }
                idx += 1
            }
        }
        return nil
    }

    public override func scrollWheel(with event: NSEvent) {
        let local = self.convert(event.locationInWindow, from: nil)
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        if abs(dx) > abs(dy), let i = self.tableIndex(at: local), i < self.tableScrollOffsets.count {
            let maxOffset = self.tableMaxOffset(i)
            if maxOffset > 0 {
                let current = self.tableScrollOffsets[i]
                let next = max(0, min(maxOffset, current - dx))
                _ = self.setTableScrollOffset(next, at: i)
                return
            }
        }
        super.scrollWheel(with: event)
    }

    public var contentSize: NSSize {
        return currentLayout?.contentSize ?? .zero
    }

    private func reconcileSubviews(layout: InstantPageV2Layout, theme: InstantPageTheme) {
        var activeDetails: Set<Int> = []
        for item in layout.items {
            if case let .blockQuoteDecoration(quote) = item, let disclosure = quote.disclosure {
                activeDetails.insert(disclosure.index)
                let size: CGFloat = 22.0
                let x = quote.rtl ? quote.frame.minX + 2.0 : quote.frame.maxX - size - 2.0
                let frame = CGRect(x: x, y: quote.frame.minY + 1.0, width: size, height: size)
                self.updateDetailsHeader(index: disclosure.index, frame: frame, color: quote.color,
                                         center: CGPoint(x: size * 0.5, y: size * 0.5), expanded: disclosure.isExpanded)
            } else if case let .details(d) = item {
                activeDetails.insert(d.index)
                let inset = d.sideInset + InstantPageV2DetailsChevronLayer.size.width * 0.5
                let center = CGPoint(x: d.rtl ? d.titleFrame.width - inset : inset,
                                     y: floorToScreenPixels(System.backingScale, d.titleFrame.midY))
                self.updateDetailsHeader(index: d.index, frame: d.titleFrame.offsetBy(dx: d.frame.minX, dy: d.frame.minY),
                                         color: theme.textCategories.paragraph.color, center: center, expanded: d.isExpanded)

                if d.isExpanded, let inner = d.innerLayout {
                    let body: InstantPageV2View
                    if let existing = self.detailsBodies[d.index] {
                        body = existing
                    } else {
                        body = InstantPageV2View(frame: .zero)
                        body.openMedia = { [weak self] media in self?.openMedia?(media) }
                        body.openUrl = { [weak self] url, confirm in self?.openUrl?(url, confirm) }
                        self.addSubview(body)
                        self.detailsBodies[d.index] = body
                    }
                    body.mediaContentConfig = self.mediaContentConfig
                    body.context = self.context
                    body.selectionColor = self.selectionColor
                    body.buttonTapped = { [weak self] button in self?.buttonTapped?(button) }
                    body.unsupportedTapped = { [weak self] in self?.unsupportedTapped?() }
                    body.frame = CGRect(
                        x: d.frame.minX,
                        y: d.frame.minY + d.titleFrame.maxY,
                        width: d.frame.width,
                        height: inner.contentSize.height
                    )
                    body.update(layout: inner, theme: theme)
                } else if let existing = self.detailsBodies[d.index] {
                    existing.removeFromSuperview()
                    self.detailsBodies.removeValue(forKey: d.index)
                }
            }
        }
        for (index, view) in self.detailsHeaders where !activeDetails.contains(index) {
            view.removeFromSuperview()
            self.detailsHeaders.removeValue(forKey: index)
        }
        for (index, view) in self.detailsBodies where !activeDetails.contains(index) {
            view.removeFromSuperview()
            self.detailsBodies.removeValue(forKey: index)
        }

        self.reconcileMediaViews(layout: layout)
        self.reconcileSlideshows(layout: layout)
        self.reconcileThinkingShimmers(layout: layout, theme: theme)

        self.reconcileSpoilerInks(layout: layout, theme: theme)
        self.reconcileInlineEmoji(layout: layout, theme: theme)
        self.reconcileLinkTooltips(layout: layout)
    }

    private func reconcileLinkTooltips(layout: InstantPageV2Layout) {
        self.removeAllToolTips()
        let rects = self.collectHiddenLinkRects(layout: layout, originInView: .zero)
            + self.collectButtonTooltipRects(layout: layout, originInView: .zero)
        for rect in rects {
            self.addToolTip(rect, owner: self, userData: nil)
        }
    }

    /// Rects of every button pill whose action opens a URL — registered as tooltip zones so hovering a
    /// pill reveals its destination before a click. Mirrors `findInteractiveTarget`'s geometry (row
    /// pills, inline pills in text / code / details titles, and both recursively inside tables).
    private func collectButtonTooltipRects(layout: InstantPageV2Layout, originInView: CGPoint, clipRect: NSRect? = nil) -> [NSRect] {
        var result: [NSRect] = []
        func appendTextButtons(_ textItem: InstantPageTextItem, textOriginInView: CGPoint) {
            guard textItem.hasButtons else { return }
            for line in textItem.lines where !line.buttonItems.isEmpty {
                let lineFrame = textItem.alignedLineFrame(line)
                for buttonItem in line.buttonItems
                where InstantPageV2View.buttonTooltipURL(buttonItem.attachment.button.action) != nil {
                    let frame = buttonItem.frame
                        .offsetBy(dx: lineFrame.minX + textOriginInView.x, dy: textOriginInView.y)
                    if let clipRect {
                        let clipped = frame.intersection(clipRect)
                        if !clipped.isNull { result.append(clipped) }
                    } else {
                        result.append(frame)
                    }
                }
            }
        }
        for item in layout.items {
            switch item {
            case let .buttonRow(row):
                for entry in row.buttons
                where InstantPageV2View.buttonTooltipURL(entry.attachment.button.action) != nil {
                    result.append(entry.frame.offsetBy(dx: originInView.x + row.frame.minX,
                                                       dy: originInView.y + row.frame.minY))
                }
            case let .text(t):
                appendTextButtons(t.textItem, textOriginInView: CGPoint(x: originInView.x + t.frame.minX,
                                                                        y: originInView.y + t.frame.minY))
            case let .codeBlock(b):
                appendTextButtons(b.textItem, textOriginInView: CGPoint(
                    x: originInView.x + b.frame.minX + b.textItem.frame.minX,
                    y: originInView.y + b.frame.minY + b.textItem.frame.minY
                ))
            case let .details(d):
                appendTextButtons(d.titleTextItem, textOriginInView: CGPoint(x: originInView.x + d.frame.minX,
                                                                             y: originInView.y + d.frame.minY))
            case let .table(table):
                let scrollX = clipRect == nil ? self.scrollOffset(forTopLevel: table) : 0
                let tableMinX = table.frame.minX - scrollX
                let tableViewport = NSRect(
                    x: originInView.x + table.frame.minX,
                    y: originInView.y + table.frame.minY,
                    width: table.frame.width,
                    height: table.frame.height
                )
                let tableClip = clipRect.map { $0.intersection(tableViewport) } ?? tableViewport
                if let titleLayout = table.titleSubLayout, let titleFrame = table.titleFrame {
                    result.append(contentsOf: collectButtonTooltipRects(
                        layout: titleLayout,
                        originInView: CGPoint(x: originInView.x + table.frame.minX + titleFrame.minX,
                                              y: originInView.y + table.frame.minY + titleFrame.minY),
                        clipRect: tableClip
                    ))
                }
                let gridOffsetY: CGFloat = table.titleFrame?.height ?? 0
                for cell in table.cells {
                    guard let sub = cell.subLayout else { continue }
                    result.append(contentsOf: collectButtonTooltipRects(
                        layout: sub,
                        originInView: CGPoint(x: originInView.x + tableMinX + cell.frame.minX,
                                              y: originInView.y + table.frame.minY + cell.frame.minY + gridOffsetY),
                        clipRect: tableClip
                    ))
                }
            default:
                break
            }
        }
        return result
    }

    private func collectHiddenLinkRects(layout: InstantPageV2Layout, originInView: CGPoint, clipRect: NSRect? = nil) -> [NSRect] {
        var result: [NSRect] = []
        for item in layout.items {
            switch item {
            case let .text(textItem):
                let textOrigin = CGPoint(x: originInView.x + textItem.frame.minX,
                                         y: originInView.y + textItem.frame.minY)
                self.appendHiddenLinkRects(textItem: textItem.textItem, textOriginInView: textOrigin, clipRect: clipRect, into: &result)
            case let .codeBlock(block):
                let textOrigin = CGPoint(
                    x: originInView.x + block.frame.minX + block.textItem.frame.minX,
                    y: originInView.y + block.frame.minY + block.textItem.frame.minY
                )
                self.appendHiddenLinkRects(textItem: block.textItem, textOriginInView: textOrigin, clipRect: clipRect, into: &result)
            case let .details(d):
                let titleOrigin = CGPoint(x: originInView.x + d.frame.minX,
                                          y: originInView.y + d.frame.minY)
                self.appendHiddenLinkRects(textItem: d.titleTextItem, textOriginInView: titleOrigin, clipRect: clipRect, into: &result)
            case let .table(table):
                let scrollX = clipRect == nil ? self.scrollOffset(forTopLevel: table) : 0
                let tableMinX = table.frame.minX - scrollX
                let tableViewport = NSRect(
                    x: originInView.x + table.frame.minX,
                    y: originInView.y + table.frame.minY,
                    width: table.frame.width,
                    height: table.frame.height
                )
                let tableClip = clipRect.map { $0.intersection(tableViewport) } ?? tableViewport
                if let titleLayout = table.titleSubLayout, let titleFrame = table.titleFrame {
                    let titleOrigin = CGPoint(
                        x: originInView.x + table.frame.minX + titleFrame.minX,
                        y: originInView.y + table.frame.minY + titleFrame.minY
                    )
                    result.append(contentsOf: collectHiddenLinkRects(layout: titleLayout, originInView: titleOrigin, clipRect: tableClip))
                }
                let gridOffsetY: CGFloat = table.titleFrame?.height ?? 0
                for cell in table.cells {
                    guard let sub = cell.subLayout else { continue }
                    let cellOrigin = CGPoint(
                        x: originInView.x + tableMinX + cell.frame.minX,
                        y: originInView.y + table.frame.minY + cell.frame.minY + gridOffsetY
                    )
                    result.append(contentsOf: collectHiddenLinkRects(layout: sub, originInView: cellOrigin, clipRect: tableClip))
                }
            default:
                break
            }
        }
        return result
    }

    /// Handles a `#name` tap as an in-page anchor. Returns false when `name` isn't an anchor in this
    /// layout (e.g. it's a `#hashtag`), so the caller can fall through to normal link handling.
    @discardableResult
    private func handleAnchorTap(name: String, at point: NSPoint) -> Bool {
        guard let layout = self.currentLayout else { return false }
        if let targetRect = self.anchorTargetRect(named: name, in: layout, origin: .zero) {
            self.flashAnchorHighlight(rect: targetRect)
            return true
        }
        // Fallback (target not locatable, e.g. inside a collapsed details): show its text as a tooltip.
        guard let target = self.findAnchor(named: name, in: layout) else { return false }
        let snippet = target.attributedString.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !snippet.isEmpty else { return false }
        let anchorRect: NSRect
        if let hit = self.hitTextItem(at: point) {
            anchorRect = NSRect(x: point.x, y: hit.textOriginInView.y + hit.line.frame.minY,
                                width: 0, height: hit.line.frame.height)
        } else {
            anchorRect = NSRect(x: point.x, y: point.y, width: 0, height: 0)
        }
        tooltip(for: self, text: snippet, rect: anchorRect)
        return true
    }

    /// The frame (in this view's coordinates) of the text item carrying `name`, searched top-level →
    /// expanded details bodies → table cells. nil if absent or inside a collapsed details.
    private func anchorTargetRect(named name: String, in layout: InstantPageV2Layout, origin: CGPoint) -> CGRect? {
        for (i, item) in layout.items.enumerated() {
            switch item {
            case let .anchor(a):
                // A standalone anchor block is a zero-height marker before a section — scroll/flash the
                // block it precedes (the next item), or the marker's own position if it's last.
                if a.name == name {
                    if i + 1 < layout.items.count {
                        return layout.items[i + 1].frame.offsetBy(dx: origin.x, dy: origin.y)
                    }
                    return CGRect(x: origin.x, y: origin.y + a.frame.minY, width: layout.contentSize.width, height: max(a.frame.height, 24.0))
                }
            case let .text(t):
                if t.textItem.anchors[name] != nil { return t.frame.offsetBy(dx: origin.x, dy: origin.y) }
            case let .codeBlock(b):
                if b.textItem.anchors[name] != nil { return b.frame.offsetBy(dx: origin.x, dy: origin.y) }
            case let .details(d):
                if d.titleTextItem.anchors[name] != nil {
                    return d.titleFrame.offsetBy(dx: origin.x + d.frame.minX, dy: origin.y + d.frame.minY)
                }
                if d.isExpanded, let inner = d.innerLayout {
                    let bodyOrigin = CGPoint(x: origin.x + d.frame.minX, y: origin.y + d.frame.minY + d.titleFrame.maxY)
                    if let r = self.anchorTargetRect(named: name, in: inner, origin: bodyOrigin) { return r }
                }
            case let .table(table):
                let tableMinX = table.frame.minX - self.scrollOffset(forTopLevel: table)
                if let titleLayout = table.titleSubLayout, let titleFrame = table.titleFrame {
                    let titleOrigin = CGPoint(x: origin.x + table.frame.minX + titleFrame.minX, y: origin.y + table.frame.minY + titleFrame.minY)
                    if let r = self.anchorTargetRect(named: name, in: titleLayout, origin: titleOrigin) { return r }
                }
                let gridOffsetY: CGFloat = table.titleFrame?.height ?? 0
                for cell in table.cells {
                    guard let sub = cell.subLayout else { continue }
                    let cellOrigin = CGPoint(x: origin.x + tableMinX + cell.frame.minX, y: origin.y + table.frame.minY + cell.frame.minY + gridOffsetY)
                    if let r = self.anchorTargetRect(named: name, in: sub, origin: cellOrigin) { return r }
                }
            default:
                break
            }
        }
        return nil
    }

    private func flashAnchorHighlight(rect: CGRect) {
        guard rect.height > 0 else { return }
        let color = self.currentTheme?.linkColor ?? NSColor.accent
        let frame = rect.insetBy(dx: -4, dy: -2)
        let highlight = View(frame: frame)
        highlight.layer?.cornerRadius = 6
        highlight.backgroundColor = color.withAlphaComponent(0.25)
        highlight.userInteractionEnabled = false
        self.addSubview(highlight)
        highlight.layer?.animateAlpha(from: 1.0, to: 0.0, duration: 2.5, timingFunction: .easeOut, removeOnCompletion: false, completion: { [weak highlight] _ in
            highlight?.removeFromSuperview()
        })
    }

    private func findAnchor(named name: String, in layout: InstantPageV2Layout) -> InstantPageTextItem? {
        for item in layout.items {
            switch item {
            case let .text(textItem):
                if textItem.textItem.anchors[name] != nil { return textItem.textItem }
            case let .codeBlock(block):
                if block.textItem.anchors[name] != nil { return block.textItem }
            case let .details(d):
                if d.titleTextItem.anchors[name] != nil { return d.titleTextItem }
                if let inner = d.innerLayout, let hit = findAnchor(named: name, in: inner) { return hit }
            case let .table(table):
                if let title = table.titleSubLayout, let hit = findAnchor(named: name, in: title) { return hit }
                for cell in table.cells {
                    if let sub = cell.subLayout, let hit = findAnchor(named: name, in: sub) { return hit }
                }
            default:
                continue
            }
        }
        return nil
    }

    private func isLinkHidden(at point: NSPoint) -> Bool {
        guard let layout = self.currentLayout else { return false }
        let rects = self.collectHiddenLinkRects(layout: layout, originInView: .zero)
        return rects.contains(where: { $0.contains(point) })
    }

    private func appendHiddenLinkRects(textItem: InstantPageTextItem, textOriginInView: CGPoint, clipRect: NSRect?, into result: inout [NSRect]) {
        let attr = textItem.attributedString
        for line in textItem.lines {
            attr.enumerateAttribute(.URL, in: line.range, options: []) { value, range, _ in
                guard let urlItem = value as? InstantPageUrlItem else { return }
                // Anchors and peer mentions intentionally display text unrelated to their URL — they
                // aren't "hidden" links and shouldn't trigger the open-link confirmation.
                if urlItem.url.hasPrefix("#") || urlItem.url.hasPrefix("tg://user?id=") || urlItem.url.hasPrefix("tel:") {
                    return
                }
                let displayed = (attr.string as NSString).substring(with: range)
                if displayed == urlItem.url {
                    return
                }
                let lowerX = floor(CTLineGetOffsetForStringIndex(line.line, range.location, nil))
                let upperX = ceil(CTLineGetOffsetForStringIndex(line.line, range.location + range.length, nil))
                let minX = min(lowerX, upperX)
                let width = abs(upperX - lowerX)
                var rect = NSRect(
                    x: textOriginInView.x + textItem.alignedLineFrame(line).minX + minX,
                    y: textOriginInView.y + line.frame.minY,
                    width: width,
                    height: line.frame.height
                )
                if let clipRect {
                    rect = rect.intersection(clipRect)
                }
                guard !rect.isNull, !rect.isEmpty else { return }
                result.append(rect)
            }
        }
    }

    private func reconcileInlineEmoji(layout: InstantPageV2Layout, theme: InstantPageTheme) {
        guard let context = self.context else {
            for (_, layer) in self.inlineStickerItemViews {
                layer.removeFromSuperlayer()
            }
            self.inlineStickerItemViews.removeAll()
            for (_, container) in self.tableEmojiContainers {
                container.removeFromSuperview()
            }
            self.tableEmojiContainers.removeAll()
            return
        }

        self.emojiContainer.frame = self.bounds
        self.isLite = context.isLite(.emoji)

        var validIds: Set<InlineStickerItemLayer.Key> = []
        var activeTableContainers: Set<Int> = []
        var topLevelTableIndex = 0
        var index: Int = 0
        let defaultColor = theme.textCategories.paragraph.color
        self.appendInlineEmojiLayers(
            layout: layout,
            originInView: .zero,
            tableOwner: nil,
            defaultColor: defaultColor,
            context: context,
            validIds: &validIds,
            activeTableContainers: &activeTableContainers,
            topLevelTableIndex: &topLevelTableIndex,
            usesTopLevelThinking: true,
            index: &index,
            theme: theme
        )

        var removeKeys: [InlineStickerItemLayer.Key] = []
        for (key, layer) in self.inlineStickerItemViews {
            if !validIds.contains(key) {
                removeKeys.append(key)
                layer.removeFromSuperlayer()
            }
        }
        for key in removeKeys {
            self.inlineStickerItemViews.removeValue(forKey: key)
        }
        for (tableIndex, container) in self.tableEmojiContainers where !activeTableContainers.contains(tableIndex) {
            container.removeFromSuperview()
            self.tableEmojiContainers.removeValue(forKey: tableIndex)
        }
        self.updateInlineEmojiPlayback()
    }

    private func tableEmojiContainer(at index: Int, frame: CGRect) -> View {
        let container: View
        if let current = self.tableEmojiContainers[index] {
            container = current
        } else {
            container = View(frame: frame)
            container.userInteractionEnabled = false
            container.isEventLess = true
            container.layer?.masksToBounds = true
            container.layerContentsRedrawPolicy = .never
            self.emojiContainer.addSubview(container)
            self.tableEmojiContainers[index] = container
        }
        container.frame = frame
        return container
    }

    private func appendInlineEmojiLayers(
        layout: InstantPageV2Layout,
        originInView: CGPoint,
        tableOwner: View?,
        defaultColor: NSColor,
        context: any AccountContextProtocol,
        validIds: inout Set<InlineStickerItemLayer.Key>,
        activeTableContainers: inout Set<Int>,
        topLevelTableIndex: inout Int,
        usesTopLevelThinking: Bool,
        index: inout Int,
        theme: InstantPageTheme
    ) {
        for (itemIndex, item) in layout.items.enumerated() {
            switch item {
            case let .text(textItem):
                let textOrigin = CGPoint(x: originInView.x + textItem.frame.minX,
                                         y: originInView.y + textItem.frame.minY)
                let thinkingHost = usesTopLevelThinking && textItem.isThinking
                    ? self.thinkingViewsByItemIndex[itemIndex]
                    : nil
                self.placeEmojiLayers(
                    textItem: textItem.textItem,
                    textOriginInView: textOrigin,
                    owner: thinkingHost?.emojiContainerView ?? tableOwner,
                    defaultColor: defaultColor,
                    context: context,
                    validIds: &validIds,
                    index: &index,
                    theme: theme
                )
            case let .codeBlock(block):
                let textOrigin = CGPoint(
                    x: originInView.x + block.frame.minX + block.textItem.frame.minX,
                    y: originInView.y + block.frame.minY + block.textItem.frame.minY
                )
                self.placeEmojiLayers(textItem: block.textItem, textOriginInView: textOrigin, owner: tableOwner, defaultColor: defaultColor, context: context, validIds: &validIds, index: &index, theme: theme)
            case let .details(d):
                let titleOrigin = CGPoint(x: originInView.x + d.frame.minX,
                                          y: originInView.y + d.frame.minY)
                self.placeEmojiLayers(textItem: d.titleTextItem, textOriginInView: titleOrigin, owner: tableOwner, defaultColor: defaultColor, context: context, validIds: &validIds, index: &index, theme: theme)
            case let .buttonRow(row):
                for entry in row.buttons {
                    let labelColor = instantPageButtonColors(entry.attachment, theme: theme, isInline: false, isDisabled: false).label
                    let emojiAlpha: CGFloat = entry.attachment.isEnabled ? 1.0 : instantPageButtonDisabledAlpha
                    let pillFrame = entry.frame.offsetBy(
                        dx: originInView.x + row.frame.minX,
                        dy: originInView.y + row.frame.minY
                    )
                    let labelOrigin = instantPageButtonLabelOrigin(attachment: entry.attachment, frame: pillFrame)
                    for emojiItem in entry.attachment.labelEmojiItems {
                        self.placeEmojiLayer(
                            baseRect: emojiItem.frame.offsetBy(dx: labelOrigin.x, dy: labelOrigin.y),
                            emoji: emojiItem.emoji,
                            itemTextColor: labelColor,
                            defaultColor: defaultColor,
                            alpha: emojiAlpha,
                            owner: tableOwner,
                            context: context,
                            validIds: &validIds,
                            index: &index
                        )
                    }
                }
            case let .table(table):
                let owner: View
                let scrollX: CGFloat
                if let tableOwner {
                    owner = tableOwner
                    scrollX = 0
                } else {
                    let tableIndex = topLevelTableIndex
                    topLevelTableIndex += 1
                    activeTableContainers.insert(tableIndex)
                    owner = self.tableEmojiContainer(
                        at: tableIndex,
                        frame: table.frame.offsetBy(dx: originInView.x, dy: originInView.y)
                    )
                    scrollX = self.scrollOffset(forTopLevel: table)
                }
                let tableMinX = table.frame.minX - scrollX
                if let titleLayout = table.titleSubLayout, let titleFrame = table.titleFrame {
                    let titleOrigin = CGPoint(
                        x: originInView.x + table.frame.minX + titleFrame.minX,
                        y: originInView.y + table.frame.minY + titleFrame.minY
                    )
                    self.appendInlineEmojiLayers(
                        layout: titleLayout,
                        originInView: titleOrigin,
                        tableOwner: owner,
                        defaultColor: defaultColor,
                        context: context,
                        validIds: &validIds,
                        activeTableContainers: &activeTableContainers,
                        topLevelTableIndex: &topLevelTableIndex,
                        usesTopLevelThinking: false,
                        index: &index,
                        theme: theme
                    )
                }
                let gridOffsetY: CGFloat = table.titleFrame?.height ?? 0
                for cell in table.cells {
                    guard let sub = cell.subLayout else { continue }
                    let cellOrigin = CGPoint(
                        x: originInView.x + tableMinX + cell.frame.minX,
                        y: originInView.y + table.frame.minY + cell.frame.minY + gridOffsetY
                    )
                    self.appendInlineEmojiLayers(
                        layout: sub,
                        originInView: cellOrigin,
                        tableOwner: owner,
                        defaultColor: defaultColor,
                        context: context,
                        validIds: &validIds,
                        activeTableContainers: &activeTableContainers,
                        topLevelTableIndex: &topLevelTableIndex,
                        usesTopLevelThinking: false,
                        index: &index,
                        theme: theme
                    )
                }
            default:
                break
            }
        }
    }

    private func placeEmojiLayers(textItem: InstantPageTextItem, textOriginInView: CGPoint, owner: View?, defaultColor: NSColor, context: any AccountContextProtocol, validIds: inout Set<InlineStickerItemLayer.Key>, index: inout Int, theme: InstantPageTheme) {
        for line in textItem.lines {
            var entries: [(rect: NSRect, emoji: TextInputTextCustomEmojiAttribute, itemTextColor: NSColor?, alpha: CGFloat)] = line.emojiItems.map { emojiItem in
                let rect = NSRect(
                    x: textOriginInView.x + textItem.alignedLineFrame(line).minX + emojiItem.frame.minX,
                    y: textOriginInView.y + emojiItem.frame.minY,
                    width: emojiItem.frame.width,
                    height: emojiItem.frame.height
                )
                return (rect: rect, emoji: emojiItem.emoji, itemTextColor: emojiItem.textColor, alpha: 1.0)
            }

            for buttonItem in line.buttonItems {
                let labelColor = instantPageButtonColors(
                    buttonItem.attachment,
                    theme: theme,
                    isInline: true,
                    isDisabled: false
                ).label
                let alpha: CGFloat = buttonItem.attachment.isEnabled ? 1.0 : instantPageButtonDisabledAlpha
                let labelOrigin = instantPageButtonLabelOrigin(attachment: buttonItem.attachment, frame: buttonItem.frame)
                for emojiItem in buttonItem.attachment.labelEmojiItems {
                    let rect = emojiItem.frame.offsetBy(
                        dx: textOriginInView.x + labelOrigin.x,
                        dy: textOriginInView.y + labelOrigin.y
                    )
                    entries.append((rect: rect, emoji: emojiItem.emoji, itemTextColor: labelColor, alpha: alpha))
                }
            }

            for entry in entries {
                self.placeEmojiLayer(
                    baseRect: entry.rect,
                    emoji: entry.emoji,
                    itemTextColor: entry.itemTextColor,
                    defaultColor: defaultColor,
                    alpha: entry.alpha,
                    owner: owner,
                    context: context,
                    validIds: &validIds,
                    index: &index
                )
            }
        }
    }

    private func placeEmojiLayer(baseRect: NSRect, emoji: TextInputTextCustomEmojiAttribute, itemTextColor: NSColor?, defaultColor: NSColor, alpha: CGFloat, owner: View?, context: any AccountContextProtocol, validIds: inout Set<InlineStickerItemLayer.Key>, index: inout Int) {
        let layerOwner = owner ?? self.emojiContainer
        let rect = self.convert(baseRect, to: layerOwner)
        let textColor = emoji.color ?? itemTextColor ?? defaultColor
        let key = InlineStickerItemLayer.Key(id: emoji.fileId, index: index, color: textColor)
        validIds.insert(key)
        index += 1

        let layer: InlineStickerItemLayer
        if let existing = self.inlineStickerItemViews[key], existing.frame.size == rect.size, existing.textColor == textColor {
            layer = existing
        } else {
            self.inlineStickerItemViews[key]?.removeFromSuperlayer()
            let created = InlineStickerItemLayer(
                account: context.account,
                inlinePacksContext: context.inlinePacksContext,
                emoji: emoji,
                size: rect.size,
                playPolicy: .loop,
                getColors: { file in
                    guard file.isCustomTemplateEmoji || emoji.color != nil else {
                        return []
                    }
                    return [LottieColor(keyPath: "", color: textColor)]
                },
                textColor: textColor
            )
            self.inlineStickerItemViews[key] = created
            layer = created
        }
        if layer.superview !== layerOwner || layer.superlayer !== layerOwner.layer {
            layer.removeFromSuperlayer()
            layer.superview = layerOwner
            layerOwner.layer?.addSublayer(layer)
        }
        layer.frame = rect
        layer.opacity = Float(alpha)
    }

    @objc private func updateInlineEmojiPlayback() {
        let inWindow = (self.window?.isKeyWindow ?? false) && !self.isLite
        let visible = self.visibleRect
        for (_, layer) in self.inlineStickerItemViews {
            guard let owner = layer.superview else {
                layer.isPlayable = false
                continue
            }
            let visibleInOwner = owner === self.emojiContainer || NSIntersectsRect(layer.frame, owner.bounds)
            let frameInView = owner.convert(layer.frame, to: self)
            let isPlayable = inWindow && visibleInOwner && NSIntersectsRect(frameInView, visible)
            layer.isPlayable = isPlayable
            if isPlayable {
                layer.resumeIfNeeded()
            }
        }
    }

    private func reconcileSpoilerInks(layout: InstantPageV2Layout, theme: InstantPageTheme) {
        let rects: [NSRect]
        if self.spoilersRevealed {
            rects = []
        } else {
            rects = self.collectSpoilerRects(layout: layout, originInView: .zero)
        }

        while self.inkViews.count > rects.count {
            self.inkViews.removeLast().removeFromSuperview()
        }
        while self.inkViews.count < rects.count {
            let ink = InvisibleInkDustView()
            self.addSubview(ink)
            self.inkViews.append(ink)
        }

        let color = self.currentTheme?.textCategories.paragraph.color ?? theme.textCategories.paragraph.color
        for (i, rect) in rects.enumerated() {
            let ink = self.inkViews[i]
            if rect.isEmpty || rect.isNull {
                ink.isHidden = true
                continue
            }
            ink.isHidden = false
            let sizeChanged = ink.frame.size != rect.size
            ink.frame = rect
            if sizeChanged {
                let local = CGRect(origin: .zero, size: rect.size)
                ink.update(size: rect.size, color: color, textColor: color, rects: [local], wordRects: [local.insetBy(dx: 2, dy: 2)])
            }
        }
    }

    private func collectSpoilerRects(layout: InstantPageV2Layout, originInView: CGPoint, clipRect: NSRect? = nil) -> [NSRect] {
        var result: [NSRect] = []
        for item in layout.items {
            switch item {
            case let .text(textItem):
                let textOrigin = CGPoint(x: originInView.x + textItem.frame.minX,
                                         y: originInView.y + textItem.frame.minY)
                appendSpoilerRects(textItem: textItem.textItem, textOriginInView: textOrigin, clipRect: clipRect, into: &result)
            case let .codeBlock(block):
                let textOrigin = CGPoint(
                    x: originInView.x + block.frame.minX + block.textItem.frame.minX,
                    y: originInView.y + block.frame.minY + block.textItem.frame.minY
                )
                appendSpoilerRects(textItem: block.textItem, textOriginInView: textOrigin, clipRect: clipRect, into: &result)
            case let .details(d):
                let titleOrigin = CGPoint(x: originInView.x + d.frame.minX,
                                          y: originInView.y + d.frame.minY)
                appendSpoilerRects(textItem: d.titleTextItem, textOriginInView: titleOrigin, clipRect: clipRect, into: &result)
            case let .table(table):
                let scrollX = clipRect == nil ? self.scrollOffset(forTopLevel: table) : 0
                let tableMinX = table.frame.minX - scrollX
                let tableViewport = NSRect(
                    x: originInView.x + table.frame.minX,
                    y: originInView.y + table.frame.minY - 2,
                    width: table.frame.width,
                    height: table.frame.height + 4
                )
                let tableClip = clipRect.map { $0.intersection(tableViewport) } ?? tableViewport
                if let titleLayout = table.titleSubLayout, let titleFrame = table.titleFrame {
                    let titleOrigin = CGPoint(
                        x: originInView.x + table.frame.minX + titleFrame.minX,
                        y: originInView.y + table.frame.minY + titleFrame.minY
                    )
                    result.append(contentsOf: collectSpoilerRects(layout: titleLayout, originInView: titleOrigin, clipRect: tableClip))
                }
                let gridOffsetY: CGFloat = table.titleFrame?.height ?? 0
                for cell in table.cells {
                    guard let sub = cell.subLayout else { continue }
                    let cellOrigin = CGPoint(
                        x: originInView.x + tableMinX + cell.frame.minX,
                        y: originInView.y + table.frame.minY + cell.frame.minY + gridOffsetY
                    )
                    result.append(contentsOf: collectSpoilerRects(layout: sub, originInView: cellOrigin, clipRect: tableClip))
                }
            default:
                break
            }
        }
        return result
    }

    private func appendSpoilerRects(textItem: InstantPageTextItem, textOriginInView: CGPoint, clipRect: NSRect?, into result: inout [NSRect]) {
        for line in textItem.lines {
            for spoiler in line.spoilerItems {
                let rect = NSRect(
                    x: textOriginInView.x + textItem.alignedLineFrame(line).minX + spoiler.frame.minX,
                    y: textOriginInView.y + spoiler.frame.minY,
                    width: spoiler.frame.width,
                    height: spoiler.frame.height
                )
                if let clipRect = clipRect {
                    result.append(rect.intersection(clipRect))
                } else {
                    result.append(rect)
                }
            }
        }
    }

    private func propagateSpoilerReveal(layout: InstantPageV2Layout) {
        for item in layout.items {
            switch item {
            case let .text(textItem):
                textItem.textItem.isSpoilerRevealed = self.spoilersRevealed
            case let .codeBlock(block):
                block.textItem.isSpoilerRevealed = self.spoilersRevealed
            case let .details(d):
                d.titleTextItem.isSpoilerRevealed = self.spoilersRevealed
                if d.isExpanded, let inner = d.innerLayout {
                    propagateSpoilerReveal(layout: inner)
                }
            case let .table(table):
                if let titleLayout = table.titleSubLayout {
                    propagateSpoilerReveal(layout: titleLayout)
                }
                for cell in table.cells {
                    if let sub = cell.subLayout {
                        propagateSpoilerReveal(layout: sub)
                    }
                }
            default:
                break
            }
        }
    }

    private func updateDetailsHeader(index: Int, frame: CGRect, color: NSColor, center: CGPoint, expanded: Bool) {
        let header: InstantPageV2DetailsHeaderView
        if let existing = self.detailsHeaders[index] {
            header = existing
        } else {
            header = InstantPageV2DetailsHeaderView(frame: frame, color: color, expanded: expanded)
            self.addSubview(header)
            self.detailsHeaders[index] = header
            header.identifier = NSUserInterfaceItemIdentifier(rawValue: "details-\(index)")
            header.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(self.detailsClicked(_:))))
        }
        header.update(frame: frame, color: color, center: center, expanded: expanded)
    }

    @objc private func detailsClicked(_ recognizer: NSClickGestureRecognizer) {
        guard let id = recognizer.view?.identifier?.rawValue, id.hasPrefix("details-"),
              Int(id.dropFirst("details-".count)) != nil,
              let header = recognizer.view as? InstantPageV2DetailsHeaderView else { return }
        header.setExpanded(!header.isExpanded, animated: true)
    }

    public override func draw(_ layer: CALayer, in ctx: CGContext) {
        super.draw(layer, in: ctx)
        guard let layout = self.currentLayout, let theme = self.currentTheme else { return }
        self.propagateSpoilerReveal(layout: layout)
        for (i, item) in layout.items.enumerated() {
            if self.thinkingViewsByItemIndex[i] != nil {
                continue
            }
            self.drawItem(item, in: ctx, theme: theme)
        }
    }

    private func drawItem(_ item: InstantPageV2LaidOutItem, in ctx: CGContext, theme: InstantPageTheme) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        switch item {
        case let .text(textItem):
            if textItem.textItem.hasButtons {
                textItem.textItem.instantPageTheme = theme
            }
            ctx.saveGState()
            ctx.translateBy(
                x: textItem.frame.minX - textItem.textItem.frame.minX,
                y: textItem.frame.minY - textItem.textItem.frame.minY
            )
            textItem.textItem.drawInTile(context: ctx, backingScaleFactor: self.backingScaleFactor, selectionColor: self.selectionColor)
            ctx.restoreGState()

        case let .unsupported(unsupported):
            // In a bubble this draws the row only — the band itself is a hole punched through
            // the bubble behind, so there is nothing here that needs to bleed past the layer bounds.
            unsupported.layout.draw(in: ctx, rect: unsupported.frame)

        case let .codeBlock(block):
            if block.textItem.hasButtons {
                block.textItem.instantPageTheme = theme
            }
            ctx.saveGState()
            let path = CGPath(roundedRect: block.frame,
                              cornerWidth: block.cornerRadius,
                              cornerHeight: block.cornerRadius, transform: nil)
            ctx.setFillColor(block.backgroundColor.cgColor)
            ctx.addPath(path)
            ctx.fillPath()

            // The standard code block's 3pt accent bar on the leading edge (clipped to the rounding).
            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            ctx.setFillColor(block.headerColor.cgColor)
            ctx.fill(CGRect(x: block.frame.minX, y: block.frame.minY, width: 3, height: block.frame.height))
            ctx.restoreGState()

            if let header = block.headerText, block.headerHeight > 0 {
                let headerRect = CGRect(
                    x: block.frame.minX,
                    y: block.frame.minY,
                    width: block.frame.width,
                    height: block.headerHeight
                )
                ctx.saveGState()
                ctx.addPath(path)
                ctx.clip()
                ctx.setFillColor(block.headerColor.withAlphaComponent(0.2).cgColor)
                ctx.fill(headerRect)
                ctx.restoreGState()

                let headerFont = NSFont.medium(.text)
                let headerAttr = NSAttributedString(string: header, attributes: [
                    .font: headerFont,
                    .foregroundColor: block.headerColor
                ])
                let line = CTLineCreateWithAttributedString(headerAttr)
                let lineBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                ctx.saveGState()
                ctx.textMatrix = CGAffineTransform(scaleX: 1.0, y: -1.0)
                let textY = headerRect.midY + lineBounds.height / 2 - 1
                ctx.textPosition = CGPoint(x: headerRect.minX + 8, y: textY)
                CTLineDraw(line, ctx)
                ctx.restoreGState()

                if let image = NSImage(named: "Icon_CopyCode")?.precomposed(block.headerColor, flipVertical: true) {
                    let iconSize = image.backingSize
                    let iconRect = CGRect(
                        x: headerRect.maxX - iconSize.width - 6,
                        y: headerRect.minY + (headerRect.height - iconSize.height) / 2,
                        width: iconSize.width,
                        height: iconSize.height
                    )
                    ctx.draw(image, in: iconRect)
                }
            }

            ctx.translateBy(x: block.frame.minX, y: block.frame.minY)
            block.textItem.drawInTile(context: ctx, backingScaleFactor: self.backingScaleFactor, selectionColor: self.selectionColor)
            ctx.restoreGState()

        case let .divider(div):
            ctx.saveGState()
            ctx.setFillColor(div.color.cgColor)
            ctx.fill(div.frame)
            ctx.restoreGState()

        case let .listMarker(marker):
            ctx.saveGState()
            switch marker.kind {
            case .bullet:
                ctx.setFillColor(marker.color.cgColor)
                ctx.fillEllipse(in: CGRect(origin: marker.frame.origin.toScreenPixel, size: marker.frame.size))
            case let .number(text):
                let fontSize = theme.textCategories.paragraph.font.size
                let font = NSFont.normal(fontSize)
                let attr = NSAttributedString(string: text, attributes: [
                    .font: font,
                    .foregroundColor: marker.color
                ])
                let line = CTLineCreateWithAttributedString(attr)
                ctx.saveGState()
                ctx.textMatrix = CGAffineTransform(scaleX: 1.0, y: -1.0)
                // Baseline-align the number with the item text (same font). The marker frame is centered on
                // the text line's mid-Y, so their shared baseline sits at midY + (ascender+descender)/2 —
                // rather than a fixed offset from the frame bottom (which floated the number off the text).
                let baselineY = marker.frame.midY + (font.ascender + font.descender) / 2.0
                ctx.textPosition = CGPoint(x: marker.frame.minX, y: baselineY)
                CTLineDraw(line, ctx)
                ctx.restoreGState()
            case let .checklist(checked, colors):
                if checked {
                    drawPollSquareSelected(
                        ctx,
                        rect: marker.frame,
                        image: TelegramThemeHooks.shared.image(.iconPollSelected),
                        backgroundColor: colors.background,
                        foregroundColor: colors.foreground,
                        flipVertical: true
                    )
                } else {
                    drawPollSquareUnselected(ctx, rect: marker.frame, borderColor: colors.border)
                }
            }
            ctx.restoreGState()

        case let .blockQuoteBar(bar):
            ctx.saveGState()
            let path = CGPath(roundedRect: bar.frame,
                              cornerWidth: bar.cornerRadius,
                              cornerHeight: bar.cornerRadius, transform: nil)
            ctx.setFillColor(bar.color.cgColor)
            ctx.addPath(path)
            ctx.fillPath()
            ctx.restoreGState()

        case let .blockQuoteDecoration(quote):
            ctx.saveGState()
            let bgPath = CGPath(
                roundedRect: quote.frame,
                cornerWidth: quote.backgroundCornerRadius,
                cornerHeight: quote.backgroundCornerRadius,
                transform: nil
            )
            ctx.setFillColor(quote.color.withAlphaComponent(0.1).cgColor)
            ctx.addPath(bgPath)
            ctx.fillPath()

            let barFrame = CGRect(
                x: quote.rtl ? (quote.frame.maxX - quote.barWidth) : quote.frame.minX,
                y: quote.frame.minY,
                width: quote.barWidth,
                height: quote.frame.height
            )
            ctx.saveGState()
            ctx.addPath(bgPath)
            ctx.clip()
            ctx.setFillColor(quote.color.cgColor)
            ctx.fill(barFrame)
            ctx.restoreGState()

            if quote.disclosure == nil, quote.drawsIcon, let icon = NSImage(named: "Icon_Quote")?.precomposed(flipVertical: false) {
                let iconSize = icon.backingSize
                let iconRect = CGRect(
                    x: quote.rtl ? (quote.frame.minX + 4) : (quote.frame.maxX - 4 - iconSize.width),
                    y: quote.frame.minY + 4,
                    width: iconSize.width,
                    height: iconSize.height
                )
                ctx.saveGState()
                ctx.setFillColor(quote.color.cgColor)
                ctx.translateBy(x: iconRect.midX, y: iconRect.midY)
                ctx.scaleBy(x: 1.0, y: -1.0)
                ctx.translateBy(x: -iconRect.midX, y: -iconRect.midY)
                ctx.clip(to: iconRect, mask: icon)
                ctx.fill(iconRect)
                ctx.restoreGState()
                ctx.resetClip()
            }
            ctx.restoreGState()

        case let .shape(shape):
            ctx.saveGState()
            ctx.setFillColor(shape.color.cgColor)
            switch shape.kind {
            case let .roundedRect(radius):
                let path = CGPath(roundedRect: shape.frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
                ctx.addPath(path)
                ctx.fillPath()
            case let .line(thickness):
                let _ = thickness
                ctx.fill(shape.frame)
            }
            ctx.restoreGState()

        case let .pullQuoteMark(mark):
            let imageName: NSImage.Name
            switch mark.kind {
            case .open:
                imageName = "Icon_RichText_QuoteOpen"
            case .close:
                imageName = "Icon_RichText_QuoteClose"
            }
            if let icon = NSImage(named: imageName)?.precomposed(flipVertical: false) {
                ctx.saveGState()
                ctx.setFillColor(mark.color.cgColor)
                ctx.translateBy(x: mark.frame.midX, y: mark.frame.midY)
                ctx.scaleBy(x: 1.0, y: -1.0)
                ctx.translateBy(x: -mark.frame.midX, y: -mark.frame.midY)
                ctx.clip(to: mark.frame, mask: icon)
                ctx.fill(mark.frame)
                ctx.restoreGState()
                ctx.resetClip()
            }

        case let .mediaPlaceholder(item):
            // Slideshow placeholders are covered by a hosted SliderView — don't paint the grey box.
            if !item.slideshowMedias.isEmpty { break }
            ctx.saveGState()
            let path = CGPath(roundedRect: item.frame,
                              cornerWidth: item.cornerRadius,
                              cornerHeight: item.cornerRadius, transform: nil)
            ctx.setFillColor(theme.codeBlockBackgroundColor.cgColor)
            ctx.addPath(path)
            ctx.fillPath()
            ctx.restoreGState()

        case let .details(d):
            if d.titleTextItem.hasButtons {
                d.titleTextItem.instantPageTheme = theme
            }
            ctx.saveGState()
            ctx.translateBy(x: d.frame.minX, y: d.frame.minY)
            d.titleTextItem.drawInTile(context: ctx, backingScaleFactor: self.backingScaleFactor, selectionColor: self.selectionColor)
            ctx.restoreGState()

        case let .table(table):
            let scrollX = self.scrollOffset(forTopLevel: table)
            let needsClip = table.isHorizontallyScrollable
            ctx.saveGState()
            if needsClip {
                let clipRect = NSRect(
                    x: table.frame.minX,
                    y: table.frame.minY - 2,
                    width: table.frame.width,
                    height: table.frame.height + 4
                )
                ctx.clip(to: clipRect)
            }
            let gridOffsetY: CGFloat = table.titleFrame?.height ?? 0.0

            if let titleFrame = table.titleFrame, let titleLayout = table.titleSubLayout {
                ctx.saveGState()
                ctx.translateBy(x: table.frame.minX + titleFrame.minX, y: table.frame.minY + titleFrame.minY)
                for sub in titleLayout.items {
                    self.drawItem(sub, in: ctx, theme: theme)
                }
                ctx.restoreGState()
            }

            ctx.translateBy(x: table.frame.minX - scrollX, y: table.frame.minY)

            ctx.saveGState()
            ctx.translateBy(x: 0, y: gridOffsetY)

            let lineWidth: CGFloat = 1.0
            let drawOuterFrame: CGRect
            if needsClip {
                // Anchor the outer rounded rect to the visible viewport so its corners
                // stay on-screen; cells/internal lines scroll behind it.
                drawOuterFrame = CGRect(
                    x: scrollX + lineWidth / 2,
                    y: table.outerFrame.minY,
                    width: table.frame.width - lineWidth,
                    height: table.outerFrame.height
                )
            } else {
                drawOuterFrame = table.outerFrame
            }
            let outerPath = CGPath(
                roundedRect: drawOuterFrame,
                cornerWidth: table.outerCornerRadius,
                cornerHeight: table.outerCornerRadius,
                transform: nil
            )

            ctx.saveGState()
            ctx.addPath(outerPath)
            ctx.clip()

            for cell in table.cells {
                if let bg = cell.backgroundColor {
                    ctx.setFillColor(bg.cgColor)
                    ctx.fill(cell.frame)
                }
            }

            ctx.setFillColor(table.borderColor.cgColor)
            for line in table.horizontalLines { ctx.fill(line) }
            for line in table.verticalLines   { ctx.fill(line) }

            ctx.restoreGState()

            // The rounded path is still used above as the clip, so cell fills keep their rounded
            // corners on an unbordered striped table; only the stroke itself is gated.
            if table.bordered {
                ctx.setStrokeColor(table.borderColor.cgColor)
                ctx.setLineWidth(lineWidth)
                ctx.addPath(outerPath)
                ctx.strokePath()
            }

            for cell in table.cells {
                guard let sub = cell.subLayout else { continue }
                ctx.saveGState()
                ctx.translateBy(x: cell.frame.minX, y: cell.frame.minY)
                for subItem in sub.items {
                    self.drawItem(subItem, in: ctx, theme: theme)
                }
                ctx.restoreGState()
            }

            ctx.restoreGState()
            ctx.restoreGState()

            if needsClip, let idx = self.tableIndex(forFrame: table.frame), let rects = self.tableScrollerRects(idx) {
                ctx.saveGState()
                let trackColor = table.borderColor.withAlphaComponent(0.25)
                let trackPath = CGPath(roundedRect: rects.track, cornerWidth: rects.track.height / 2, cornerHeight: rects.track.height / 2, transform: nil)
                ctx.setFillColor(trackColor.cgColor)
                ctx.addPath(trackPath)
                ctx.fillPath()
                let isDragging = self.tableScrollerDrag?.index == idx
                let thumbAlpha: CGFloat = isDragging ? 0.85 : 0.55
                let thumbColor = (theme.textCategories.paragraph.color).withAlphaComponent(thumbAlpha)
                let thumbPath = CGPath(roundedRect: rects.thumb, cornerWidth: rects.thumb.height / 2, cornerHeight: rects.thumb.height / 2, transform: nil)
                ctx.setFillColor(thumbColor.cgColor)
                ctx.addPath(thumbPath)
                ctx.fillPath()
                ctx.restoreGState()
            }

        case let .formula(formula):
            ctx.saveGState()
            ctx.translateBy(x: formula.frame.minX, y: formula.frame.minY)

            if formula.isScrollable {
                ctx.saveGState()
                ctx.clip(to: CGRect(origin: .zero, size: formula.frame.size))
                if let cg = formula.attachment.rendered.image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    ctx.saveGState()
                    ctx.translateBy(x: formula.imageFrame.minX, y: formula.imageFrame.maxY)
                    ctx.scaleBy(x: 1.0, y: -1.0)
                    ctx.draw(cg, in: CGRect(origin: .zero, size: formula.imageFrame.size))
                    ctx.restoreGState()
                }
                ctx.restoreGState()
            } else {
                if let cg = formula.attachment.rendered.image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    ctx.saveGState()
                    ctx.translateBy(x: formula.imageFrame.minX, y: formula.imageFrame.maxY)
                    ctx.scaleBy(x: 1.0, y: -1.0)
                    ctx.draw(cg, in: CGRect(origin: .zero, size: formula.imageFrame.size))
                    ctx.restoreGState()
                }
            }
            ctx.restoreGState()

        case let .buttonRow(row):
            for entry in row.buttons {
                instantPageDrawButton(
                    entry.attachment,
                    in: entry.frame.offsetBy(dx: row.frame.minX, dy: row.frame.minY),
                    context: ctx,
                    theme: theme,
                    isInline: false
                )
            }

        case .anchor:
            break
        case .mediaImage, .mediaVideo, .mediaMap:
            // Grey box doubles as a loading background. For top-level media a real
            // InstantPageMediaView (see reconcileMediaViews) is hosted as a subview on top of it;
            // for media drawn in-context (e.g. table cells, or when no context is available) the
            // box is what shows.
            if case let .mediaVideo(m) = item {
                if m.isFile {
                    break
                }
                if let file = m.media.media as? TelegramMediaFile, file.isMusicFile || file.isVoice {
                    break
                }
            }
            ctx.saveGState()
            let path = CGPath(roundedRect: item.frame, cornerWidth: 8.0, cornerHeight: 8.0, transform: nil)
            ctx.setFillColor(theme.codeBlockBackgroundColor.cgColor)
            ctx.addPath(path)
            ctx.fillPath()
            ctx.restoreGState()
        }
    }

    private func clearBubbleSelection() {
        self.hasLocalSelection = false
        if let layout = self.currentLayout {
            clearSelectRectsRecursive(in: layout)
        }
        for body in self.detailsBodies.values { body.clearBubbleSelection() }
        self.needsDisplay = true
        self.setThinkingContentNeedsDisplay()
    }

    private struct LogicalEntity {
        enum Kind {
            case text(InstantPageTextItem, InstantPageTextLine)
            case formula(InstantPageV2FormulaItem)
        }
        let kind: Kind
        let textOriginInView: CGPoint
        let frameInView: NSRect
    }

    private func collectEntities(layout: InstantPageV2Layout, originInView: CGPoint, into result: inout [LogicalEntity]) {
        for item in layout.items {
            switch item {
            case let .text(text):
                let textOrigin = CGPoint(x: originInView.x + text.frame.minX,
                                         y: originInView.y + text.frame.minY)
                for line in text.textItem.lines {
                    let lf = text.textItem.alignedLineFrame(line)
                    let frameInView = NSRect(
                        x: textOrigin.x + lf.minX,
                        y: textOrigin.y + lf.minY,
                        width: lf.width,
                        height: lf.height
                    )
                    result.append(LogicalEntity(
                        kind: .text(text.textItem, line),
                        textOriginInView: textOrigin,
                        frameInView: frameInView
                    ))
                }
            case let .codeBlock(block):
                let textOrigin = CGPoint(
                    x: originInView.x + block.frame.minX + block.textItem.frame.minX,
                    y: originInView.y + block.frame.minY + block.textItem.frame.minY
                )
                for line in block.textItem.lines {
                    let frameInView = NSRect(
                        x: textOrigin.x + line.frame.minX,
                        y: textOrigin.y + line.frame.minY,
                        width: line.frame.width,
                        height: line.frame.height
                    )
                    result.append(LogicalEntity(
                        kind: .text(block.textItem, line),
                        textOriginInView: textOrigin,
                        frameInView: frameInView
                    ))
                }
            case let .formula(formula):
                let frameInView = NSRect(
                    x: originInView.x + formula.frame.minX,
                    y: originInView.y + formula.frame.minY,
                    width: formula.frame.width,
                    height: formula.frame.height
                )
                result.append(LogicalEntity(
                    kind: .formula(formula),
                    textOriginInView: CGPoint(x: frameInView.minX, y: frameInView.minY),
                    frameInView: frameInView
                ))
            case let .table(table):
                let tableMinX = table.frame.minX - self.scrollOffset(forTopLevel: table)
                if let titleLayout = table.titleSubLayout, let titleFrame = table.titleFrame {
                    let titleOriginInView = CGPoint(
                        x: originInView.x + table.frame.minX + titleFrame.minX,
                        y: originInView.y + table.frame.minY + titleFrame.minY
                    )
                    collectEntities(layout: titleLayout, originInView: titleOriginInView, into: &result)
                }
                let gridOffsetY: CGFloat = table.titleFrame?.height ?? 0
                for cell in table.cells {
                    guard let sub = cell.subLayout else { continue }
                    let cellOriginInView = CGPoint(
                        x: originInView.x + tableMinX + cell.frame.minX,
                        y: originInView.y + table.frame.minY + cell.frame.minY + gridOffsetY
                    )
                    collectEntities(layout: sub, originInView: cellOriginInView, into: &result)
                }
            default:
                break
            }
        }
    }

    private func clearSelectRectsRecursive(in layout: InstantPageV2Layout) {
        for item in layout.items {
            switch item {
            case let .text(text):
                for line in text.textItem.lines { line.selectRect = .zero }
            case let .codeBlock(block):
                for line in block.textItem.lines { line.selectRect = .zero }
            case let .table(table):
                if let title = table.titleSubLayout { clearSelectRectsRecursive(in: title) }
                for cell in table.cells {
                    if let sub = cell.subLayout { clearSelectRectsRecursive(in: sub) }
                }
            default:
                break
            }
        }
    }

    private func applySelectRects(to textItem: InstantPageTextItem, range: NSRange) {
        for line in textItem.lines {
            let inter = NSIntersectionRange(line.range, range)
            if inter.length == 0 {
                line.selectRect = .zero
                continue
            }
            let startOffset = CTLineGetOffsetForStringIndex(line.line, inter.location, nil)
            let endOffset = CTLineGetOffsetForStringIndex(line.line, inter.location + inter.length, nil)
            // Use the alignment-applied line frame so a centered (pull-quote) or right-aligned line's
            // selection highlight lines up with the DRAWN text, not the raw left-based `line.frame`.
            let lf = textItem.alignedLineFrame(line)
            line.selectRect = NSMakeRect(
                lf.minX + startOffset,
                lf.minY - 2,
                endOffset - startOffset,
                lf.height + 6
            )
        }
    }

    public func linkItem(at point: NSPoint) -> InstantPageUrlItem? {
        if case let .link(link)? = self.interactiveTarget(at: point) {
            return link
        }
        return nil
    }

}

// MARK: - Slideshow hosting

private final class InstantPageV2SlideMediaView: View {
    private var content: ChatMediaContentView?
    var mediaView: NSView? { return self.content }
    private(set) var media: InstantPageMedia?
    var onScrollWheel: ((NSEvent) -> Void)?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }
    required convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func scrollWheel(with event: NSEvent) {
        self.onScrollWheel?(event)
    }

    deinit {
        self.clean()
    }

    func clean() {
        self.content?.willRemove()
        self.content?.clean()
        self.content?.removeFromSuperview()
        self.content = nil
    }

    func update(media: InstantPageMedia, context: any AccountContextProtocol, parent: Message, parameters: ChatMediaLayoutParameters, size: NSSize, squareCorners: Bool) {
        self.media = media
        let cls = ChatLayoutUtils.contentNode(for: media.media)
        let view: ChatMediaContentView
        if let existing = self.content, existing.isKind(of: cls) {
            view = existing
        } else {
            self.clean()
            view = cls.init(frame: CGRect(origin: .zero, size: size))
            self.addSubview(view)
            self.content = view
        }
        (view as? ChatInteractiveContentView)?.squareCorners = squareCorners
        view.update(with: media.media, size: size, context: context, parent: parent, parameters: parameters, animated: false)
        view.frame = CGRect(origin: .zero, size: size)
        view.updateLayout(size: size, transition: .immediate)
    }

    override func layout() {
        super.layout()
        self.content?.frame = bounds
        self.content?.updateLayout(size: bounds.size, transition: .immediate)
    }
}

public final class InstantPageV2SlideshowView: View, HorizontalScrollConsuming {
    private enum ScrollAxis {
        case horizontal
        case vertical
    }

    private let pagesView = View(frame: .zero)
    private let dotsView = InstantPageV2SlideshowDotsView(frame: .zero)
    private var slideViews: [InstantPageV2SlideMediaView] = []
    private var currentKey: [Int] = []
    private var currentPage: Int = 0
    public var currentMediaIndex: Int? {
        guard self.slideViews.indices.contains(self.currentPage) else { return nil }
        return self.slideViews[self.currentPage].media?.index
    }
    private var scrollAxis: ScrollAxis?
    private var isDragging: Bool = false
    private var dragOffset: CGFloat = 0
    private var lastScrollDeltaX: CGFloat = 0
    private var mouseMonitor: Any?

    public var cornerRadius: CGFloat = 8.0 {
        didSet {
            guard cornerRadius != oldValue else { return }
            self.layer?.cornerRadius = cornerRadius
        }
    }

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.layer?.cornerRadius = 8.0
        self.layer?.masksToBounds = true
        self.addSubview(self.pagesView)
        self.dotsView.isEventLess = true
        self.addSubview(self.dotsView)
    }
    public required convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        self.removeMouseMonitor()
    }

    public func consumesHorizontalScroll(atWindowPoint windowPoint: NSPoint) -> Bool {
        return self.slideViews.count > 1
    }

    public func clean() {
        self.isDragging = false
        self.removeMouseMonitor()
        self.pagesView.layer?.removeAllAnimations()
        self.slideViews.forEach { $0.clean(); $0.removeFromSuperview() }
        self.slideViews.removeAll()
        self.currentKey = []
        self.currentPage = 0
    }

    var currentMedia: Media? {
        guard self.slideViews.indices.contains(self.currentPage) else { return nil }
        return self.slideViews[self.currentPage].media?.media
    }

    func selectMedia(at index: Int) {
        guard let page = self.slideViews.firstIndex(where: { $0.media?.index == index }) else { return }
        self.endDrag()
        self.pagesView.layer?.removeAllAnimations()
        self.currentPage = page
        self.updatePagesLayout()
        self.dotsView.update(count: self.slideViews.count, page: page)
        self.updateSlidesPlayback()
        self.layoutSubtreeIfNeeded()
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            self.endDrag()
        }
    }

    public func configure(medias: [InstantPageMedia], context: any AccountContextProtocol, config: (Media, CGSize, Int, Bool) -> (parent: Message, parameters: ChatMediaLayoutParameters)?, size: NSSize) {
        let key = medias.map { $0.index }
        if key != self.currentKey {
            self.currentKey = key
            self.endDrag()
            self.pagesView.layer?.removeAllAnimations()
            self.currentPage = 0
            self.slideViews.forEach { $0.clean(); $0.removeFromSuperview() }
            self.slideViews.removeAll()
            for media in medias {
                guard let (parent, parameters) = config(media.media, size, media.index, false) else { continue }
                let slide = InstantPageV2SlideMediaView(frame: CGRect(origin: .zero, size: size))
                slide.onScrollWheel = { [weak self] event in
                    self?.handleSlideScroll(event)
                }
                slide.update(media: media, context: context, parent: parent, parameters: parameters, size: size, squareCorners: self.cornerRadius <= 0)
                self.slideViews.append(slide)
                self.pagesView.addSubview(slide)
            }
        } else {
            for slide in self.slideViews {
                guard let media = medias.first(where: { $0.index == slide.media?.index }),
                      let (parent, parameters) = config(media.media, size, media.index, false) else { continue }
                slide.update(media: media, context: context, parent: parent, parameters: parameters, size: size, squareCorners: self.cornerRadius <= 0)
            }
        }
        self.dotsView.update(count: self.slideViews.count, page: self.currentPage)
        self.updatePagesLayout()
        self.updateSlidesPlayback()
    }

    public override func layout() {
        super.layout()
        self.updatePagesLayout()
    }

    private func updatePagesLayout() {
        let size = self.bounds.size
        for (i, slide) in self.slideViews.enumerated() {
            slide.frame = CGRect(x: CGFloat(i) * size.width, y: 0, width: size.width, height: size.height)
        }
        let maxOffset = CGFloat(max(0, self.slideViews.count - 1)) * size.width
        var offset = CGFloat(self.currentPage) * size.width
        if self.isDragging {
            let clamped = min(max(self.dragOffset, 0), maxOffset)
            offset = clamped + (self.dragOffset - clamped) / 3.0
        }
        let pagesFrame = CGRect(x: -offset, y: 0, width: maxOffset + size.width, height: size.height)
        if self.pagesView.frame != pagesFrame {
            self.pagesView.frame = pagesFrame
        }
        self.dotsView.frame = CGRect(x: 0, y: size.height - 24, width: size.width, height: 24)
    }

    private func handleSlideScroll(_ event: NSEvent) {
        if event.phase == .mayBegin || event.phase == .began {
            self.endDrag()
            self.scrollAxis = nil
        }
        if self.scrollAxis == nil, !event.phase.isEmpty, event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 {
            let isHorizontal = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) && self.slideViews.count > 1
            self.scrollAxis = isHorizontal ? .horizontal : .vertical
            if isHorizontal {
                self.beginDrag()
            }
        }
        let isGesture = !event.phase.isEmpty || !event.momentumPhase.isEmpty
        guard isGesture, self.scrollAxis == .horizontal else {
            self.superview?.scrollWheel(with: event)
            return
        }
        switch event.phase {
        case .began, .changed:
            let width = self.bounds.width
            self.dragOffset = max(-width, min(CGFloat(self.slideViews.count) * width, self.dragOffset - event.scrollingDeltaX))
            self.lastScrollDeltaX = event.scrollingDeltaX
            self.updatePagesLayout()
        case .ended, .cancelled:
            self.endDrag()
            self.superview?.scrollWheel(with: event)
        default:
            break
        }
    }

    private func beginDrag() {
        self.dragOffset = -(self.pagesView.layer?.presentation()?.frame.minX ?? self.pagesView.frame.minX)
        self.pagesView.layer?.removeAllAnimations()
        self.lastScrollDeltaX = 0
        self.isDragging = true
        self.removeMouseMonitor()
        self.mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            self?.endDrag()
            return event
        }
    }

    private func endDrag() {
        guard self.isDragging else {
            return
        }
        self.isDragging = false
        self.removeMouseMonitor()
        let width = self.bounds.width
        guard width > 0, !self.slideViews.isEmpty else {
            return
        }
        let position = self.dragOffset / width
        let page = self.lastScrollDeltaX < -2 ? ceil(position) : self.lastScrollDeltaX > 2 ? floor(position) : round(position)
        self.currentPage = max(0, min(self.slideViews.count - 1, Int(page)))
        self.dotsView.update(count: self.slideViews.count, page: self.currentPage)
        let frame = CGRect(origin: NSMakePoint(-CGFloat(self.currentPage) * width, 0), size: self.pagesView.frame.size)
        ContainedViewLayoutTransition.animated(duration: 0.35, curve: .spring).updateFrame(view: self.pagesView, frame: frame, completion: { [weak self] _ in
            self?.updateSlidesPlayback()
        })
    }

    private func removeMouseMonitor() {
        if let monitor = self.mouseMonitor {
            NSEvent.removeMonitor(monitor)
            self.mouseMonitor = nil
        }
    }

    private func updateSlidesPlayback() {
        for slide in self.slideViews {
            (slide.mediaView as? ChatInteractiveContentView)?.updatePlayerIfNeeded()
        }
    }
}

private final class InstantPageV2SlideshowDotsView: View {
    private var dots: [CALayer] = []

    func update(count: Int, page: Int) {
        let visibleCount = count > 1 ? count : 0
        while self.dots.count > visibleCount {
            self.dots.removeLast().removeFromSuperlayer()
        }
        while self.dots.count < visibleCount {
            let dot = CALayer()
            dot.cornerRadius = 3
            self.layer?.addSublayer(dot)
            self.dots.append(dot)
        }
        for (i, dot) in self.dots.enumerated() {
            dot.backgroundColor = (i == page ? NSColor.white : NSColor.white.withAlphaComponent(0.5)).cgColor
        }
        self.needsLayout = true
    }

    override func layout() {
        super.layout()
        let startX = floor((self.bounds.width - CGFloat(self.dots.count - 1) * 12 - 6) / 2)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, dot) in self.dots.enumerated() {
            dot.frame = CGRect(x: startX + CGFloat(i) * 12, y: floor((self.bounds.height - 6) / 2), width: 6, height: 6)
        }
        CATransaction.commit()
    }
}
