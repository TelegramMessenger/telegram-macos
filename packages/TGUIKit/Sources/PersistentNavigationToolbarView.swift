import Cocoa
import CoreText

public protocol NavigationToolbarHistoryProvider: AnyObject {
    var canNavigateBack: Bool { get }
    var canNavigateForward: Bool { get }
    func navigateBack(in navigation: NavigationViewController)
    func navigateForward(in navigation: NavigationViewController)
    func showsToolbar(for controller: ViewController) -> Bool
    func canReopenWithForward(_ controller: ViewController) -> Bool
}

private final class BackForwardAccessibilityButton: NSAccessibilityElement {
    var onPress: (() -> Void)?

    override func accessibilityPerformPress() -> Bool {
        guard isAccessibilityEnabled(), let onPress else { return false }
        onPress()
        return true
    }
}

private final class BackForwardSegmentContentView: View {
    enum Segment {
        case back
        case forward
    }

    var canGoBack: Bool = false {
        didSet {
            if canGoBack != oldValue {
                needsDisplay = true
            }
        }
    }

    var canGoForward: Bool = false {
        didSet {
            if canGoForward != oldValue {
                needsDisplay = true
            }
        }
    }

    var hovered: Segment? = nil {
        didSet {
            if hovered != oldValue {
                needsDisplay = true
            }
        }
    }

    var pressed: Segment? = nil {
        didSet {
            if pressed != oldValue {
                needsDisplay = true
            }
        }
    }

    var overrideTextColor: NSColor? = nil {
        didSet {
            if overrideTextColor != oldValue {
                needsDisplay = true
            }
        }
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundColor = .clear
        layer?.masksToBounds = true
        isEventLess = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        backgroundColor = .clear
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = frame.size != newSize
        super.setFrameSize(newSize)
        if changed {
            needsDisplay = true
        }
    }

    override func draw(_ layer: CALayer, in ctx: CGContext) {
        let w = bounds.width
        let h = bounds.height
        let half = w / 2
        let text = overrideTextColor ?? presentation.colors.text

        ctx.clear(bounds)
        let capsule = CGPath(roundedRect: bounds, cornerWidth: h / 2, cornerHeight: h / 2, transform: nil)
        ctx.addPath(capsule)
        ctx.clip()

        let activeHighlight = (pressed == .back && canGoBack) || (pressed == .forward && canGoForward)
            || (hovered == .back && canGoBack) || (hovered == .forward && canGoForward)

        func drawHighlight(_ segment: Segment, enabled: Bool) {
            guard enabled else { return }
            let alpha: CGFloat
            if pressed == segment {
                alpha = 0.14
            } else if hovered == segment {
                alpha = 0.08
            } else {
                return
            }
            let inset: CGFloat = 5
            let diameter = h - inset * 2
            let x = segment == .back ? inset : (w - inset - diameter)
            let rect = CGRect(x: x, y: inset, width: diameter, height: diameter)
            let path = CGPath(roundedRect: rect, cornerWidth: diameter / 2, cornerHeight: diameter / 2, transform: nil)
            ctx.setFillColor(text.withAlphaComponent(alpha).cgColor)
            ctx.addPath(path)
            ctx.fillPath()
        }

        drawHighlight(.back, enabled: canGoBack)
        drawHighlight(.forward, enabled: canGoForward)

        if !activeHighlight {
            let dividerHeight: CGFloat = 18
            let dividerRect = CGRect(x: floor(half) - 0.5, y: (h - dividerHeight) / 2, width: 1, height: dividerHeight)
            ctx.setFillColor(text.withAlphaComponent(0.18).cgColor)
            ctx.fill(dividerRect)
        }

        let backTemplate = #imageLiteral(resourceName: "Icon_NavigationBack")
        let backColor = text.withAlphaComponent(canGoBack ? 0.92 : 0.28)
        let forwardColor = text.withAlphaComponent(canGoForward ? 0.92 : 0.28)
        let backImage = backTemplate.precomposed(backColor, flipVertical: true)
        let forwardImage = backTemplate.precomposed(forwardColor, flipVertical: true, flipHorizontal: true)

        let iconSize = backImage.backingSize
        let iconY = floorToScreenPixels(backingScaleFactor, (h - iconSize.height) / 2)
        let backX = floorToScreenPixels(backingScaleFactor, (half - iconSize.width) / 2 + 1)
        let forwardX = floorToScreenPixels(backingScaleFactor, half + (half - iconSize.width) / 2 - 1)

        ctx.draw(backImage, in: CGRect(x: backX, y: iconY, width: iconSize.width, height: iconSize.height))
        ctx.draw(forwardImage, in: CGRect(x: forwardX, y: iconY, width: iconSize.width, height: iconSize.height))
    }
}

