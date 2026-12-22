import AppKit
import PlatformServices

public extension NSAppearance {
    var glassAppearance: PlatformGlassAppearance {
        if #available(macOS 10.14, *) {
            if self.bestMatch(from: [.darkAqua, .vibrantDark]) != nil {
                return .forceDark
            }
        } else if self.name == .vibrantDark {
            return .forceDark
        }
        return .forceLight
    }
}

@available(macOS 26.0, *)
final class AdaptiveGlassEffectView: NSGlassEffectView {
    override func menu(for event: NSEvent) -> NSMenu? {
        return nil
    }

    private var hostsLayoutEngine = false

    override func viewWillMove(toSuperview newSuperview: NSView?) {
        if !hostsLayoutEngine, newSuperview != nil {
            hostsLayoutEngine = true
            GlassLayoutEngineHost.hostOwnEngine(self)
        }
        super.viewWillMove(toSuperview: newSuperview)
    }

    private var deferredLayout = false

    override func layout() {
        if isHiddenOrHasHiddenAncestor {
            deferredLayout = true
            return
        }
        deferredLayout = false
        updateConstraintsForSubtreeIfNeeded()
        super.layout()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        if deferredLayout {
            needsLayout = true
        }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if deferredLayout {
            needsLayout = true
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if deferredLayout {
            needsLayout = true
        }
    }

    private static let adaptiveSelector = Selector(("set_adaptiveAppearance:"))
    private static let adaptiveKey = "_adaptiveAppearance"

#if compiler(>=6.4)
    @available(macOS 27.0, *)
    override var cornerConfiguration: NSViewCornerConfiguration? {
        return .capsule(maximumRadius: cornerRadius)
    }
#endif

    func applyForcedAppearance(_ appearance: PlatformGlassAppearance) {
        guard self.responds(to: AdaptiveGlassEffectView.adaptiveSelector) else { return }
        let value: Int
        switch appearance {
        case .automatic:
            value = 0
        case .forceLight:
            value = 1
        case .forceDark:
            value = 2
        }
        self.setValue(value, forKey: AdaptiveGlassEffectView.adaptiveKey)
    }
}

public class MacGlassSurface: GlassContentView, PlatformGlassSurface {
    public var isEventLess = false
    public override func hitTest(_ point: NSPoint) -> NSView? { isEventLess ? nil : super.hitTest(point) }
    public override func menu(for event: NSEvent) -> NSMenu? { nil }
    public override func isAccessibilityElement() -> Bool { false }
    public override func accessibilityChildren() -> [Any]? { isEventLess ? nil : super.accessibilityChildren() }

    private weak var factory: PlatformGlassFactory?
    private var background: CGColor
    private var darkBorder: Bool

    public var cornerRadius: CGFloat {
        didSet {
            if oldValue != cornerRadius {
                applyCornerRadius(cornerRadius)
                applyBorder()
            }
        }
    }

    public var hasShadow: Bool {
        didSet {
            if oldValue != hasShadow {
                applyShadow()
            }
        }
    }

    public var hasBorder: Bool {
        didSet {
            if oldValue != hasBorder {
                applyBorder()
            }
        }
    }

    public var tintAlpha: CGFloat {
        didSet {
            if oldValue != tintAlpha {
                applyAppearance()
            }
        }
    }

    public var customTint: NSColor? {
        didSet {
            let changed: Bool
            switch (oldValue, customTint) {
            case (nil, nil): changed = false
            case let (l?, r?): changed = !l.isEqual(r)
            default: changed = true
            }
            if !changed { return }
            if usesGlass, oldValue != nil {
                rebuildEffectView()
            } else if rebuildState != nil {
                rebuildState = currentRebuildState()
            }
            applyAppearance()
        }
    }

    public private(set) var forceBlur: Bool

    private var usesGlass: Bool {
        return factory?.enabled == true && !forceBlur
    }

    public var forceAppearance: PlatformGlassAppearance {
        didSet {
            if oldValue != forceAppearance {
                rebuildEffectView()
            }
            applyForceAppearance()
        }
    }

    public internal(set) var effectView: NSView!

    private var tintOverlay: CALayer?

    func place(_ frame: NSRect, transition: MacGlassTransition) {
        guard self.frame != frame else { return }
        transition.apply { animated in
            if animated { setAnimatorFrame(frame) } else { self.frame = frame }
        }
    }

