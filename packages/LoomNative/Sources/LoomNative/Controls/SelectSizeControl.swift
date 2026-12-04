import Cocoa
import IdentifiedEquatable

public final class SelectSizeControl: View {
    public enum Mode: Equatable {
        case legacy(NSEdgeInsets)
        case modern(NSEdgeInsets)
    }

    public struct Colors: Equatable {
        public var accent: NSColor
        public var grayText: NSColor
        public var text: NSColor
        public var background: NSColor
        public var border: NSColor
        public var appearance: NSAppearance

        public init(accent: NSColor, grayText: NSColor, text: NSColor, background: NSColor, border: NSColor, appearance: NSAppearance) {
            self.accent = accent
            self.grayText = grayText
            self.text = text
            self.background = background
            self.border = border
            self.appearance = appearance
        }
    }

    public struct Model: ValueEquatable {
        public var count: Int
        public var titles: [String]?
        public var titlesImages: [CGImage?]?
        public var markers: (min: CGFloat, max: CGFloat)?
        public var mode: Mode
        public var colors: Colors

        public init(count: Int, titles: [String]? = nil, titlesImages: [CGImage?]? = nil, markers: (min: CGFloat, max: CGFloat)? = nil, mode: Mode, colors: Colors) {
            self.count = count
            self.titles = titles
            self.titlesImages = titlesImages
            self.markers = markers
            self.mode = mode
            self.colors = colors
        }

        public func isValueEqual(to rhs: Model) -> Bool {

            let lhs = self
            return lhs.count == rhs.count && lhs.titles == rhs.titles && lhs.titlesImages == rhs.titlesImages && lhs.markers?.min == rhs.markers?.min && lhs.markers?.max == rhs.markers?.max && lhs.mode == rhs.mode && lhs.colors == rhs.colors
        }
    }

    private struct Metrics {
        let centers: [CGFloat]
        let centerY: CGFloat
    }

    private static let thumbSize = NSMakeSize(32, 20)
    private static let liftedThumbSize = NSMakeSize(46, 28)
    private static let settleDuration: Double = 0.35
    private static let commitHold: CFTimeInterval = 1
    private static let applyDelay: Double = 0.42

    public private(set) var model: Model?
    public private(set) var current: Int = 0
    private var hostCurrent: Int = 0
    public var onSelect: ((Int) -> Void)?
    public var exposesAccessibility = false
    public var accessibilityValues: [String] = []

    private var availableRects: [NSRect] = []
    private let thumbView = View()
    private var nativeLens: LiquidGlassLensView?
    private var dragPosition: CGFloat?
    private var tracking = false
    private var lifted = false
    private var thumbPlaced = false
    private var committed: (value: Int, until: CFTimeInterval)?
    private var pendingSelect: DispatchWorkItem?
    private var shownPosition: CGFloat?
    private var positionAnimator: DisplayLinkAnimator?

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        thumbView.isEventLess = true
        thumbView.layer?.cornerRadius = SelectSizeControl.thumbSize.height / 2
        thumbView.layer?.borderWidth = 0.5
        thumbView.layer?.masksToBounds = false
        thumbView.layer?.shadowColor = NSColor.black.cgColor
        thumbView.layer?.shadowOpacity = 0.3
        thumbView.layer?.shadowRadius = 3
        thumbView.layer?.shadowOffset = NSMakeSize(0, 1)
        thumbView.layer?.shadowPath = CGPath(roundedRect: SelectSizeControl.thumbSize.bounds, cornerWidth: SelectSizeControl.thumbSize.height / 2, cornerHeight: SelectSizeControl.thumbSize.height / 2, transform: nil)
        addSubview(thumbView)
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(_ model: Model) {
        guard self.model != model else {
            return
        }
        self.model = model
        needsLayout = true
        needsDisplay = true
    }

    public func update(_ model: Model, current index: Int) {
        let changed = self.model != model
        self.model = model
        if !tracking {
            dragPosition = nil
            lifted = false
        }
        hostCurrent = index
        var next = index
        if let committed {
            if index == committed.value || CACurrentMediaTime() > committed.until || committed.value >= model.count {
                self.committed = nil
            } else {
                next = committed.value
            }
        }
        if changed || next != current {
            current = next
            needsLayout = true
            needsDisplay = true
        }
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        if let view, view !== self, view.isDescendant(of: self) {
            return self
        }
        return view
    }