private final class BackForwardSegmentPill: Control {
    static let size = NSSize(width: 76, height: 40)

    private let glassView: LiquidGlassView
    private let contentView: BackForwardSegmentContentView
    private var trackingAreaRef: NSTrackingArea?
    private var startedSegment: BackForwardSegmentContentView.Segment?
    private let dragBlocker = WindowDragBlocker()
    private let backAccessibility = BackForwardAccessibilityButton()
    private let forwardAccessibility = BackForwardAccessibilityButton()
    private var glassSettingObserver: NSObjectProtocol?

    var onBack: (() -> Void)?
    var onForward: (() -> Void)?

    var canGoBack: Bool {
        get { contentView.canGoBack }
        set { contentView.canGoBack = newValue }
    }

    var canGoForward: Bool {
        get { contentView.canGoForward }
        set { contentView.canGoForward = newValue }
    }

    func setAppearance(tint: NSColor?, colored: Bool) {
        glassView.customTint = tint
        contentView.overrideTextColor = colored ? .white : nil
    }

    required init(frame frameRect: NSRect) {
        self.glassView = LiquidGlassView(frame: NSRect(origin: .zero, size: BackForwardSegmentPill.size), cornerRadius: 999, hasShadow: true, hasBorder: true)
        self.contentView = BackForwardSegmentContentView(frame: NSRect(origin: .zero, size: BackForwardSegmentPill.size))
        super.init(frame: frameRect)
        backgroundColor = .clear
        layer?.masksToBounds = false
        animates = false
        scaleOnClick = true
        addSubview(glassView)
        addSubview(contentView)
        interactiveGlassView = glassView
        interactiveGlassTransformView = self
        glassSettingObserver = NotificationCenter.default.addObserver(forName: systemLiquidGlassDidChange, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.glassView.updateLocalizationAndTheme(theme: presentation)
        }
    }