    public func setAnimatorFrame(_ frame: NSRect) {
        updateCornerRadius(size: frame.size)
        let sizeChanged = validLayout != frame.size

        self.animator().frame = frame

        if sizeChanged, effectView.superview === self {
            let inner = NSRect(origin: .zero, size: frame.size)
            effectView.animator().frame = inner
        }
        validLayout = frame.size
    }
    private var validLayout: NSSize?
    public internal(set) var validGhostFrame: NSRect?

    public init(style: PlatformGlassStyle, factory: PlatformGlassFactory) {
        self.factory = factory
        cornerRadius = style.cornerRadius
        hasShadow = style.hasShadow
        hasBorder = style.hasBorder
        tintAlpha = style.tintAlpha
        customTint = style.customTint.flatMap { NSColor(cgColor: $0.cgColor) }
        forceBlur = style.forceBlur
        forceAppearance = style.forceAppearance ?? (style.dark ? .forceDark : .forceLight)
        background = style.background.cgColor
        darkBorder = style.darkBorder
        super.init(frame: .zero)
        rebuildEffectView()
    }

    public func update(_ style: PlatformGlassStyle) {
        forceBlur = style.forceBlur
        background = style.background.cgColor
        darkBorder = style.darkBorder
        cornerRadius = style.cornerRadius
        hasShadow = style.hasShadow
        hasBorder = style.hasBorder
        tintAlpha = style.tintAlpha
        let tint = style.customTint.flatMap { NSColor(cgColor: $0.cgColor) }
        if customTint != tint { customTint = tint }
        let appearance = style.forceAppearance ?? (style.dark ? PlatformGlassAppearance.forceDark : .forceLight)
        if forceAppearance != appearance { forceAppearance = appearance }
        refresh()
    }

    public func stopAnimations() {
        layer?.removeAllAnimations()
        effectView.layer?.removeAllAnimations()
    }

    public var needsEffectRebuild: Bool { rebuildState != currentRebuildState() }

    public func refresh() {
        rebuildEffectView()
        applyAppearance()
        applyBorder()
    }

    private struct RebuildState: Equatable {
        let usesGlass: Bool
        let blurEnabled: Bool
        let forceAppearance: PlatformGlassAppearance
        let customTint: NSColor?
    }

    private var rebuildState: RebuildState?

    private func currentRebuildState() -> RebuildState {
        return RebuildState(
            usesGlass: usesGlass,
            blurEnabled: factory?.blurEnabled == true,
            forceAppearance: forceAppearance,
            customTint: customTint
        )
    }

    private func rebuildEffectView() {
        let newState = currentRebuildState()
        if let cached = rebuildState, cached == newState, effectView != nil {
            return
        }
        rebuildState = newState

        let previousSuperview = effectView?.superview
        let groupedFrame = previousSuperview === superview ? validGhostFrame : nil
        let previousFrame = groupedFrame ?? effectView?.frame
        let previousAlpha = effectView?.alphaValue
        let previousAboveSibling = previousSuperview?.subviews.prefix { $0 !== effectView }.last

        tintOverlay?.removeFromSuperlayer()
        tintOverlay = nil
        effectView?.removeFromSuperview()
        effectView = nil

        if #available(macOS 26.0, *), newState.usesGlass {
            let glass = AdaptiveGlassEffectView()
            glass.wantsLayer = true
            glass.cornerRadius = cornerRadius
            self.effectView = glass
            applyForceAppearance()
        }
        if effectView == nil {
            if newState.blurEnabled {
                let visual = NSVisualEffectView()
                visual.wantsLayer = true
                visual.layerContentsRedrawPolicy = .onSetNeedsDisplay
                visual.layer?.masksToBounds = true
                visual.blendingMode = .withinWindow
                visual.state = .active
                self.effectView = visual
            } else {
                let solid = GlassContentView()
                solid.wantsLayer = true
                solid.layer?.backgroundColor = background
                self.effectView = solid
            }
        }

        applyAppearance()
        effectView.isHidden = isHidden
        let target = previousSuperview ?? self
        if let above = previousAboveSibling {
            target.addSubview(effectView, positioned: .above, relativeTo: above)
        } else {
            target.addSubview(effectView, positioned: .below, relativeTo: nil)
        }
        if let previousFrame {
            effectView.frame = previousFrame
        }
        if let previousAlpha {
            effectView.alphaValue = previousAlpha
        }

        validLayout = nil
        applyBorder()
        applyShadow()
        if bounds.size != .zero {
            updateLayout(size: bounds.size, transition: .immediate)
        }
    }