    public override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed {
            needsDisplay = true
        }
    }

    private var lensEnabled: Bool {
        if #available(macOS 26.0, *) {
            return System.liquidGlass && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        }
        return false
    }

    private var liftsOnPress: Bool {
        return lensEnabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func markerNodes(_ model: Model) -> (min: (TextNodeLayout, TextNode), max: (TextNodeLayout, TextNode))? {
        guard let markers = model.markers else {
            return nil
        }
        let minNode = TextNode.layoutText(.initialize(string: "A", color: model.colors.text, font: .normal(markers.min)), model.colors.background, 1, .end, NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude), nil, false, .left)
        let maxNode = TextNode.layoutText(.initialize(string: "A", color: model.colors.text, font: .normal(markers.max)), model.colors.background, 1, .end, NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude), nil, false, .left)
        return (minNode, maxNode)
    }

    private func metrics(_ model: Model) -> Metrics? {
        guard model.count > 0 else {
            return nil
        }
        let left: CGFloat
        let right: CGFloat
        let count: CGFloat
        switch model.mode {
        case let .legacy(insets):
            left = insets.left
            right = insets.right
            count = CGFloat(model.count)
        case let .modern(insets):
            left = insets.left
            right = insets.right
            count = max(1, CGFloat(model.count) - 1)
        }
        var minWidth: CGFloat = 0
        var maxWidth: CGFloat = 0
        if let nodes = markerNodes(model) {
            minWidth = _focus(nodes.min.0.size).width
            maxWidth = _focus(nodes.max.0.size).width
        }
        let insetBetweenFont: CGFloat = model.markers != nil ? 20 : 0
        let width = frame.width - (left + minWidth) - (right + maxWidth) - insetBetweenFont * 2
        let minX = left + minWidth + insetBetweenFont
        let step = floorToScreenPixels(backingScaleFactor, width / count)
        return Metrics(centers: (0 ..< model.count).map { minX + step * CGFloat($0) }, centerY: _focus(SelectSizeControl.thumbSize).midY)
    }

    private func centerX(at position: CGFloat, _ metrics: Metrics) -> CGFloat {
        let centers = metrics.centers
        let clamped = min(max(position, 0), CGFloat(centers.count - 1))
        let lower = Int(clamped.rounded(.down))
        let upper = min(lower + 1, centers.count - 1)
        return centers[lower] + (centers[upper] - centers[lower]) * (clamped - CGFloat(lower))
    }

    private func position(at x: CGFloat, _ metrics: Metrics) -> CGFloat {
        let centers = metrics.centers
        guard centers.count > 1 else {
            return 0
        }
        let step = max(1, centers[1] - centers[0])
        return min(max((x - centers[0]) / step, 0), CGFloat(centers.count - 1))
    }

    private var targetPosition: CGFloat {
        return dragPosition ?? CGFloat(current)
    }

    private var renderedPosition: CGFloat {
        return shownPosition ?? targetPosition
    }

    private func thumbRect(at position: CGFloat, _ metrics: Metrics) -> NSRect {
        let size = SelectSizeControl.thumbSize
        let center = NSMakePoint(centerX(at: position, metrics), metrics.centerY)
        return NSMakeRect(center.x - size.width / 2, center.y - size.height / 2, size.width, size.height)
    }

    private func updateThumb(lens animation: LiquidGlassLensAnimation?) {
        guard let model, let metrics = metrics(model) else {
            thumbView.isHidden = true
            nativeLens?.reset()
            return
        }
        thumbView.isHidden = false
        thumbView.backgroundColor = .white
        thumbView.layer?.borderColor = model.colors.border.cgColor
        let previous = thumbPlaced ? thumbView.frame : thumbRect(at: renderedPosition, metrics)
        let rect = thumbRect(at: renderedPosition, metrics)
        if thumbView.frame != rect {
            thumbView.layer?.removeAnimation(forKey: "position")
            thumbView.layer?.removeAnimation(forKey: "bounds")
            thumbView.frame = rect
        }
        thumbPlaced = true
        if let animation {
            updateLens(target: thumbRect(at: targetPosition, metrics), from: previous, animation: animation)
        }
    }

    private func animatePosition(from: CGFloat) {
        positionAnimator?.invalidate()
        positionAnimator = nil
        let target = targetPosition
        guard abs(from - target) > 0.001 else {
            shownPosition = nil
            return
        }
        shownPosition = from
        positionAnimator = DisplayLinkAnimator(duration: SelectSizeControl.settleDuration, from: from, to: target, timingFunction: CAMediaTimingFunction(controlPoints: 0.5, 1.0 + 0.4 / 3.0, 1.0, 1.0), update: { [weak self] value in
            guard let self else { return }
            self.shownPosition = value
            self.needsDisplay = true
            self.updateThumb(lens: nil)
        }, completion: { [weak self] in
            guard let self else { return }
            self.positionAnimator = nil
            self.shownPosition = nil
            self.needsDisplay = true
            self.updateThumb(lens: nil)
        })
    }

    private func stopPositionAnimation() {
        positionAnimator?.invalidate()
        positionAnimator = nil
        shownPosition = nil
    }

    private func updateLens(target rest: NSRect, from: NSRect, animation: LiquidGlassLensAnimation) {
        guard lensEnabled, let model else {
            if let nativeLens {
                nativeLens.reset()
                nativeLens.removeFromSuperview()
                self.nativeLens = nil
            }
            thumbView.layer?.opacity = 1
            return
        }
        if lifted, nativeLens == nil, let lens = LiquidGlassLensView.make() {
            lens.frame = bounds
            addSubview(lens)
            nativeLens = lens
            lens.update(lensFrame: from, interactionProgress: 0, appearance: model.colors.appearance, backingScale: backingScaleFactor, animation: .immediate, contentSources: [])
        }
        guard let nativeLens else {
            thumbView.layer?.opacity = 1
            return
        }
        nativeLens.frame = bounds
        let size = SelectSizeControl.liftedThumbSize
        let frame = lifted ? NSMakeRect(rest.midX - size.width / 2, rest.midY - size.height / 2, size.width, size.height) : rest
        nativeLens.update(lensFrame: frame, interactionProgress: lifted ? 1 : 0, appearance: model.colors.appearance, backingScale: backingScaleFactor, animation: animation, contentSources: [])
        let opacity: Float = lifted && nativeLens.hasActiveSurface ? 0 : 1
        if thumbView.layer?.opacity != opacity {
            let previous = thumbView.layer?.presentation()?.opacity ?? thumbView.layer?.opacity ?? 1
            thumbView.layer?.opacity = opacity
            thumbView.layer?.animateAlpha(from: CGFloat(previous), to: CGFloat(opacity), duration: 0.2)
        }
    }

    private func setDragPosition(at x: CGFloat, model: Model, metrics: Metrics) {
        let position = self.position(at: x, metrics)
        dragPosition = position
        current = Int(position.rounded())
    }

    private func select(_ index: Int) {
        onSelect?(index)
    }

    public func step(_ delta: Int) -> Bool {
        guard let model, model.count > 0 else {
            return false
        }
        let next = min(model.count - 1, max(0, current + delta))
        guard next != current else {
            return false
        }
        current = next
        select(next)
        needsDisplay = true
        needsLayout = true
        return true
    }

    public override func mouseDown(with event: NSEvent) {
        guard let model, let metrics = metrics(model), let first = metrics.centers.first, let last = metrics.centers.last else {
            super.mouseDown(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        let area = NSMakeRect(first - 20, metrics.centerY - 16, last - first + 40, 32)
        guard area.contains(point) else {
            super.mouseDown(with: event)
            return
        }
        let from = renderedPosition
        tracking = true
        committed = nil
        pendingSelect?.cancel()
        pendingSelect = nil
        lifted = liftsOnPress
        setDragPosition(at: point.x, model: model, metrics: metrics)
        animatePosition(from: from)
        needsDisplay = true
        updateThumb(lens: .spring(duration: 0.4))
    }

    public override func mouseDragged(with event: NSEvent) {
        guard tracking, let model, let metrics = metrics(model) else {
            super.mouseDragged(with: event)
            return
        }
        stopPositionAnimation()
        setDragPosition(at: convert(event.locationInWindow, from: nil).x, model: model, metrics: metrics)
        needsDisplay = true
        updateThumb(lens: .immediate)
    }

    public override func mouseUp(with event: NSEvent) {
        guard tracking, let model, model.count > 0 else {
            super.mouseUp(with: event)
            return
        }
        let from = renderedPosition
        tracking = false
        lifted = false
        let index = min(max(Int(targetPosition.rounded()), 0), model.count - 1)
        dragPosition = nil
        current = index
        animatePosition(from: from)
        needsDisplay = true
        updateThumb(lens: .spring(duration: 0.4))
        pendingSelect?.cancel()
        pendingSelect = nil
        if hostCurrent != current {
            committed = (current, CACurrentMediaTime() + SelectSizeControl.applyDelay + SelectSizeControl.commitHold)
            let select = DispatchWorkItem { [weak self] in
                self?.pendingSelect = nil
                self?.select(index)
            }
            pendingSelect = select
            DispatchQueue.main.asyncAfter(deadline: .now() + SelectSizeControl.applyDelay, execute: select)
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            tracking = false
            lifted = false
            dragPosition = nil
            stopPositionAnimation()
            nativeLens?.reset()
        }
    }

    private func _focus(_ size: NSSize) -> NSRect {
        var focus = self.focus(size)
        if let model, model.titles != nil {
            switch model.mode {
            case .legacy:
                focus.origin.y += 20
            case let .modern(insets):
                focus.origin.y += (24 - insets.bottom)
            }
        }
        return focus
    }

    public override func resetCursorRects() {
        for rect in availableRects {
            addCursorRect(rect, cursor: NSCursor.pointingHand)
        }
    }

    public override func layout() {
        super.layout()
        updateThumb(lens: .immediate)
    }

    public override func draw(_ layer: CALayer, in ctx: CGContext) {
        super.draw(layer, in: ctx)

        guard let model, model.count > 0 else { return }

        let colors = model.colors
        let left: CGFloat
        let right: CGFloat
        let count: CGFloat
        let titleColor: NSColor
        switch model.mode {
        case let .legacy(insets):
            left = insets.left
            right = insets.right
            count = CGFloat(model.count)
            titleColor = colors.text
        case let .modern(insets):
            left = insets.left
            right = insets.right
            count = max(1, CGFloat(model.count) - 1)
            titleColor = colors.grayText
        }

        let nodes = markerNodes(model)
        let minF = _focus(nodes?.min.0.size ?? NSZeroSize)
        let maxF = _focus(nodes?.max.0.size ?? NSZeroSize)

        if let nodes {
            nodes.min.1.draw(NSMakeRect(left, minF.minY, minF.width, minF.height), in: ctx, backingScaleFactor: backingScaleFactor, backgroundColor: colors.background)
            nodes.max.1.draw(NSMakeRect(frame.width - right - maxF.width, maxF.minY, maxF.width, maxF.height), in: ctx, backingScaleFactor: backingScaleFactor, backgroundColor: colors.background)
        }

        let insetBetweenFont: CGFloat = model.markers != nil ? 20 : 0
        let width: CGFloat = frame.width - (left + minF.width) - (right + maxF.width) - insetBetweenFont * 2
        let per = floorToScreenPixels(backingScaleFactor, width / count)

        ctx.setFillColor(colors.accent.cgColor)
        let lineSize = NSMakeSize(width, 2)
        let lc = _focus(lineSize)
        let minX = left + minF.width + insetBetweenFont
        let interactionRect = NSMakeRect(minX, lc.minY, lc.width, lc.height)
        ctx.fill(interactionRect)

        let current: CGFloat = renderedPosition
        let selectSize = NSMakeSize(20, 20)
        let selectPoint = NSMakePoint(minX + per * current - selectSize.width / 2, _focus(selectSize).minY)

        ctx.setFillColor(colors.grayText.cgColor)
        let unMinX = selectPoint.x + selectSize.width / 2
        ctx.fill(NSMakeRect(unMinX, lc.minY, lc.maxX - unMinX, lc.height))

        let titles = model.titles
        for i in 0 ..< model.count {
            let perSize = NSMakeSize(10, 10)
            let perF = _focus(perSize)
            let point = NSMakePoint(minX + per * CGFloat(i) - (i > 0 ? perSize.width / 2 : 0), perF.minY)
            ctx.setFillColor(colors.background.cgColor)
            ctx.fill(NSMakeRect(point.x, point.y, perSize.width, perSize.height))

            ctx.setFillColor(CGFloat(i) <= current + 0.001 ? colors.accent.cgColor : colors.grayText.cgColor)
            ctx.fillEllipse(in: NSMakeRect(point.x + perSize.width / 2 - 2, point.y + 3, 4, 4))

            switch model.mode {
            case .legacy:
                if let titles, titles.count == model.count {
                    let titleNode = TextNode.layoutText(.initialize(string: titles[i], color: titleColor, font: .normal(.short)), colors.background, 1, .end, NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude), nil, false, .left)
                    let titleRect = NSMakeRect(min(max(point.x - titleNode.0.size.width / 2 + 3, minX), frame.width - titleNode.0.size.width - minX), point.y - 15 - titleNode.0.size.height, titleNode.0.size.width, titleNode.0.size.height)
                    if let images = model.titlesImages, i < images.count, let image = images[i] {
                        ctx.draw(image, in: CGRect(origin: NSMakePoint(titleRect.minX - image.backingSize.width, titleRect.minY), size: image.backingSize))
                    }
                    titleNode.1.draw(titleRect, in: ctx, backingScaleFactor: backingScaleFactor, backgroundColor: colors.background)
                }
            case .modern:
                if let titles, titles.count == model.count, titles.count > 1 {
                    let titleNode = TextNode.layoutText(.initialize(string: titles[i], color: titleColor, font: .normal(.short)), colors.background, 1, .end, NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude), nil, false, .left)
                    var rect = NSMakeRect(min(max(point.x - titleNode.0.size.width / 2 + 4, minX), frame.width - titleNode.0.size.width - minX), point.y - 15 - titleNode.0.size.height, titleNode.0.size.width, titleNode.0.size.height)
                    if i == titles.count - 1 {
                        rect.origin.x = min(rect.minX, (point.x + 5) - titleNode.0.size.width)
                    }
                    if let images = model.titlesImages, i < images.count, let image = images[i] {
                        ctx.draw(image, in: CGRect(origin: NSMakePoint(rect.minX - image.backingSize.width + 4, rect.minY), size: image.backingSize))
                        rect.origin.x += 6
                    }
                    titleNode.1.draw(rect, in: ctx, backingScaleFactor: backingScaleFactor, backgroundColor: colors.background)
                }
            }
        }

        if let titles, titles.count == 1, let title = titles.first {
            let titleNode = TextNode.layoutText(.initialize(string: title, color: titleColor, font: .normal(.short)), colors.background, 1, .end, NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude), nil, false, .left)
            let y: CGFloat
            switch model.mode {
            case .legacy:
                y = _focus(NSMakeSize(10, 10)).minY - 15 - titleNode.0.size.height
            case let .modern(insets):
                y = insets.top
            }
            titleNode.1.draw(NSMakeRect(_focus(titleNode.0.size).minX, y, titleNode.0.size.width, titleNode.0.size.height), in: ctx, backingScaleFactor: backingScaleFactor, backgroundColor: colors.background)
        }

        var rects: [NSRect] = []
        for i in 0 ..< model.count {
            let perF = _focus(selectSize)
            let point = NSMakePoint(interactionRect.minX + per * CGFloat(i) - selectSize.width / 2, perF.minY)
            rects.append(NSMakeRect(point.x, point.y, selectSize.width, selectSize.height))
        }
        if rects != availableRects {
            availableRects = rects
            window?.invalidateCursorRects(for: self)
        }

        updateThumb(lens: .immediate)
    }

    public override func accessibilityRole() -> NSAccessibility.Role? {
        return exposesAccessibility ? .slider : super.accessibilityRole()
    }

    public override func isAccessibilityElement() -> Bool {
        return exposesAccessibility
    }

    public override func accessibilityValue() -> Any? {
        guard exposesAccessibility else {
            return super.accessibilityValue()
        }
        return current < accessibilityValues.count ? accessibilityValues[current] : nil
    }

    public override func accessibilityPerformIncrement() -> Bool {
        return step(1)
    }

    public override func accessibilityPerformDecrement() -> Bool {
        return step(-1)
    }
}