    deinit {
        if let glassSettingObserver {
            NotificationCenter.default.removeObserver(glassSettingObserver)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool {
        return false
    }

    override func isAccessibilityElement() -> Bool {
        return false
    }

    override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled, !TGUIKitAccessibility.isVisuallyHidden(self) else { return [] }
        let half = bounds.width / 2
        let buttons = [
            (backAccessibility, "VoiceOver.Common.Back", canGoBack, onBack, CGFloat(0)),
            (forwardAccessibility, "VoiceOver.Common.Next", canGoForward, onForward, half)
        ]
        for (element, label, enabled, action, x) in buttons {
            element.setAccessibilityParent(self)
            element.setAccessibilityRole(.button)
            element.setAccessibilityLabel(localizedString(label))
            element.setAccessibilityEnabled(enabled)
            element.setAccessibilityFrameInParentSpace(NSRect(x: x, y: 0, width: half, height: bounds.height))
            element.onPress = action
        }
        return [backAccessibility, forwardAccessibility]
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        return accessibilityChildren()?.first { ($0 as? NSAccessibilityElement)?.accessibilityFrame().contains(point) == true } ?? self
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        glassView.updateLocalizationAndTheme(theme: theme)
        contentView.updateLocalizationAndTheme(theme: theme)
    }

    override func layout() {
        super.layout()
        glassView.frame = bounds
        glassView.updateLayout(size: bounds.size, transition: .immediate)
        contentView.frame = bounds
        contentView.layer?.cornerRadius = bounds.height / 2
        dragBlocker.cover(bounds, in: self)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area = trackingAreaRef {
            removeTrackingArea(area)
        }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    private func segment(at point: NSPoint) -> BackForwardSegmentContentView.Segment? {
        guard bounds.contains(point) else { return nil }
        return point.x < bounds.width / 2 ? .back : .forward
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        contentView.hovered = segment(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        contentView.hovered = segment(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        contentView.hovered = nil
    }

    override func mouseDown(with event: NSEvent) {
        let target = segment(at: convert(event.locationInWindow, from: nil))
        startedSegment = target
        if let target {
            if (target == .back && canGoBack) || (target == .forward && canGoForward) {
                contentView.pressed = target
            } else {
                contentView.pressed = nil
            }
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        guard let started = startedSegment else { return }
        let current = segment(at: convert(event.locationInWindow, from: nil))
        let insideStarted = current == started
        contentView.hovered = insideStarted ? started : nil
        if insideStarted, (started == .back && canGoBack) || (started == .forward && canGoForward) {
            contentView.pressed = started
        } else {
            contentView.pressed = nil
        }
    }

    override func mouseUp(with event: NSEvent) {
        let started = startedSegment
        startedSegment = nil
        contentView.pressed = nil
        let released = segment(at: convert(event.locationInWindow, from: nil))
        contentView.hovered = released
        super.mouseUp(with: event)
        guard let started, released == started else { return }
        switch started {
        case .back where canGoBack:
            onBack?()
        case .forward where canGoForward:
            onForward?()
        default:
            break
        }
    }
}

private final class PersistentTitleLabel: View {
    var title: String = "" {
        didSet {
            if title != oldValue {
                needsDisplay = true
            }
        }
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool {
        return true
    }

    override func isAccessibilityElement() -> Bool {
        return TGUIKitAccessibility.isEnabled && !title.isEmpty && !TGUIKitAccessibility.isVisuallyHidden(self)
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        return .staticText
    }

    override func accessibilityValue() -> Any? {
        return title
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        backgroundColor = .clear
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = frame.size != newSize
        super.setFrameSize(newSize)
        if changed {
            needsDisplay = true
        }
    }

    override func draw(_ layer: CALayer, in ctx: CGContext) {
        ctx.clear(bounds)
        guard !title.isEmpty, bounds.width > 1, bounds.height > 1 else { return }

        ctx.saveGState()
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(true)
        ctx.setShouldSmoothFonts(true)
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)

        let font = NSFont.bold(15.0)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: presentation.colors.text.withAlphaComponent(0.92),
        ]
        let fullLine = CTLineCreateWithAttributedString(NSAttributedString(string: title, attributes: attributes))
        let width = CGFloat(CTLineGetTypographicBounds(fullLine, nil, nil, nil))
        let line: CTLine
        if width > bounds.width {
            let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
            line = CTLineCreateTruncatedLine(fullLine, Double(bounds.width), .end, ellipsis) ?? fullLine
        } else {
            line = fullLine
        }
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let drawnWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let baselineY = floorToScreenPixels(backingScaleFactor, (bounds.height + ascent - descent) / 2)
        let x = floorToScreenPixels(backingScaleFactor, max(0, (bounds.width - drawnWidth) / 2))

        ctx.textMatrix = CGAffineTransform(scaleX: 1.0, y: -1.0)
        ctx.textPosition = CGPoint(x: x, y: baselineY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}

public final class PersistentNavigationToolbarView: View {
    private static let edgeInset: CGFloat = 12
    private static let titleLeadingGap: CGFloat = 14
    private static let titleTrailingGap: CGFloat = 12

    weak var navigation: NavigationViewController?

    private let backForwardPill = BackForwardSegmentPill(frame: NSRect(origin: .zero, size: BackForwardSegmentPill.size))
    private let titleContainer = View(frame: .zero)
    private var titleLabel = PersistentTitleLabel(frame: .zero)
    private weak var hostedRightView: BarView?
    private weak var hostedRightOwner: NavigationBarView?
    private weak var hostedCenterView: BarView?
    private weak var hostedCenterOwner: NavigationBarView?

    private var currentTitle: String = ""

    var showsOnlyHistoryControls: Bool = false {
        didSet {
            if showsOnlyHistoryControls != oldValue {
                updateTitleVisibility()
                if showsOnlyHistoryControls {
                    releaseCenterView()
                    releaseRightView()
                }
            }
        }
    }

    func setPillAppearance(tint: NSColor?, colored: Bool) {
        backForwardPill.setAppearance(tint: tint, colored: colored)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        if showsOnlyHistoryControls {
            let local = convert(point, from: superview)
            guard backForwardPill.frame.contains(local) else { return nil }
            return backForwardPill.hitTest(local)
        }
        return super.hitTest(point)
    }

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundColor = .clear
        layer?.masksToBounds = false
        titleContainer.backgroundColor = .clear
        titleContainer.layer?.masksToBounds = true
        titleContainer.addSubview(titleLabel)
        addSubview(backForwardPill)
        addSubview(titleContainer)

        backForwardPill.onBack = { [weak self] in
            self?.navigation?.performPersistentToolbarBack()
        }
        backForwardPill.onForward = { [weak self] in
            self?.navigation?.performPersistentToolbarForward()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var mouseDownCanMoveWindow: Bool {
        return true
    }

    var startPosition: CGFloat {
        return navigation?.navigationBarLeftPosition ?? 0
    }

    func updateHistoryState(canGoBack: Bool, canGoForward: Bool) {
        backForwardPill.canGoBack = canGoBack
        backForwardPill.canGoForward = canGoForward
    }

    func setTitle(_ title: String, style: ViewControllerStyle) {
        if title == currentTitle {
            return
        }
        currentTitle = title
        titleLabel.layer?.removeAllAnimations()
        titleLabel.title = title
        titleLabel.frame = titleContainer.bounds
        titleLabel.layer?.opacity = 1
    }

    func hostRightView(_ rightView: BarView?, ownerBar: NavigationBarView?) {
        if hostedRightView === rightView {
            relayoutRightView()
            return
        }
        releaseRightView()
        guard let rightView else {
            needsLayout = true
            return
        }
        hostedRightView = rightView
        hostedRightOwner = ownerBar
        rightView.removeFromSuperview()
        addSubview(rightView)
        relayoutRightView()
    }

    private func updateTitleVisibility() {
        titleContainer.isHidden = showsOnlyHistoryControls || hostedCenterView != nil
    }

    func hostCenterView(_ centerView: BarView?, ownerBar: NavigationBarView?) {
        guard hostedCenterView !== centerView || (centerView != nil && centerView?.superview !== self) else { return }
        releaseCenterView()
        guard let centerView else { return }
        hostedCenterView = centerView
        hostedCenterOwner = ownerBar
        addSubview(centerView, positioned: .below, relativeTo: backForwardPill)
        updateTitleVisibility()
        layoutToolbar(animated: false)
    }

    func releaseCenterView() {
        guard let centerView = hostedCenterView else { return }
        let owner = hostedCenterOwner
        hostedCenterView = nil
        hostedCenterOwner = nil
        if centerView.superview === self {
            centerView.removeFromSuperview()
            if let owner {
                owner.addSubview(centerView, positioned: .below, relativeTo: owner.subviews.first)
                owner.needsLayout = true
            }
        }
        updateTitleVisibility()
    }

    func releaseRightView() {
        guard let rightView = hostedRightView else { return }
        let owner = hostedRightOwner
        hostedRightView = nil
        hostedRightOwner = nil
        if rightView.superview === self {
            rightView.removeFromSuperview()
            if let owner {
                owner.addSubview(rightView)
                owner.needsLayout = true
            }
        }
    }

    public func relayoutRightView() {
        layoutToolbar(animated: false)
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        backgroundColor = .clear
        backForwardPill.updateLocalizationAndTheme(theme: theme)
        titleLabel.updateLocalizationAndTheme(theme: theme)
        hostedCenterView?.updateLocalizationAndTheme(theme: theme)
        hostedRightView?.updateLocalizationAndTheme(theme: theme)
    }

    public override func layout() {
        super.layout()
        layoutToolbar(animated: false)
    }

    private func layoutToolbar(animated: Bool) {
        guard bounds.height > 0, bounds.width > 0 else { return }
        let transition: ContainedViewLayoutTransition = animated && !inLiveResize ? .animated(duration: 0.2, curve: .easeOut) : .immediate
        let edge = PersistentNavigationToolbarView.edgeInset
        let pillSize = BackForwardSegmentPill.size
        let pillX = startPosition + edge
        let pillY = floorToScreenPixels(backingScaleFactor, (bounds.height - pillSize.height) / 2)
        let pillFrame = NSRect(x: pillX, y: pillY, width: pillSize.width, height: pillSize.height)
        transition.updateFrame(view: backForwardPill, frame: pillFrame)
        backForwardPill.layout()

        if let centerView = hostedCenterView, centerView.superview === self {
            transition.updateFrame(view: centerView, frame: bounds)
            centerView.updateLayout(size: bounds.size, transition: transition)
        }

        var rightWidth: CGFloat = 0
        if let rightView = hostedRightView, rightView.superview === self {
            let maxRight = max(0, (bounds.width - startPosition - edge * 2) / 2)
            rightWidth = rightView.fit(to: maxRight, transition: transition)
            let rightFrame = NSRect(x: bounds.width - rightWidth - edge, y: 0, width: rightWidth, height: bounds.height)
            transition.updateFrame(view: rightView, frame: rightFrame)
            rightView.updateLayout(size: rightFrame.size, transition: transition)
        }

        let leftOccupied = pillFrame.maxX + PersistentNavigationToolbarView.titleLeadingGap
        let rightOccupied = rightWidth > 0 ? (rightWidth + edge + PersistentNavigationToolbarView.titleTrailingGap) : edge
        let symmetricInset = max(leftOccupied, rightOccupied)
        let titleFrame: NSRect
        if bounds.width - symmetricInset * 2 >= 120 {
            titleFrame = NSRect(x: symmetricInset, y: pillFrame.minY, width: max(0, bounds.width - symmetricInset * 2), height: pillFrame.height)
        } else {
            let titleMaxX = bounds.width - rightOccupied
            titleFrame = NSRect(x: leftOccupied, y: pillFrame.minY, width: max(0, titleMaxX - leftOccupied), height: pillFrame.height)
        }
        transition.updateFrame(view: titleContainer, frame: titleFrame)
        titleLabel.frame = titleContainer.bounds
    }
}