    private func applyForceAppearance() {
        if #available(macOS 26.0, *), let glass = effectView as? AdaptiveGlassEffectView {
            glass.applyForcedAppearance(forceAppearance)
        }
        effectView.needsDisplay = true
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func applyAppearance() {
        if forceAppearance == .forceDark {
            if #available(macOS 10.14, *) {
                effectView.appearance = NSAppearance(named: .darkAqua)
            } else {
                effectView.appearance = NSAppearance(named: .vibrantDark)
            }
        } else {
            effectView.appearance = NSAppearance(named: .aqua)
        }
        if #available(macOS 26.0, *), let glass = effectView as? NSGlassEffectView {
            glass.tintColor = customTint ?? NSColor(cgColor: background)?.withAlphaComponent(tintAlpha)
        } else if let visual = effectView as? NSVisualEffectView {
            if #available(macOS 10.14, *) {
                let isDark = (visual.appearance ?? visual.effectiveAppearance).glassAppearance == .forceDark
                visual.material = isDark ? .hudWindow : .titlebar
            } else {
                visual.material = .appearanceBased
            }
            applyTintOverlay(host: visual)
        } else if let solid = effectView {
            solid.layer?.backgroundColor = background
            applyTintOverlay(host: solid)
        }
    }

    private func applyTintOverlay(host: NSView) {
        guard let tint = customTint, let layer = host.layer else {
            tintOverlay?.removeFromSuperlayer()
            tintOverlay = nil
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let overlay = tintOverlay ?? CALayer()
        if overlay.superlayer !== layer {
            overlay.removeFromSuperlayer()
            overlay.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            overlay.frame = layer.bounds
            overlay.cornerRadius = layer.cornerRadius
            overlay.masksToBounds = true
            layer.addSublayer(overlay)
            tintOverlay = overlay
        }
        overlay.backgroundColor = tint.cgColor
    }

    private func applyCornerRadius(_ cornerRadius: CGFloat) {
        if #available(macOS 26.0, *), let glass = effectView as? NSGlassEffectView {
            glass.cornerRadius = cornerRadius
        } else {
            effectView.layer?.cornerRadius = cornerRadius
        }
        tintOverlay?.cornerRadius = cornerRadius
    }

    func applyShadow() {
        if hasShadow, !usesGlass {
            let s = NSShadow()
            s.shadowColor = NSColor.black.withAlphaComponent(0.12)
            s.shadowOffset = NSMakeSize(0, 0)
            s.shadowBlurRadius = 15
            self.shadow = s
        } else {
            self.shadow = nil
        }
    }

    private func applyBorder() {
        guard !usesGlass else {
            effectView.layer?.borderWidth = 0
            return
        }
        if hasBorder {
            let borderColor = darkBorder
                ? NSColor.white.withAlphaComponent(0.10)
                : NSColor.black.withAlphaComponent(0.04)
            effectView.layer?.borderColor = borderColor.cgColor
            effectView.layer?.borderWidth = 0.5
        } else {
            effectView.layer?.borderWidth = 0
        }
    }

    public override func layout() {
        super.layout()
        if bounds.size == validLayout { return }
        updateLayout(size: bounds.size, transition: .immediate)
    }

    public override var alphaValue: CGFloat {
        didSet {
            if let effectView, effectView.superview !== self { effectView.alphaValue = alphaValue }
        }
    }

    public override var isHidden: Bool {
        didSet { effectView?.isHidden = isHidden }
    }

    func updateCornerRadius(size: NSSize) {
        applyCornerRadius(min(cornerRadius, min(size.width, size.height) / 2))
    }

    public func updateLayout(size: NSSize, transition: MacGlassTransition) {
        let containerFrame = NSRect(origin: .zero, size: size)
        updateCornerRadius(size: size)

        if size == validLayout { return }
        validLayout = size
        if effectView.superview === self {
            transition.apply { animated in
                if animated { effectView.animator().frame = containerFrame } else { effectView.frame = containerFrame }
            }
        }
    }
}

enum GlassLayoutEngineHost {
    static func hostOwnEngine(_ view: NSView) {
        #if !APP_STORE
        let selector = NSSelectorFromString("_setWantsToHostAutolayoutEngine:")
        guard view.responds(to: selector), !view.responds(to: NSSelectorFromString("setWantsToHostAutolayoutEngine:")) else {
            return
        }
        view.setValue(true, forKey: "wantsToHostAutolayoutEngine")
        #endif
    }
}

public extension PlatformGlassColor {
    init?(_ color: CGColor) {
        guard let rgba = NSColor(cgColor: color)?.usingColorSpace(.extendedSRGB) else { return nil }
        self.init(red: rgba.redComponent, green: rgba.greenComponent, blue: rgba.blueComponent, alpha: rgba.alphaComponent)
    }

    var cgColor: CGColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha).cgColor
    }
}
