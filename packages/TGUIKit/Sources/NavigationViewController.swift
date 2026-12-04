import Cocoa
import SwiftSignalKit
import AppKit
import LoomNavigation

public enum ViewControllerStyle {
    case push
    case pop
    case none
}



open class NavigationHeaderView : View {
    public private(set) weak var header:NavigationHeader?
    public let ready:Promise<Bool> = Promise()

    public private(set) var height: CGFloat
    public init(_ header:NavigationHeader) {
        self.header = header
        self.height = header.height
        super.init(frame: NSMakeRect(0, 0, 0, header.height))
        self.autoresizingMask = [.width]
        self.layer?.masksToBounds = false
    }

    open func update(with contextObject: Any) {
        self.header?.contextObject = contextObject
    }

    open func destroy() {
        self.header?.contextObject = nil
    }

    open func hide(_ animated: Bool) {
        destroy()
        self.header?.hide(animated)
    }
    
    required public init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }
    
    required public convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
}

open class NavigationHeader {

    public var contextObject: Any? = nil

    fileprivate weak var supplyHeader:NavigationHeader?
    fileprivate weak var simpleHeader:NavigationHeader?


    public let height:CGFloat
    fileprivate var realHeight: CGFloat = 0
    let initializer:(NavigationHeader, Any, NavigationHeaderView?)->(NavigationHeaderView, CGFloat)
    weak var navigation:NavigationViewController?
    fileprivate let disposable:MetaDisposable = MetaDisposable()
    fileprivate(set) var isShown:Bool = false
    public var needShown:Bool = false
    public init(_ height:CGFloat, initializer:@escaping(NavigationHeader, Any, NavigationHeaderView?)->(NavigationHeaderView, CGFloat)) {
        self.height = height
        self.initializer = initializer
    }
    fileprivate var _view:NavigationHeaderView? 
    public var view:NavigationHeaderView {
        return _view!
    }
    
    deinit {
        disposable.dispose()
    }

    public func updateRealHeight(_ realHeight: CGFloat, animated: Bool) {
        let realHeight = max(0, realHeight)
        guard self.realHeight != realHeight else {
            return
        }
        self.realHeight = realHeight
        navigation?.updateHeaderOverflow(animated: animated)
    }
    
    open func show(_ animated:Bool, contextObject: Any) {
        assert(navigation != nil)
        self.contextObject = contextObject
        let initialized = initializer(self, contextObject, self._view)
        if isShown {
            if initialized.0 === _view {
                return
            } else if _view != nil {
                hide(animated)
            }
        }
        
        isShown = true
        if let navigation = navigation {
            readyShow(navigation, animated: animated, initialized: initialized)
        }
    }
    
    func readyShow(_ navigation: NavigationViewController, animated: Bool, initialized: (NavigationHeaderView, CGFloat)) {
        self._view = initialized.0
        self.realHeight = initialized.1
        let view = self.view
        let realHeight = self.realHeight
        let slotInset = navigation.slotLeadingInset
        let hWidth = max(0, navigation.containerView.frame.width - slotInset - navigation.slotTrailingInset)
        view.frame = NSMakeRect(slotInset, -realHeight, hWidth, realHeight)
        disposable.set((view.ready.get() |> filter {$0} |> take(1)).start(next: { [weak navigation, weak self, weak view] (ready) in
            if let navigation = navigation, let view = view {
                if let self, navigation.showLoomHeader(self, view: view, animated: animated) { return }
                self?.needShown = true

                let activeContainer = navigation.containerOf(navigation.controller)

                if let header = self?.supplyHeader, header.needShown {
                    navigation.containerView.addSubview(view, positioned: .below, relativeTo: header.view)
                } else {
                    navigation.containerView.addSubview(view, positioned: .above, relativeTo: activeContainer)
                }

                var inset: CGFloat = 0
                if let supplyHeader = self?.supplyHeader, supplyHeader.needShown {
                    inset += supplyHeader.height
                }
                let transition: ContainedViewLayoutTransition
                if animated {
                    transition = .animated(duration: 0.2, curve: .easeOut)
                } else {
                    transition = .immediate
                }

                let slot = navigation.slotLeadingInset
                transition.updateFrame(view: view, frame: NSMakeRect(slot, inset, max(0, view.frame.width), view.frame.height))

                // Move the active container down to make room for the header.
                navigation.updateActiveControllerLayout(barHeight: navigation.controller.barHeight, transition: transition)

                _ = activeContainer
            }
        }))
    }

    open func hide(_ animated:Bool) {
        assert(navigation != nil)
        self.contextObject = nil
        if !isShown {
            return
        }
        needShown = false
        isShown = false

        if let navigation = navigation, let view = _view {
            _view = nil
            if navigation.hideLoomHeader(view, height: realHeight, animated: animated) { return }
            let slot = navigation.slotLeadingInset
            performSubviewPosRemoval(view, pos: NSMakePoint(slot, -realHeight), animated: animated, duration: 0.2, timingFunction: .easeOut)

            let transition: ContainedViewLayoutTransition
            if animated {
                transition = .animated(duration: 0.2, curve: .easeOut)
            } else {
                transition = .immediate
            }
            // Recompute the active container's frame (which now reflects the
            // updated `barInset`) and animate to it.
            navigation.updateActiveControllerLayout(barHeight: navigation.controller.barHeight, transition: transition)
        }

    }
}

public class CallNavigationHeader : NavigationHeader {

    override func readyShow(_ navigation: NavigationViewController, animated: Bool, initialized: (NavigationHeaderView, CGFloat)) {
        self._view = initialized.0
        self.realHeight = initialized.1
        let view = self.view
        let realHeight = self.realHeight
        let height = self.height
        let slotInset = navigation.slotLeadingInset
        let hWidth = max(0, navigation.containerView.frame.width - slotInset - navigation.slotTrailingInset)
        view.frame = NSMakeRect(slotInset, -realHeight, hWidth, realHeight)


        disposable.set((view.ready.get() |> take(1)).start(next: { [weak navigation, weak view, weak self] (ready) in
            if let navigation = navigation, let view = view {
                if let self, navigation.showLoomHeader(self, view: view, animated: animated) { return }
                self?.needShown = true

                let activeContainer = navigation.containerOf(navigation.controller)

                if let simpleHeader = self?.simpleHeader, simpleHeader.needShown {
                    navigation.containerView.addSubview(view, positioned: .above, relativeTo: simpleHeader.view)
                } else {
                    navigation.containerView.addSubview(view, positioned: .above, relativeTo: activeContainer)
                }

                let transition: ContainedViewLayoutTransition
                if animated {
                    transition = .animated(duration: 0.2, curve: .easeOut)
                } else {
                    transition = .immediate
                }

                let slot = navigation.slotLeadingInset
                if let simpleHeader = self?.simpleHeader, simpleHeader.needShown {
                    let simpleView = simpleHeader.view
                    let size = simpleView.frame.size
                    transition.updateFrame(view: simpleView, frame: CGRect(origin: NSMakePoint(slot, height), size: size))
                }

                transition.updateFrame(view: view, frame: CGRect(origin: NSMakePoint(slot, 0), size: view.frame.size))

                navigation.updateActiveControllerLayout(barHeight: navigation.controller.barHeight, transition: transition)
                _ = activeContainer
            }
        }))
    }

    public override func hide(_ animated:Bool) {
        assert(navigation != nil)
        if !isShown {
            return
        }
        needShown = false
        isShown = false


        if let navigation = navigation, let view = _view {
            
            let slot = navigation.slotLeadingInset
            
            _view = nil
            if navigation.hideLoomHeader(view, height: realHeight, animated: animated) { return }
            performSubviewPosRemoval(view, pos: NSMakePoint(slot, -realHeight), animated: animated, duration: 0.2, timingFunction: .easeOut)

            let transition: ContainedViewLayoutTransition
            if animated {
                transition = .animated(duration: 0.2, curve: .easeOut)
            } else {
                transition = .immediate
            }
            if let header = simpleHeader, header.needShown {
                transition.updateFrame(view: header.view, frame: CGRect(origin: NSMakePoint(slot, 0), size: header.view.frame.size))
            }

            navigation.updateActiveControllerLayout(barHeight: navigation.controller.barHeight, transition: transition)
        }

    }
}

public class AdditionalNavigationHeader : NavigationHeader {

    override func readyShow(_ navigation: NavigationViewController, animated: Bool, initialized: (NavigationHeaderView, CGFloat)) {
        self._view = initialized.0
        self.realHeight = initialized.1
        let view = self.view
        let realHeight = self.realHeight
        let slotInset = navigation.slotLeadingInset
        let hWidth = max(0, navigation.containerView.frame.width - slotInset - navigation.slotTrailingInset)
        view.frame = NSMakeRect(slotInset, -realHeight, hWidth, realHeight)

        disposable.set((view.ready.get() |> filter { $0 } |> take(1)).start(next: { [weak navigation, weak view, weak self] (ready) in
            if let navigation = navigation, let view = view {
                if let self, navigation.showLoomHeader(self, view: view, animated: animated) { return }
                self?.needShown = true

                let activeContainer = navigation.containerOf(navigation.controller)
                navigation.containerView.addSubview(view, positioned: .above, relativeTo: activeContainer)

                let transition: ContainedViewLayoutTransition
                if animated {
                    transition = .animated(duration: 0.2, curve: .easeOut)
                } else {
                    transition = .immediate
                }

                let slot = navigation.slotLeadingInset
                transition.updateFrame(view: view, frame: CGRect(origin: NSMakePoint(slot, navigation.additionalHeaderInset), size: view.frame.size))

                navigation.updateActiveControllerLayout(barHeight: navigation.controller.barHeight, transition: transition)
                _ = activeContainer
            }
        }))
    }
}

public protocol NavigationBackBehavior: AnyObject {
    var commandBackKeyPassThrough: Bool { get }
    var swipeBackUsesDistanceThreshold: Bool { get }
    var committedSwipeBackBypassesBackHandler: Bool { get }
}

public extension NavigationBackBehavior {
    var committedSwipeBackBypassesBackHandler: Bool { false }
}

open class NavigationViewController: ViewController, CALayerDelegate,CAAnimationDelegate {

    public var applyAppearOnLoad: Bool = true
    public private(set) var modalAction:NavigationModalAction?
    let loomNavigation: LoomNavigationController<ViewController>

    var stack: [ViewController] {
        get { loomNavigation.screens }
        set { loomNavigation.screens = newValue }
        _modify { yield &loomNavigation.screens }
    }

    public var controllerDidChange:(()->Void)? = nil

    public weak var toolbarHistoryProvider: NavigationToolbarHistoryProvider? {
        didSet {
            refreshPersistentToolbarHistory()
        }
    }

    private lazy var persistentToolbar = PersistentNavigationToolbarView(frame: .zero)
    private lazy var persistentEdgeBlur = EdgeEffectView(frame: .zero)
    private lazy var persistentTransitionBackdrop = View(frame: .zero)
    private lazy var persistentTransitionMaskLayer = CALayer()
    private var persistentChromeInstalled = false
    private var persistentGlassObserver: NSObjectProtocol?
    private var forwardStack: [ViewController] = []
    private var persistentToolbarActive = false

    public var hasForwardStack: Bool {
        return !forwardStack.isEmpty
    }

    public var cleanupAfterDeinit: Bool = true

    var lock:Bool = false {
        didSet {
            var bp:Int = 0
            bp += 1
        }
    }
        
    open override var window: Window? {
        return _window ?? view.window as? Window
    }
    
    public var empty:ViewController {
        didSet {
            empty.navigationController = self

            let prev = self.stack.last
            self.stack.remove(at: 0)
            self.stack.insert(empty, at: 0)

            empty.loadViewIfNeeded(self.bounds)

            if prev == oldValue {
                show(empty, .none)
            } else if !self.stack.contains(where: { $0 === oldValue }) {
                loomNavigation.forgetFocus(for: oldValue)
                discardContainer(for: oldValue)
            }
        }
    }
    
    open var isLocked:Bool {
        return lock
    }
    
    open override var agentScreen: AgentScreen {
        return controller === self ? super.agentScreen : controller.agentScreen
    }

    public private(set) var controller:ViewController {
        didSet {
            currentControllerDidChange()
        }
    }
    
    open override var backdorColor: NSColor {
        return .clear
    }
    
    /// The navigation bar of the **currently active** controller. Each controller
    /// owns its own `NavigationBarView` inside its `ControllerContainer`, so this
    /// computed accessor just returns the active container's bar.
    public var navigationBar: NavigationBarView {
        return containerOf(controller).navigationBar
    }

    let pushDisposable:MetaDisposable = MetaDisposable()
    
    private(set) public var header:NavigationHeader?
    private(set) public var callHeader:CallNavigationHeader?
    private(set) public var additionalHeader:NavigationHeader?

    let containerView: NSView

    final class NavigationClippingView: View {
        override func accessibilityChildren() -> [Any]? {
            guard TGUIKitAccessibility.isEnabled else {
                return super.accessibilityChildren()
            }
            let bars = subviews.filter { $0 is NavigationBarView }
            let barElements = NSAccessibility.unignoredChildren(from: bars)
            var content = NSAccessibility.unignoredChildren(from: subviews.filter { !($0 is NavigationBarView) })
            guard let bar = bars.first(where: { !$0.isHidden }), let window = bar.window, !barElements.isEmpty else {
                return barElements + content
            }
            let row = window.convertToScreen(bar.convert(bar.bounds, to: nil))
            let inRow = content.filter { child in
                guard let element = child as? NSAccessibilityProtocol else {
                    return false
                }
                let frame = element.accessibilityFrame()
                return frame.height > 0 && frame.height <= row.height + 4 && frame.midY >= row.minY && frame.midY <= row.maxY
            }
            guard !inRow.isEmpty else {
                return barElements + content
            }
            content.removeAll { child in inRow.contains { $0 as AnyObject === child as AnyObject } }
            let merged = (barElements + inRow).enumerated().sorted { lhs, rhs in
                let left = (lhs.element as? NSAccessibilityProtocol)?.accessibilityFrame().minX ?? 0
                let right = (rhs.element as? NSAccessibilityProtocol)?.accessibilityFrame().minX ?? 0
                return left == right ? lhs.offset < rhs.offset : left < right
            }.map(\.element)
            return merged + content
        }
    }

    /// Per-controller wrapper view added inside `containerView`. Each pushed
    /// controller owns its own `ControllerContainer`, with its own
    /// `NavigationBarView` at the top and `contentView` below — so the bar is
    /// clipped by the container's rounded corners and layout/transitions/clipping
    /// (`masksToBounds = true`) are all scoped to a single controller.
    final class ControllerContainer: View {
        weak var controller: ViewController? {
            didSet {
                if oldValue != nil, controller == nil {
                    var bp = 0
                    bp += 1
                }
            }
        }
        public let navigationBar: NavigationBarView
        public let contentView: View
        let trailingContentView: View
        var trailingContentInset: CGFloat?
        public let backdropView: BackgroundView
        public let navigationEdgeBlur: EdgeEffectView
        private let clippingView: NavigationClippingView
        private weak var customBackdrop: NSView?

        func installBackdrop(_ view: NSView) {
            customBackdrop = view
            view.frame = backdropView.bounds
            backdropView.addSubview(view, positioned: .above, relativeTo: nil)
        }
        private var glassView: LiquidGlassView?
        private var edgeBlurLayout: (rect: NSRect, hasBar: Bool, barIsReal: Bool) = (rect: .zero, hasBar: false, barIsReal: false)

        public required init(frame frameRect: NSRect) {
            self.navigationBar = NavigationBarView(frame: .zero)
            self.contentView = View(frame: .zero)
            self.trailingContentView = View(frame: .zero)
            self.clippingView = NavigationClippingView(frame: .zero)
            self.backdropView = BackgroundView(frame: .zero)
            self.navigationEdgeBlur = EdgeEffectView(frame: .zero)
            super.init(frame: frameRect)

            self.layer?.masksToBounds = false
            self.backgroundColor = .clear

            clippingView.layer?.masksToBounds = false
            clippingView.layer?.cornerRadius = 20
            if #available(macOS 10.15, *) {
                clippingView.layer?.cornerCurve = .continuous
            }
            clippingView.backgroundColor = .clear

            backdropView.useSharedAnimationPhase = false

            self.addSubview(backdropView)
            addSubview(clippingView)
            clippingView.addSubview(contentView)
            navigationEdgeBlur.isEventLess = true
            clippingView.addSubview(navigationEdgeBlur)
            clippingView.addSubview(navigationBar)
            trailingContentView.isEventLess = true
            addSubview(trailingContentView)

            self.navigationBar.navigationEdgeBlur = navigationEdgeBlur

            //better make true if possible.
            contentView.layer?.masksToBounds = false
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            if !isHidden, alphaValue > 0, let hit = trailingContentView.hitTest(convert(point, from: superview)) {
                return hit
            }
            return super.hitTest(point)
        }

        func updateBackgroundMode(_ mode: TableBackgroundMode) {
            backdropView.backgroundMode = mode
        }

        func applyContainerCornerRadius(_ radius: CGFloat) {
            clippingView.layer?.cornerRadius = radius
            clippingView.layer?.masksToBounds = radius > 0
        }

        func applyBackdrop(_ color: NSColor) {
            backdropView.backgroundColor = color
        }

        func installGlass(cornerRadius: CGFloat) {
            guard glassView == nil else { return }
            let glass = LiquidGlassView(frame: bounds, cornerRadius: cornerRadius, hasShadow: true, hasBorder: true, tintAlpha: 0)
            addSubview(glass, positioned: .below, relativeTo: clippingView)
            self.glassView = glass
        }

        required convenience init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func updateLocalizationAndTheme(theme: PresentationTheme) {
            super.updateLocalizationAndTheme(theme: theme)
            backdropView.updateLocalizationAndTheme(theme: theme)
            glassView?.updateLocalizationAndTheme(theme: theme)
            navigationBar.updateLocalizationAndTheme(theme: theme)
            updateEdgeBlur(transition: .immediate)
            if let controller {
                applyBackdrop(controller.backdorColor)
            }
        }

        func updateInternalLayout(barHeight: CGFloat, slotLeadingInset: CGFloat = 0, slotTrailingInset: CGFloat = 0, inset: CGFloat = 0, barOffset: CGFloat = 0, transition: ContainedViewLayoutTransition = .immediate) {

            let barIsReal = controller?.barIsReal ?? false

            let contentTop = barIsReal ? barHeight + barOffset : 0

            let rect = bounds
            transition.updateFrame(view: clippingView, frame: rect)
            let backdropFrame = CGRect(origin: .zero, size: rect.size).insetBy(dx: 0, dy: -inset/2).offsetBy(dx: 0, dy: -inset/2)
            transition.updateFrame(view: backdropView, frame: backdropFrame)
            if let customBackdrop {
                transition.updateFrame(view: customBackdrop, frame: CGRect(origin: .zero, size: backdropFrame.size))
            }
            let hidesOwnBar = controller?.usesPersistentToolbar == true && barHeight > 0
            transition.updateFrame(view: navigationBar, frame: NSMakeRect(slotLeadingInset, barOffset, max(0, rect.width - slotLeadingInset - slotTrailingInset), barHeight))
            navigationBar.isHidden = barHeight == 0 || hidesOwnBar
            transition.updateFrame(view: contentView, frame: NSMakeRect(0, contentTop, rect.width, max(0, rect.height - contentTop)))
            transition.updateFrame(view: trailingContentView, frame: NSMakeRect(0, -inset, rect.width, max(0, rect.height + inset)))

            edgeBlurLayout = (rect: NSMakeRect(0, 0, rect.width, max(0, barHeight + barOffset)), hasBar: barHeight > 0, barIsReal: barIsReal)
            transition.updateFrame(view: navigationEdgeBlur, frame: edgeBlurLayout.rect)
            navigationEdgeBlur.isHidden = !edgeBlurLayout.hasBar || hidesOwnBar
            updateEdgeBlur(transition: transition)

            if let glassView {
                transition.updateFrame(view: glassView, frame: rect)
                glassView.updateLayout(size: rect.size, transition: transition)
            }
        }

        private func updateEdgeBlur(transition: ContainedViewLayoutTransition) {
            let blurRect = edgeBlurLayout.rect
            let blursContentUnderBar = edgeBlurLayout.hasBar && !edgeBlurLayout.barIsReal && System.blurEnabled
            let fadeSize = max(1, blurRect.height * 0.6)
            let blur = blursContentUnderBar ? EdgeEffectView.Blur(rect: blurRect, edgeSize: fadeSize) : nil
            navigationEdgeBlur.update(color: presentation.colors.listBackground, blur: blur, alpha: 0.6, edge: .bottom, edgeSize: fadeSize, rect: blurRect, transition: transition)
        }
    }

    // Keyed by `controller.internalId` (random Int per instance) rather than
    // `ObjectIdentifier`: ObjectIdentifier is just the heap address, so a
    // freshly-allocated controller can collide with a recently-deallocated one
    // whose address got reused. That collision was producing two
    // ChatControllerView siblings inside one ControllerContainer.contentView
    // when chats were closed/opened rapidly.
    private var controllerContainers: [Int: ControllerContainer] = [:]

    internal func existingContainerOf(_ controller: ViewController) -> ControllerContainer? {
        return controllerContainers[controller.internalId]
    }

    private var swipeBackgroundViews: [WeakReference<NSView>] = []

    private func removeSwipeBackgroundViews() {
        let views = swipeBackgroundViews
        swipeBackgroundViews.removeAll()
        for view in views {
            view.value?.removeFromSuperview()
        }
    }

    /// Lazy accessor for a controller's container. Creates the container, adds
    /// `controller.view` to the container's `contentView`, installs the
    /// controller's bar items into the container's `navigationBar`, and
    /// remembers the mapping. Subsequent calls return the same container.
    internal func containerOf(_ controller: ViewController) -> ControllerContainer {
        let key = controller.internalId
        if let existing = controllerContainers[key] {
            if controller.view.superview !== existing.contentView {
                controller.view.removeFromSuperview()
                existing.contentView.addSubview(controller.view)
                controller.view.frame = existing.contentView.bounds
            }
            return existing
        }
        let inset = bounds.insetBy(dx: controller.insets.left, dy: controller.insets.top)
        let containerFrame = NSMakeRect(inset.minX, inset.minY, max(0, inset.width), max(0, inset.height))
        let container = ControllerContainer(frame: containerFrame)
        container.controller = controller
        let radius = controller.containerCornerRadius
        container.applyContainerCornerRadius(radius)
        container.applyBackdrop(controller.backdorColor)
        if let bgMode = controller.bgMode {
            container.updateBackgroundMode(bgMode)
        }

        if controller.wantsContainerGlass && radius > 0 {
            container.installGlass(cornerRadius: radius)
        }
        if let backdrop = controller.navigationBackdrop {
            container.installBackdrop(backdrop)
        }

        container.navigationBar.navigation = self
        controller.navigationController = self
        container.contentView.addSubview(controller.view)
        container.navigationBar.switchViews(left: controller.leftBarView, center: controller.centerBarView, right: controller.rightBarView, controller: controller, style: .none, animationStyle: controller.animationStyle, liveSwiping: false)
        controllerContainers[key] = container
        return container
    }

    /// Sets the controller's container frame and lays out the bar + content
    /// view inside it. The container's frame is the full area the controller
    /// owns (bar + body); inside, the bar sits at `(0, 0, w, barHeight)` and
    /// `contentView` (which holds `controller.view`) sits below at
    /// `(0, barHeight, w, h - barHeight)`.
    internal func setControllerFrame(_ controller: ViewController, frame: NSRect) {
        let container = containerOf(controller)
        let trailingInset = self.trailingInset(for: container)
        container.frame = frame
        let chromeOffset = barOffset(for: controller)
        container.updateInternalLayout(barHeight: controller.barHeight, slotLeadingInset: self.slotLeadingInset, slotTrailingInset: trailingInset, inset: frame.minY, barOffset: chromeOffset)
        let contentBounds = container.contentView.bounds
        let inset = self.slotLeadingInset
        controller.view.frame = NSMakeRect(inset, 0, max(0, contentBounds.width - inset - trailingInset), contentBounds.height)
        controller.updateNavigationHeaderOverflow(chromeOffset, transition: .immediate)
    }

    public func trailingContentHost(for owner: ViewController, reservedWidth: CGFloat?) -> NSView {
        let container = containerOf(owner)
        if container.trailingContentInset != reservedWidth {
            container.trailingContentInset = reservedWidth
            if owner === controller {
                updateActiveControllerLayout(barHeight: owner.barHeight, transition: .immediate)
            }
        }
        return container.trailingContentView
    }

    private func trailingInset(for container: ControllerContainer) -> CGFloat {
        if let inset = container.trailingContentInset {
            return inset
        }
        return controllerContainers.values.contains(where: { $0.trailingContentInset != nil }) ? 0 : slotTrailingInset
    }

    /// Scales an `animationStyle.duration` up by the share of total width that
    /// `slotLeadingInset` occupies. With a 240px-wide slot inside an 800px
    /// container, a 0.4s base duration becomes `0.4 * (1 + 240/800) = 0.52s` —
    /// keeping the perceived velocity consistent for the wider on-screen sweep.
    internal func scaledAnimationDuration(_ base: TimeInterval) -> TimeInterval {
        let width = max(1, self.containerView.frame.width)
        let factor = 1 + max(0, self.slotLeadingInset) / width
        return base * factor
    }

    internal func updateActiveControllerLayout(barHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        updateHeaderFrames(transition: transition)

        let activeContainer = containerOf(controller)
        updateControllerLayout(controller, in: activeContainer, barHeight: barHeight, transition: transition)
        for case let page as ControllerContainer in loomNavigation.stage.subviews where page !== activeContainer {
            if let owner = page.controller {
                updateControllerLayout(owner, in: page, barHeight: owner.barHeight, transition: transition)
            }
        }
        layoutPersistentToolbar(for: controller, transition: transition)
    }

    private func updateControllerLayout(_ owner: ViewController, in page: ControllerContainer, barHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        let trailingInset = trailingInset(for: page)
        var newFrame = controllerFrame(for: owner)
        newFrame.origin.x = page.frame.minX
        newFrame.size.width = page.frame.width
        let stake = owner.stake
        let keepTop = frame.width == stake.keepLeft ? 0 : stake.keepTop()
        newFrame.origin.y += keepTop
        newFrame.size.height = max(0, newFrame.height - keepTop)
        if transition.isAnimated {
            transition.updateFrame(view: page, frame: newFrame)
        } else {
            loomNavigation.stage.setPageFrame(newFrame, for: page, animated: false)
        }
        let chromeOffset = barOffset(for: owner)
        page.updateInternalLayout(barHeight: barHeight, slotLeadingInset: slotLeadingInset, slotTrailingInset: trailingInset, inset: newFrame.minY, barOffset: chromeOffset, transition: transition)
        let contentBounds = page.contentView.bounds
        let inset = slotLeadingInset
        owner.updateFrame(NSMakeRect(inset, 0, max(0, contentBounds.width - inset - trailingInset), contentBounds.height), inset: newFrame.minY, transition: transition)
        owner.updateNavigationHeaderOverflow(chromeOffset, transition: transition)
    }

    private(set) var headerOverflow: CGFloat = 0

    private func contentOverflow(for controller: ViewController) -> CGFloat {
        return controller.absorbsNavigationHeaderOverflow ? headerOverflow : 0
    }

    private func headerInset(for controller: ViewController) -> CGFloat {
        return controller.extendsBehindNavigationHeaders ? 0 : barInset + contentOverflow(for: controller)
    }

    private func barOffset(for controller: ViewController) -> CGFloat {
        if controller.extendsBehindNavigationHeaders {
            return barInset + headerOverflow
        }
        return controller.absorbsNavigationHeaderOverflow ? 0 : headerOverflow
    }

    private var loomHeaders: [LoomNavigationStage.Header] {
        [callHeader, header, additionalHeader].compactMap { header in
            guard let header, header.needShown, let view = header._view else { return nil }
            return .init(view: view, height: header.height, realHeight: header.realHeight)
        }
    }

    fileprivate func showLoomHeader(_ header: NavigationHeader, view: NavigationHeaderView, animated: Bool) -> Bool {
        guard header._view === view, header.isShown else { return true }
        header.needShown = true
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate
        updateActiveControllerLayout(barHeight: controller.barHeight, transition: transition)
        loomNavigation.stage.raiseHeaders(loomHeaders)
        return true
    }

    fileprivate func hideLoomHeader(_ view: NavigationHeaderView, height: CGFloat, animated: Bool) -> Bool {
        performSubviewPosRemoval(view, pos: NSPoint(x: view.frame.minX, y: -height), animated: animated, duration: 0.2, timingFunction: .easeOut)
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate
        updateActiveControllerLayout(barHeight: controller.barHeight, transition: transition)
        return true
    }

    func updateHeaderFrames(transition: ContainedViewLayoutTransition) {
        layoutLoomHeaders(for: controller, transition: transition)
    }

    private func layoutLoomHeaders(for controller: ViewController, transition: ContainedViewLayoutTransition) {
        let width = containerView.bounds.width
        let keepLeft = width == controller.stake.keepLeft ? 0 : controller.stake.keepLeft
        headerOverflow = loomNavigation.stage.layoutHeaders(
            loomHeaders,
            x: keepLeft + slotLeadingInset,
            width: max(0, width - keepLeft - slotLeadingInset - slotTrailingInset),
            place: { transition.updateFrame(view: $0, frame: $1) }
        )
    }

    func updateHeaderOverflow(animated: Bool) {
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate
        updateActiveControllerLayout(barHeight: controller.barHeight, transition: transition)
    }

    /// Forgets a controller's container (called when the controller is removed
    /// from the navigation stack permanently). Also detaches the controller's
    /// view from the container's `contentView` so the controller's strong
    /// reference to its own view is the only one left holding it.
    func discardContainer(for controller: ViewController) {
        let key = controller.internalId
        if let container = controllerContainers.removeValue(forKey: key) {
            container.removeFromSuperview()
            if controller.isLoaded(), controller.view.superview === container.contentView {
                controller.view.removeFromSuperview()
            }
        } else {
            var bp = 0
            bp += 1
        }
    }

    func discardContainerAfterCommit(for controller: ViewController) {
        guard let container = controllerContainers.removeValue(forKey: controller.internalId) else {
            return
        }
        container.isHidden = true
        var pending: (container: ControllerContainer, controller: ViewController)? = (container, controller)
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue, false, 2000001, { _, _ in
            autoreleasepool {
                guard let discarded = pending else {
                    return
                }
                pending = nil
                discarded.container.removeFromSuperview()
                if discarded.controller.isLoaded(), discarded.controller.view.superview === discarded.container.contentView {
                    discarded.controller.view.removeFromSuperview()
                }
            }
        })
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    /// Removes the controller from the navigation's bookkeeping: discards its
    /// container, then notifies the controller. Use this in any path that drops
    /// a controller from the stack so its retained subviews can be released.
    fileprivate func removeFromStack(_ controller: ViewController) {
        loomNavigation.forgetFocus(for: controller)
        discardContainer(for: controller)
        controller.didRemovedFromStack()
    }
    
    public func set(header:NavigationHeader?) {
        self.header?.hide(false)
        header?.navigation = self
        header?.supplyHeader = callHeader
        callHeader?.simpleHeader = header
        self.header = header
    }
    
    public func set(callHeader:CallNavigationHeader?) {
        self.callHeader?.hide(false)
        callHeader?.navigation = self
        header?.supplyHeader = callHeader
        callHeader?.simpleHeader = header
        self.callHeader = callHeader
    }

    public func set(additionalHeader:NavigationHeader?) {
        self.additionalHeader?.hide(false)
        additionalHeader?.navigation = self
        self.additionalHeader = additionalHeader
    }

    
    open override func loadView() {
        super.loadView();
        navigationBar.navigation = self
        view.layer?.masksToBounds = false
        bar = .init(height: 0)

    }
    
    public var navigationBarLeftPosition: CGFloat = 0 {
        didSet {
            navigationBar.needsLayout = true
            if persistentChromeInstalled {
                persistentToolbar.needsLayout = true
            }
        }
    }
    
    open override func viewDidLoad() {
        super.viewDidLoad()


        containerView.frame = bounds
        self.view.addSubview(containerView, positioned: .below, relativeTo: self.view.subviews.first)
        controller._frameRect = controllerFrame(for: controller)
        if self.applyAppearOnLoad {
            controller.viewWillAppear(false)
        }
        controller.navigationController = self

        setControllerFrame(controller, frame: controllerFrame(for: controller))
        containerView.addSubview(containerOf(controller))
        syncPersistentToolbar(for: controller, style: .none, transition: .immediate)

        if self.applyAppearOnLoad {
            Queue.mainQueue().justDispatch {
                self.controller.viewDidAppear(false)
            }
        }
        

    }
    
    public var barInset: CGFloat {
        var barInset: CGFloat = 0
        if let header = header, header.needShown {
            barInset += header.height
        }
        if let header = callHeader, header.needShown {
            barInset += header.height
        }
        if let header = additionalHeader, header.needShown {
            barInset += header.height
        }
        return barInset
    }

    /// Vertical offset at which the `additionalHeader` (e.g. the chat-export
    /// banner) sits — directly below the audio/call headers when those are shown.
    var additionalHeaderInset: CGFloat {
        var inset: CGFloat = 0
        if let header = callHeader, header.needShown {
            inset += header.height
        }
        if let header = header, header.needShown {
            inset += header.height
        }
        return inset
    }

    /// Frame for the `ControllerContainer` inside `containerView`. The container
    /// owns the full vertical area for the controller — bar + body — so the
    /// navigation bar can live inside it and inherit the container's rounded
    /// clipping. Per-controller `insets` are applied as well.
    internal func controllerFrame(for controller: ViewController, baseX: CGFloat = 0, width: CGFloat? = nil) -> NSRect {
        let insets = controller.insets
        let baseWidth = width ?? containerView.frame.width
        let x = baseX + insets.left
        let y = headerInset(for: controller) + insets.top
        let w = max(0, baseWidth - insets.left - insets.right)
        let h = max(0, containerView.frame.height - y - insets.bottom)
        return NSMakeRect(x, y, w, h)
    }
    
    override open func swapNavigationBar(leftView: BarView?, centerView: BarView?, rightView: BarView?, animation: NavigationBarSwapAnimation) {

        if let leftView = leftView {
            navigationBar.switchLeftView(leftView, animation: animation)
        }
        if let centerView = centerView {
            navigationBar.switchCenterView(centerView, animation: animation)
            if persistentToolbarActive {
                persistentToolbar.hostCenterView(controller.persistentToolbarCenterView, ownerBar: navigationBar)
            }
        }
        if let rightView = rightView {
            navigationBar.switchRightView(rightView, animation: animation)
            if persistentToolbarActive {
                persistentToolbar.hostRightView(rightView, ownerBar: navigationBar)
            }
        }
    }
    
    open override func viewDidResized(_ size: NSSize) {
        super.viewDidResized(size)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        containerView.frame = NSMakeRect(0, 0, size.width, size.height)
        if persistentChromeInstalled {
            persistentTransitionBackdrop.frame = NSMakeRect(0, 0, size.width, size.height)
            if containerView.layer?.mask === persistentTransitionMaskLayer {
                updatePersistentTransitionMaskFrame()
            }
        }
        CATransaction.commit()

        let settings = self.controller.stake
        let containerSize = containerView.frame.size

        let keepLeft: CGFloat = containerSize.width == settings.keepLeft ? 0 : settings.keepLeft
        let keepTop = containerSize.width == settings.keepLeft ? 0 : settings.keepTop()

        let width = containerSize.width - keepLeft
        let point = NSMakePoint(keepLeft, 0)

        layoutLoomHeaders(for: controller, transition: .immediate)

        if controller.isLoaded() {
            var frame = controllerFrame(for: controller, baseX: point.x, width: width)
            frame.origin.y += keepTop
            setControllerFrame(controller, frame: frame)

            if let tied = controller.tied {
                containerView.addSubview(containerOf(tied), positioned: .below, relativeTo: containerOf(controller))
                setControllerFrame(tied, frame: NSMakeRect(0, barInset + tied.bar.height, containerSize.width, containerSize.height - barInset - tied.bar.height))
                if tied.widthOnDisappear != nil {
                    tied.widthOnDisappear = containerSize.width
                }
            }

        }
        layoutPersistentToolbar(for: controller, transition: .immediate)

    }
    
    open override var canBecomeResponder: Bool {
        return false
    }
    open func currentControllerDidChange() {
        controller.updateContainerContentInsets(containerContentInsets, transition: .immediate)
        controllerDidChange?()
    }

    open override func updateContainerContentInsets(_ insets: NSEdgeInsets, transition: ContainedViewLayoutTransition) {
        super.updateContainerContentInsets(insets, transition: transition)
        enumerateControllers { controller, _ in
            controller.updateContainerContentInsets(insets, transition: transition)
            return false
        }
    }
    
    public override var backgroundColor: NSColor {
        set {
            self.view.background = newValue
            navigationBar.backgroundColor = newValue
        }
        get {
            return self.view.background
        }
    }
    
    public init(_ empty: ViewController, _ window: Window?) {
        self.empty = empty
        self.controller = empty
        let navigation = LoomNavigationController(root: empty)
        self.loomNavigation = navigation
        self.containerView = navigation.stage

        super.init()
        self._window = window
        // A NavigationViewController fills its parent and applies inset handling
        // to its active child internally — never let an outer container double up.
        self.insets = NSEdgeInsets()
    }
    
    public var stackCount:Int {
        return stack.count
    }
    
    deinit {
        if let persistentGlassObserver {
            NotificationCenter.default.removeObserver(persistentGlassObserver)
        }
        self.pushDisposable.dispose()
        if cleanupAfterDeinit {
            while !stack.isEmpty {
                let value = stack.removeFirst()
                
                value.removeFromSuperview()
            }
        }
    }
    
    public func stackInsert(_ controller:ViewController, at: Int) -> Void {
        controller.navigationController = self
        controller.loadViewIfNeeded(self.bounds)
        stack.insert(controller, at: at)
    }

    func appendNavigationController(_ controller: ViewController) {
        loomNavigation.push(controller)
    }

    func removeNavigationTop() {
        loomNavigation.pop()
    }

    private func installPersistentChrome() {
        guard !persistentChromeInstalled else { return }
        persistentChromeInstalled = true
        persistentTransitionBackdrop.frame = bounds
        persistentTransitionBackdrop.isHidden = true
        persistentTransitionBackdrop.isEventLess = true
        view.addSubview(persistentTransitionBackdrop, positioned: .below, relativeTo: containerView)
        persistentToolbar.navigation = self
        persistentToolbar.isHidden = true
        persistentEdgeBlur.isEventLess = true
        persistentEdgeBlur.isHidden = true
        view.addSubview(persistentEdgeBlur, positioned: .above, relativeTo: containerView)
        view.addSubview(persistentToolbar, positioned: .above, relativeTo: persistentEdgeBlur)
        persistentGlassObserver = NotificationCenter.default.addObserver(forName: systemLiquidGlassDidChange, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            for (_, container) in self.controllerContainers {
                container.updateLocalizationAndTheme(theme: presentation)
            }
            self.persistentToolbar.updateLocalizationAndTheme(theme: presentation)
            self.layoutPersistentToolbar(for: self.controller, transition: .immediate)
        }
    }

    private func raisePersistentToolbar() {
        let views = view.subviews
        guard let container = views.firstIndex(of: containerView),
              let blur = views.firstIndex(of: persistentEdgeBlur),
              let toolbar = views.firstIndex(of: persistentToolbar),
              blur < container || toolbar < blur else { return }
        view.addSubview(persistentEdgeBlur, positioned: .above, relativeTo: containerView)
        view.addSubview(persistentToolbar, positioned: .above, relativeTo: persistentEdgeBlur)
    }

    public func clearForwardStack() {
        guard !forwardStack.isEmpty else { return }
        let stale = forwardStack
        forwardStack.removeAll()
        for controller in stale {
            removeFromStack(controller)
        }
        refreshPersistentToolbarHistory()
    }

    public func refreshPersistentToolbarHistory() {
        guard persistentChromeInstalled else { return }
        let canBack = (toolbarHistoryProvider?.canNavigateBack ?? false) || stackCount > 2
        let canForward = !forwardStack.isEmpty || (toolbarHistoryProvider?.canNavigateForward ?? false)
        persistentToolbar.updateHistoryState(canGoBack: canBack, canGoForward: canForward)
    }

    func refreshPersistentToolbarTitle(for target: ViewController) {
        guard persistentToolbarActive, target === controller else { return }
        let text = target.centerBarView.text?.string ?? target.defaultBarTitle
        persistentToolbar.setTitle(text, style: .none)
    }

    private func updatePersistentTransitionMaskFrame() {
        let insetLeft = max(0, slotLeadingInset)
        let insetRight = max(0, slotTrailingInset)
        persistentTransitionMaskLayer.frame = CGRect(
            x: insetLeft,
            y: 0,
            width: max(0, containerView.bounds.width - insetLeft - insetRight),
            height: containerView.bounds.height
        )
    }

    private func setPersistentTransitionBackdropActive(_ active: Bool, color: NSColor? = nil) {
        if active {
            installPersistentChrome()
        }
        guard persistentChromeInstalled else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if active {
            persistentTransitionBackdrop.frame = bounds
            persistentTransitionBackdrop.backgroundColor = color ?? controller.backdorColor
            persistentTransitionBackdrop.isHidden = false
            containerView.layer?.backgroundColor = nil
            if slotLeadingInset > 0 || slotTrailingInset > 0 {
                persistentTransitionMaskLayer.backgroundColor = NSColor.white.cgColor
                updatePersistentTransitionMaskFrame()
                containerView.layer?.mask = persistentTransitionMaskLayer
            } else {
                containerView.layer?.mask = nil
            }
        } else {
            persistentTransitionBackdrop.isHidden = true
            containerView.layer?.backgroundColor = nil
            if containerView.layer?.mask === persistentTransitionMaskLayer {
                containerView.layer?.mask = nil
            }
        }
    }

    public func updatePersistentToolbarAppearance(tint: NSColor?, colored: Bool) {
        guard persistentToolbarActive else { return }
        persistentToolbar.setPillAppearance(tint: tint, colored: colored)
    }

    private func layoutPersistentToolbar(for target: ViewController, transition: ContainedViewLayoutTransition) {
        guard persistentChromeInstalled else { return }
        let pillOnly = target.persistentToolbarShowsOnlyHistoryControls
        let active = persistentToolbarActive && target.usesPersistentToolbar && (target.barHeight > 0 || pillOnly)
        guard active else {
            persistentEdgeBlur.isHidden = true
            persistentToolbar.isHidden = true
            return
        }
        let insets = target.insets
        let keepLeft = frame.width == target.stake.keepLeft ? 0 : target.stake.keepLeft
        let keepTop = frame.width == target.stake.keepLeft ? 0 : target.stake.keepTop()
        let topOffset = target.extendsBehindNavigationHeaders ? barOffset(for: target) : headerInset(for: target)
        let barOffsetY = topOffset + keepTop + insets.top
        let toolbarHeight = target.barHeight > 0 ? target.barHeight : NavigationBarStyle.defaultHeight
        let barWidth = max(0, bounds.width - keepLeft - insets.left - insets.right - slotLeadingInset - slotTrailingInset)
        let barFrame = NSMakeRect(keepLeft + insets.left + slotLeadingInset, barOffsetY, barWidth, toolbarHeight)
        transition.updateFrame(view: persistentToolbar, frame: barFrame)
        persistentToolbar.isHidden = false
        persistentToolbar.layout()

        if pillOnly {
            persistentEdgeBlur.isHidden = true
        } else {
            let blurRect = NSMakeRect(keepLeft + insets.left, barOffsetY, max(0, bounds.width - keepLeft - insets.left - insets.right), toolbarHeight)
            transition.updateFrame(view: persistentEdgeBlur, frame: blurRect)
            let blursContentUnderBar = !target.barIsReal && System.blurEnabled
            let fadeSize = max(1, blurRect.height * 0.6)
            let blur = blursContentUnderBar ? EdgeEffectView.Blur(rect: blurRect, edgeSize: fadeSize) : nil
            persistentEdgeBlur.update(color: presentation.colors.listBackground, blur: blur, alpha: 0.6, edge: .bottom, edgeSize: fadeSize, rect: blurRect, transition: transition)
            persistentEdgeBlur.isHidden = false
        }

        raisePersistentToolbar()
    }

    private func syncPersistentToolbar(for target: ViewController, style: ViewControllerStyle, transition: ContainedViewLayoutTransition) {
        let pillOnly = target.persistentToolbarShowsOnlyHistoryControls
        let active = target.usesPersistentToolbar && (target.barHeight > 0 || pillOnly)
        persistentToolbarActive = active
        if active {
            installPersistentChrome()
            persistentToolbar.showsOnlyHistoryControls = pillOnly
            persistentToolbar.setPillAppearance(tint: nil, colored: false)
            if !pillOnly {
                let text = target.centerBarView.text?.string ?? target.defaultBarTitle
                persistentToolbar.setTitle(text, style: style)
                let ownerBar = existingContainerOf(target)?.navigationBar
                persistentToolbar.hostCenterView(target.persistentToolbarCenterView, ownerBar: ownerBar)
                persistentToolbar.hostRightView(target.rightBarView, ownerBar: ownerBar)
            }
            layoutPersistentToolbar(for: target, transition: transition)
            refreshPersistentToolbarHistory()
        } else if persistentChromeInstalled {
            persistentToolbar.showsOnlyHistoryControls = false
            persistentToolbar.setPillAppearance(tint: nil, colored: false)
            persistentToolbar.releaseCenterView()
            persistentToolbar.releaseRightView()
            persistentToolbar.isHidden = true
            persistentEdgeBlur.isHidden = true
        }
    }

    public func performPersistentToolbarBack() {
        guard !isLocked else { return }
        if stackCount > 2 {
            guard controller.usesPersistentToolbar, stack[stackCount - 2].usesPersistentToolbar, controller.canReopenWithForward else {
                back(forceAnimated: true)
                return
            }
            guard controller.invokeNavigationBack() else { return }
            let popped = controller
            removeNavigationTop()
            forwardStack.append(popped)
            if forwardStack.count > 12 {
                let oldest = forwardStack.removeFirst()
                removeFromStack(oldest)
            }
            show(stack[stackCount - 1], .pop)
            return
        }
        if let provider = toolbarHistoryProvider, provider.canNavigateBack {
            provider.navigateBack(in: self)
            return
        }
        if stackCount > 1 {
            back()
        }
    }

    public func performPersistentToolbarForward() {
        guard !isLocked else { return }
        if !forwardStack.isEmpty {
            let next = forwardStack.removeLast()
            next.navigationController = self
            appendNavigationController(next)
            show(next, .push)
            return
        }
        if let provider = toolbarHistoryProvider, provider.canNavigateForward {
            provider.navigateForward(in: self)
        }
    }
    
    open func push(_ controller:ViewController, _ animated:Bool = true, style: ViewControllerStyle? = nil, clearStack: Bool = false) -> Void {
        if controller.abolishWhenNavigationSame, controller.navigationIdentity == self.controller.navigationIdentity {
            return
        }
        clearForwardStack()

        controller.navigationController = self
        controller.loadViewIfNeeded(self.bounds)
        self.controller.readyToDetach()
        self.pushDisposable.set((controller.ready.get() |> take(1)).start(next: {[weak self] _ in
            if let strongSelf = self {
                controller.navigationController = strongSelf
                
                strongSelf.appendNavigationController(controller)
                
                let newStyle:ViewControllerStyle
                if let style = style {
                    newStyle = style
                } else {
                    newStyle = animated && strongSelf.stack.count > 1 ? .push : .none
                }
                strongSelf.show(controller, newStyle)
            }
        }))
    }
    
    
    private var transitionGeneration = 0

    func show(_ controller: ViewController, _ requestedStyle: ViewControllerStyle) {
        lock = true
        transitionGeneration &+= 1
        let generation = transitionGeneration

        let window = self.window
        let style = window == nil ? .none : requestedStyle
        if let window, style == .none || (style == .push && window.inLiveSwiping) {
            window.abortSwiping()
            lock = true
        }

        let keepLeft = frame.width == controller.stake.keepLeft ? 0 : controller.stake.keepLeft

        
        let previous:ViewController = self.controller;
        controller.navigationController = self
        if let window, previous !== controller, stack.contains(where: { $0 === previous }) {
            if previous.restoresFocusAfterNavigation {
                loomNavigation.rememberFocus(for: previous, in: containerOf(previous), window: window)
            } else {
                loomNavigation.forgetFocus(for: previous)
            }
        }



        previous.setToNextController(controller, style: style)
        controller.setToPreviousController(previous, style: style)

        // containerView stays full-size; the new controller's `insets` are applied
        // only to the new controller's view (and its navigation bar). The previous
        // controller keeps its own frame so it doesn't visually shift while sliding
        // out during the transition.
        let keepTop = frame.width == controller.stake.keepLeft ? 0 : controller.stake.keepTop()
        var contentInset = controller.barHeight + keepTop

        let size = CGSize(width: containerView.frame.width - keepLeft, height: containerView.frame.height)
        let point = NSMakePoint(keepLeft, contentInset)

        
        if(previous === controller && stackCount > 1) {
            previous.viewWillDisappear(false)
            previous.viewDidDisappear(false)
            
            controller.viewWillAppear(false)
            controller.viewDidAppear(false)
            _ = controller.becomeFirstResponder()
            lock = false

            return;
        }
        
        
        

        layoutLoomHeaders(for: controller, transition: .immediate)




        // Each container has its own bar; no shared-bar position animation needed.

        
     
        
        if keepLeft > 0 || previous.stake.keepIn {
            controller.tied = previous
        } else {
            controller.tied = nil
        }
        previous.tied = nil
        
       // controller.view.removeFromSuperview()
        
        let popInteractiveInset: CGFloat? = window?.inLiveSwiping == true ? containerOf(controller).frame.minX : nil

        do {
            let insets = controller.insets
            let y = headerInset(for: controller) + keepTop + insets.top
            setControllerFrame(controller, frame: NSMakeRect(point.x + insets.left, y, max(0, size.width - insets.left - insets.right), max(0, containerView.frame.height - y - insets.bottom)))
        }
       
        
        let reloadHeaders = { [weak self] in
            guard let self else { return }
            loomNavigation.stage.raiseHeaders(self.loomHeaders)
        }
        
        var pfrom:CGFloat = 0, pto:CGFloat = 0, nto:CGFloat = 0, nfrom:CGFloat = 0;

        let controllerContainer = containerOf(controller)

        if style == .none {
            CATransaction.begin()

            previous.viewWillDisappear(false);
            controllerContainers[previous.internalId]?.backdropView.isHidden = false
            previous.setTransitionBackgroundHidden(false)
            controllerContainers[previous.internalId]?.removeFromSuperview()
            controllerContainer.backdropView.isHidden = false
            controller.setTransitionBackgroundHidden(false)
            controllerContainer.layer?.opacity = 1
            setPersistentTransitionBackdropActive(false)
            containerView.addSubview(controllerContainer)

            if let index = stack.firstIndex(of: previous) {
                if previous.removeAfterDisapper {
                    self.stack.remove(at: index)
                    loomNavigation.forgetFocus(for: previous)
                } else if previous.stake.keepLeft > 0 {
                    self.stack.remove(at: index)
                    loomNavigation.forgetFocus(for: previous)
                }
            }

            if !self.stack.contains(where: { $0 === previous }) && !self.forwardStack.contains(where: { $0 === previous }) {
                self.discardContainer(for: previous)
            }

            self.controller = controller
            syncPersistentToolbar(for: controller, style: .none, transition: .immediate)

            controller.viewWillAppear(false);
            previous.viewDidDisappear(false);
            controller.viewDidAppear(false);
            restoreNavigationFocus(for: controller, in: controllerContainer)
            lock = false

            reloadHeaders()

            CATransaction.commit()

            return
        }

        let previousContainer = containerOf(previous)
        let persistentTransition = previous.usesPersistentToolbar && controller.usesPersistentToolbar
        let paneWidth = max(1, frame.width - slotLeadingInset - slotTrailingInset)
        let persistentSlideDistance = min(paneWidth, 680)
        let persistentDuration: Double = 0.46

        if persistentTransition {
            setPersistentTransitionBackdropActive(true, color: controller.backdorColor)
            controllerContainer.backdropView.isHidden = true
            previousContainer.backdropView.isHidden = true
            controller.setTransitionBackgroundHidden(true)
            previous.setTransitionBackgroundHidden(true)
        } else {
            controllerContainer.backdropView.isHidden = false
            previousContainer.backdropView.isHidden = false
            controller.setTransitionBackgroundHidden(false)
            previous.setTransitionBackgroundHidden(false)
            setPersistentTransitionBackdropActive(false)
        }

        switch style {
        case .push:

            controller.view.disableHierarchyDynamicContent()

            previous.viewWillDisappear(true);
            controller.viewWillAppear(true);

            if persistentTransition {
                nfrom = popInteractiveInset ?? (keepLeft + controller.insets.left + persistentSlideDistance)
            } else {
                nfrom = popInteractiveInset != nil ? popInteractiveInset! : frame.width
            }
            nto = keepLeft + controller.insets.left
            pfrom = previousContainer.frame.minX
            if previous.stake.keepLeft > 0 && previous.stake.keepLeft != frame.width {
                pto = frame.maxX
            } else if keepLeft > 0 {
                pto = 0
            } else if persistentTransition {
                pto = -persistentSlideDistance
            } else {
                pto = LoomNavigationStage.retreat(width: paneWidth, fullSlide: controller.fullSlideAnimation)
            }

            if persistentTransition {
                controllerContainer.layer?.opacity = 1
                previousContainer.layer?.opacity = 1
            } else if popInteractiveInset == nil {
                controllerContainer.backdropView.layer?.opacity = 0
                previousContainer.backdropView.layer?.opacity = 1
            }

        case .pop:

            controller.view.disableHierarchyDynamicContent()

            previous.viewWillDisappear(true);
            controller.viewWillAppear(true);

            if let popInteractiveInset = popInteractiveInset {
                nfrom = popInteractiveInset
            } else if previous.stake.keepLeft > 0 && previous.stake.keepLeft != frame.width {
                nfrom = 0
            } else if persistentTransition {
                nfrom = controller.insets.left - persistentSlideDistance
            } else {
                nfrom = LoomNavigationStage.retreat(width: paneWidth, fullSlide: previous.fullSlideAnimation)
            }

            nto = controller.insets.left
            pfrom = previousContainer.frame.minX
            if persistentTransition {
                pto = popInteractiveInset != nil ? max(pfrom + persistentSlideDistance * 0.5, persistentSlideDistance) : persistentSlideDistance
            } else {
                pto = frame.width
            }

            if persistentTransition {
                if popInteractiveInset == nil {
                    controllerContainer.layer?.opacity = 1
                    previousContainer.layer?.opacity = 1
                }
            } else if popInteractiveInset == nil {
                controllerContainer.backdropView.layer?.opacity = 1
                previousContainer.backdropView.layer?.opacity = 1
            }

        case .none:
            break
        }

        self.controller = controller
        syncPersistentToolbar(for: controller, style: style, transition: .immediate)


        let prevBackgroundView: NSView? = (!persistentTransition && !previous.isOpaque) ? View(frame: containerView.frame) : nil
        let nextBackgroundView: NSView? = (!persistentTransition && !controller.isOpaque) ? View(frame: containerView.frame) : nil

        if let nextBackgroundView {
            controllerContainer.addSubview(nextBackgroundView, positioned: .below, relativeTo: controllerContainer.subviews.first)
            nextBackgroundView.setFrameOrigin(NSMakePoint(nextBackgroundView.frame.minX, -controllerContainer.frame.minY))
        }
        if let prevBackgroundView {
            previousContainer.addSubview(prevBackgroundView, positioned: .below, relativeTo: previousContainer.subviews.first)
            prevBackgroundView.setFrameOrigin(NSMakePoint(prevBackgroundView.frame.minX, -previousContainer.frame.minY))
        }


        if let index = stack.firstIndex(of: previous) {
            if previous.removeAfterDisapper {
                self.stack.remove(at: index)
                loomNavigation.forgetFocus(for: previous)
            } else if previous.stake.keepLeft > 0 {
                self.stack.remove(at: index)
                loomNavigation.forgetFocus(for: previous)
            }
        }


        let parkBeforeAttach = (style == .push || persistentTransition) && controllerContainer.superview == nil
        if parkBeforeAttach {
            controllerContainer.setFrameOrigin(NSMakePoint(nfrom, controllerContainer.frame.minY))
        }
        let revealController = loomNavigation.stage.prepareTransition(to: controllerContainer, from: previousContainer, isPush: style == .push, updateHeaders: reloadHeaders)

        CATransaction.begin()
        defer {
            if !persistentTransition {
                revealController()
            }
            CATransaction.commit()
        }
        previousContainer.setFrameOrigin(NSMakePoint(pfrom, previousContainer.frame.minY))
        if !parkBeforeAttach {
            controllerContainer.setFrameOrigin(NSMakePoint(nfrom, controllerContainer.frame.minY))
        }

        let scaledDuration = persistentTransition ? persistentDuration : self.scaledAnimationDuration(controller.animationStyle.duration)
        let moveCurve: CAMediaTimingFunctionName = .spring
        let backdropCurve: CAMediaTimingFunctionName = .spring
        if persistentTransition {
            if style == .push {
                if popInteractiveInset == nil {
                    controllerContainer.layer?.opacity = 0
                }
                fadeNavigationView(controllerContainer, to: 1, duration: 0.16, curve: .easeOut)
                fadeNavigationView(previousContainer, to: 0, duration: 0.20, curve: .easeOut)
            } else if style == .pop {
                if popInteractiveInset == nil {
                    controllerContainer.layer?.opacity = 0
                }
                fadeNavigationView(controllerContainer, to: 1, duration: 0.22, curve: .easeOut)
                fadeNavigationView(previousContainer, to: 0, duration: 0.22, curve: .easeOut)
            }
        } else if style == .push {
            fadeNavigationView(controllerContainer.backdropView, to: 1, duration: scaledDuration / 3, curve: backdropCurve)
        }

        moveNavigationView(previousContainer, to: pto, duration: scaledDuration, curve: moveCurve, completion: { [weak prevBackgroundView, weak self, weak previousContainer] _ in
            prevBackgroundView?.removeFromSuperview()
            guard let self = self else { return }
            if persistentTransition,
               self.transitionGeneration == generation || (self.controller !== previous && previousContainer?.layer?.animation(forKey: "position") == nil) {
                previousContainer?.backdropView.isHidden = false
                previous.setTransitionBackgroundHidden(false)
            }
            if self.controller === previous { return }

            let stillInStack = self.stack.contains(where: { $0 === previous }) || self.forwardStack.contains(where: { $0 === previous })
            let removeFromStage = (keepLeft == 0) || (previous.stake.keepLeft > 0)

            if !stillInStack {
                self.discardContainer(for: previous)
                previous.viewDidDisappear(true)
            } else if removeFromStage {
                previousContainer?.layer?.opacity = 1
                previousContainer?.removeFromSuperview()
                previous.viewDidDisappear(true)
            }
        });


        moveNavigationView(controllerContainer, to: nto, duration: scaledDuration, curve: moveCurve, completion: { [weak nextBackgroundView, weak controllerContainer, weak self] completed in
            guard let `self` = self else { return }
            nextBackgroundView?.removeFromSuperview()
            let isCurrent = self.controller === controller && self.transitionGeneration == generation
            if isCurrent {
                if persistentTransition {
                    controllerContainer?.backdropView.isHidden = false
                    controller.setTransitionBackgroundHidden(false)
                    self.setPersistentTransitionBackdropActive(false)
                }
                controllerContainer?.layer?.opacity = 1
                controller.viewDidAppear(true);
                if let controllerContainer {
                    self.restoreNavigationFocus(for: controller, in: controllerContainer)
                }
                nextBackgroundView?.removeFromSuperview()
            } else if persistentTransition,
                      self.controller !== controller,
                      controllerContainer?.layer?.animation(forKey: "position") == nil {
                controllerContainer?.backdropView.isHidden = false
                controller.setTransitionBackgroundHidden(false)
            }
            if isCurrent { self.lock = false }
            controller.view.restoreHierarchyDynamicContent()

        })

        if !persistentTransition && style == .pop {
            fadeNavigationView(previousContainer.backdropView, to: 0, duration: scaledDuration / 3, curve: backdropCurve)
        }

    }

    private func restoreNavigationFocus(for controller: ViewController, in page: NSView) {
        guard let window, !navigationIsCovered(in: window) else { return }
        _ = controller.becomeFirstResponder()
        loomNavigation.restoreFocus(for: controller, in: page, window: window)
    }

    private func moveNavigationView(_ view: NSView, to x: CGFloat, duration: Double, animated: Bool = true, curve: CAMediaTimingFunctionName = .spring, completion: ((Bool) -> Void)? = nil) {
        LoomNavigationStage.move(view, to: x, duration: duration, animated: animated, curve: curve == .spring ? nil : curve, completion: completion)
    }

    private func fadeNavigationView(_ view: NSView, to opacity: CGFloat, duration: Double, animated: Bool = true, curve: CAMediaTimingFunctionName = .easeOut) {
        LoomNavigationStage.fade(view, to: Float(opacity), duration: duration, animated: animated, curve: curve == .spring ? nil : curve)
    }
    
    public func first(_ f:(ViewController)->Bool) -> ViewController? {
        return self.stack.first(where: f)
    }
    
    open override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        navigationBar.updateLocalizationAndTheme(theme: theme)
        if let callHeader = callHeader, callHeader.needShown {
            callHeader.view.updateLocalizationAndTheme(theme: theme)
        }
        if let header = header, header.needShown {
            header.view.updateLocalizationAndTheme(theme: theme)
        }
        if let additionalHeader = additionalHeader, additionalHeader.needShown {
            additionalHeader.view.updateLocalizationAndTheme(theme: theme)
        }

        for controller in self.stack {
            if controller != self.controller, controller.isLoaded() {
                controller.leftBarView.updateLocalizationAndTheme(theme: theme)
                controller.centerBarView.updateLocalizationAndTheme(theme: theme)
                controller.rightBarView.updateLocalizationAndTheme(theme: theme)
            }
        }

        // The per-controller backdrop / glass live on ControllerContainer, not
        // inside the controller view, so the controller's own theme pass
        // doesn't reach them. Refresh every cached container so the .plain
        // backdrop color and the LiquidGlassView's appearance get rebuilt.
        for (_, container) in controllerContainers {
            container.updateLocalizationAndTheme(theme: theme)
        }
        if persistentChromeInstalled {
            persistentToolbar.updateLocalizationAndTheme(theme: theme)
            if !persistentTransitionBackdrop.isHidden {
                persistentTransitionBackdrop.backgroundColor = controller.backdorColor
            }
            layoutPersistentToolbar(for: controller, transition: .immediate)
        }
    }
    

    open func invokeBack(animated:Bool = true, forceAnimated: Bool = false, animationStyle: ViewControllerStyle = .pop, checkLock: Bool = true) {
        if !isLocked, let last = stack.last, !checkLock || last.invokeNavigationBack() {
            if stackCount > 1 {
                clearForwardStack()
                let controller = stack[stackCount - 2]
                removeNavigationTop()
                last.didRemovedFromStack()
                show(controller, animated || forceAnimated ? animationStyle : .none)
            } else {
                doSomethingOnEmptyBack?()
            }
        }
    }
    
    open func back(animated:Bool = true, forceAnimated: Bool = false, animationStyle: ViewControllerStyle = .pop) -> Void {
        self.invokeBack(animated: animated, forceAnimated: forceAnimated, animationStyle: animationStyle, checkLock: true)
    }
    
    
    public var doSomethingOnEmptyBack: (()->Void)? = nil


    
    public func to( index:Int? = nil) -> Void {
        if stackCount > 1, let index = index {
            clearForwardStack()
            if index < 0 {
                gotoEmpty(false)
            } else {
                let controller = stack[index]
                let range = min(max(1, index + 1), stackCount) ..< stackCount
                let copy = stack[range]
                stack.removeSubrange(range)
                for controller in copy {
                    removeFromStack(controller)
                }
                show(controller, .none)
            }
        }
    }

    public func gotoEmpty(_ animated:Bool = true) -> Void {
        if controller != empty {
            popLoomToRoot(animated)
        }
    }

    public func close(animated:Bool = true) ->Void {
        if stackCount > 1 && !isLocked {
            popLoomToRoot(animated)
        }
    }

    private func popLoomToRoot(_ animated: Bool) {
        clearForwardStack()
        if stack.first !== empty { stack.insert(empty, at: 0) }
        for removed in loomNavigation.popToRoot().reversed() {
            if removed === controller {
                removed.didRemovedFromStack()
            } else {
                removeFromStack(removed)
            }
        }
        show(empty, animated ? .pop : .none)
    }
    
    public func set(modalAction:NavigationModalAction, _ showView:Bool = true) {
        self.modalAction?.view?.removeFromSuperview()
        self.modalAction = modalAction
        modalAction.navigation = self
        if showView {
            let actionView = NavigationModalView(action: modalAction, viewController: self)
            modalAction.view = actionView
            actionView.frame = bounds
            view.addSubview(actionView)
        }  
    }
    
    public func removeImmediately(_ controller: ViewController, upNext: Bool = true) {
        if let index = self.stack.firstIndex(where: { $0.internalId == controller.internalId }) {
            if index == self.stack.count - 1, upNext {
                if self.stack.count > index {
                    show(self.stack[index - 1], .none)
                } else {
                    show(self.empty, .none)
                }
            }
            self.stack.remove(at: index)
            removeFromStack(controller)
        }
    }
    
    public func index(of controller: ViewController) -> Int? {
        return self.stack.firstIndex(of: controller)
    }
    
    public func removeUntil(_ controllerType: ViewController.Type) {
        let index = stack.firstIndex(where: { current in
            return current.className == NSStringFromClass(controllerType)
        })
        if let index = index {
            while stack.count - 1 > index {
                let controller = stack.removeLast()
                removeFromStack(controller)
            }
        } else {
            while stack.count > 1 {
                let controller = stack.removeLast()
                removeFromStack(controller)
            }
        }
    }

    public func removeAll() {
        clearForwardStack()
        for controller in stack {
            loomNavigation.forgetFocus(for: controller)
            discardContainer(for: controller)
        }
        stack.removeAll()
    }
    
    public func removeModalAction() {
        self.modalAction?.view?.removeFromSuperview()
        self.modalAction = nil
    }
    
    public func enumerateControllers(_ f:(ViewController, Int)->Bool) {
        for i in stride(from: stack.count - 1, to: -1, by: -1) {
            if f(stack[i], i) {
                break
            }
        }
    }
    
    open override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if controller.redirectUserInterfaceCalls {
            controller.viewWillAppear(animated)
        }
    }
    
    
    open var previousController: ViewController? {
        if stackCount > 1 {
            return stack[stackCount - 2]
        }
        return nil
    }
    
    open var canSwipeBack: Bool {
        return self.stackCount > 1 // (self.genericView.state == .single || self.stackCount > 2)
    }

    func navigationIsCovered(in window: Window) -> Bool {
        if !window.sheets.isEmpty || hasPopover(window) || contextMenuOnScreen() { return true }
        if modal != nil, let wrapper = activeModalControllers(for: window).last as? ModalController, wrapper.controller === self {
            return false
        }
        return hasModals(window)
    }
    
    
    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        window?.set(handler: { [weak self] _ in
            guard let self, let window = self.window, self.view.window === window,
                  !self.view.isHiddenOrHasHiddenAncestor, !self.navigationIsCovered(in: window) else { return .rejected }
            if (self.controller as? NavigationBackBehavior)?.commandBackKeyPassThrough == true { return .invokeNext }
            if self.persistentToolbarActive {
                self.performPersistentToolbarBack()
                return .invoked
            }
            if self is MajorNavigationController { return self.backKeyAction() }
            return self.invokeEmbeddedBack(self.controller.backKeyAction())
        }, with: self, for: .LeftBracket, priority: responderPriority, modifierFlags: [.command])

        window?.set(handler: { [weak self] _ in
            guard let self, let window = self.window, self.view.window === window,
                  !self.view.isHiddenOrHasHiddenAncestor, !self.navigationIsCovered(in: window),
                  self.persistentToolbarActive else { return .rejected }
            self.performPersistentToolbarForward()
            return .invoked
        }, with: self, for: .RightBracket, priority: responderPriority, modifierFlags: [.command])

        if !(self is MajorNavigationController) {
            window?.set(handler: { [weak self] _ in
                guard let self, let window = self.window, self.view.window === window,
                      !self.view.isHiddenOrHasHiddenAncestor, !self.navigationIsCovered(in: window) else { return .rejected }
                return self.invokeEmbeddedBack(self.controller.escapeKeyAction())
            }, with: self, for: .Escape, priority: responderPriority)
        }

        self.window?.add(swipe: { [weak self] direction, animated -> SwipeHandlerResult in

            guard let `self` = self, let window = self.window else {
                return .failed
            }

            let isStart: Bool
            switch direction {
            case .left(.start): isStart = true
            default: isStart = false
            }
            if isStart {
                guard self.containerOf(self.controller).layer?.animationKeys() == nil else { return .failed }
                if self.navigationIsCovered(in: window) {
                    return .failed
                }
                let mouseInWindow = window.mouseLocationOutsideOfEventStream
                let hit = window.contentView.flatMap { $0.hitTest($0.convert(mouseInWindow, from: nil)) }
                if hit?.enclosingHorizontalScrollConsumer(atWindowPoint: mouseInWindow) != nil {
                    return .failed
                }
                if let view = hit?.superview, view.enclosingScrollView is HorizontalScrollView {
                    return .failed
                }
            }


            switch direction {
            case let .left(state):

                self.controller.updateSwipingState(state, controller: self.controller, isPrevious: false)
                self.previousController?.updateSwipingState(state, controller: self.controller, isPrevious: true)

                switch state {
                case .start:

                    guard let previous = self.previousController, self.controller.supportSwipes, self.stackCount > 1 && !self.isLocked, self.canSwipeBack else {return .failed}

                    let persistentSwipe = self.controller.usesPersistentToolbar && previous.usesPersistentToolbar
                    if let stage = self.containerView as? LoomNavigationStage {
                        stage.swipeBackUsesDistanceThreshold = persistentSwipe ? false : ((self.controller as? NavigationBackBehavior)?.swipeBackUsesDistanceThreshold == true)
                    }
                    let previousContainer = self.containerOf(previous)
                    let activeContainer = self.containerOf(self.controller)

                    let fullSlide = self.controller.fullSlideAnimation
                    let paneWidth = max(1, self.containerView.frame.width - self.slotLeadingInset - self.slotTrailingInset)
                    let persistentSlideDistance = min(paneWidth, 680)
                    let startX: CGFloat = persistentSwipe ? -persistentSlideDistance : (fullSlide ? -self.frame.width : 0)
                    self.setControllerFrame(previous, frame: self.controllerFrame(for: previous, baseX: startX))
                    if persistentSwipe {
                        self.setPersistentTransitionBackdropActive(true, color: self.controller.backdorColor)
                        activeContainer.backdropView.isHidden = true
                        previousContainer.backdropView.isHidden = true
                        self.controller.setTransitionBackgroundHidden(true)
                        previous.setTransitionBackgroundHidden(true)
                        previousContainer.layer?.opacity = 0
                    }

                    self.containerView.addSubview(previousContainer, positioned: .below, relativeTo: activeContainer)


                    let prevBackgroundView: NSView = View(frame: self.containerView.frame)
                    let nextBackgroundView: NSView = View(frame: self.containerView.frame)

                    self.removeSwipeBackgroundViews()
                    if !persistentSwipe && !previous.isOpaque {
                        previousContainer.addSubview(prevBackgroundView, positioned: .below, relativeTo: previousContainer.subviews.first)
                        prevBackgroundView.setFrameOrigin(NSMakePoint(prevBackgroundView.frame.minX, -previousContainer.frame.minY))
                        self.swipeBackgroundViews.append(WeakReference(value: prevBackgroundView))
                    }
                    if !persistentSwipe && !self.controller.isOpaque {
                        activeContainer.addSubview(nextBackgroundView, positioned: .below, relativeTo: activeContainer.subviews.first)
                        nextBackgroundView.setFrameOrigin(NSMakePoint(nextBackgroundView.frame.minX, -activeContainer.frame.minY))
                        self.swipeBackgroundViews.append(WeakReference(value: nextBackgroundView))
                    }

                    self.lock = true
                    return .success(previous)
                case let .swiping(delta, previous):
                    let settings = self.controller.stake

                    let keepLeft: CGFloat = self.frame.width == settings.keepLeft ? 0 : settings.keepLeft
                    let activeInsetLeft = self.controller.insets.left
                    let previousInsetLeft = previous.insets.left

                    let activeContainer = self.containerOf(self.controller)
                    let previousContainer = self.containerOf(previous)

                    let activeRestX = keepLeft + activeInsetLeft
                    let width = self.containerView.frame.width
                    let fullSlide = self.controller.fullSlideAnimation
                    if self.controller.usesPersistentToolbar && previous.usesPersistentToolbar {
                        let paneWidth = max(1, width - self.slotLeadingInset - self.slotTrailingInset)
                        let slideDistance = min(paneWidth, 680)
                        let positive = max(0, min(delta, slideDistance))
                        let progress = positive / slideDistance
                        activeContainer.setFrameOrigin(NSPoint(x: activeRestX + positive, y: activeContainer.frame.minY))
                        activeContainer.layer?.opacity = Float(max(0, 1 - progress * 0.65))
                        previousContainer.setFrameOrigin(NSPoint(x: -slideDistance + positive + previousInsetLeft, y: previousContainer.frame.minY))
                        previousContainer.layer?.opacity = Float(min(1, progress * 1.2))
                        return .deltaUpdated(available: positive)
                    }
                    let previousStart = keepLeft > 0 ? 0 : LoomNavigationStage.retreat(width: width - self.slotLeadingInset - self.slotTrailingInset, fullSlide: fullSlide)
                    let swipe = LoomNavigationStage.swipePosition(delta: delta, width: width, activeX: activeRestX, previousX: previousStart, fullSlide: fullSlide)
                    activeContainer.setFrameOrigin(NSPoint(x: swipe.position, y: activeContainer.frame.minY))
                    previousContainer.setFrameOrigin(NSPoint(x: swipe.previous + previousInsetLeft, y: previousContainer.frame.minY))
                    activeContainer.layer?.opacity = swipe.opacity
                    return .deltaUpdated(available: swipe.position - activeRestX)

                case let .success(_, controller):
                    self.lock = false

                    controller.removeBackgroundCap()
                    self.controller.removeBackgroundCap()

                    let active = self.controller
                    let persistentSwipe = active.usesPersistentToolbar && controller.usesPersistentToolbar
                    guard !self.navigationIsCovered(in: window) else {
                        if persistentSwipe {
                            self.containerOf(active).backdropView.isHidden = false
                            self.containerOf(controller).backdropView.isHidden = false
                            active.setTransitionBackgroundHidden(false)
                            controller.setTransitionBackgroundHidden(false)
                            self.setPersistentTransitionBackdropActive(false)
                        }
                        window.abortSwiping()
                        return .failed
                    }
                    if (active as? NavigationBackBehavior)?.committedSwipeBackBypassesBackHandler == true {
                        self.invokeBack(forceAnimated: true, checkLock: false)
                    } else if persistentSwipe && self.stackCount > 2 {
                        self.performPersistentToolbarBack()
                    } else {
                        self.back(forceAnimated: true)
                    }
                    if self.controller === active {
                        if persistentSwipe {
                            let activeContainer = self.containerOf(active)
                            let previousContainer = self.containerOf(controller)
                            activeContainer.backdropView.isHidden = false
                            previousContainer.backdropView.isHidden = false
                            active.setTransitionBackgroundHidden(false)
                            controller.setTransitionBackgroundHidden(false)
                            activeContainer.layer?.opacity = 1
                            previousContainer.layer?.opacity = 1
                            self.setPersistentTransitionBackdropActive(false)
                        }
                        window.abortSwiping()
                    }
                    self.removeSwipeBackgroundViews()
                case let .failed(_, previous):
                    let animationStyle = previous.animationStyle
                    let settings = self.controller.stake

                    let keepLeft: CGFloat = self.frame.width == settings.keepLeft ? 0 : settings.keepLeft
                    let activeInsetLeft = self.controller.insets.left
                    let previousInsetLeft = previous.insets.left

                    let activeContainer = self.containerOf(self.controller)
                    let previousContainer = self.containerOf(previous)
                    let persistentSwipe = self.controller.usesPersistentToolbar && previous.usesPersistentToolbar

                    let scaledDuration = persistentSwipe ? 0.40 : self.scaledAnimationDuration(animationStyle.duration)
                    let curve: CAMediaTimingFunctionName = persistentSwipe ? .spring : animationStyle.function
                    self.moveNavigationView(activeContainer, to: keepLeft + activeInsetLeft, duration: scaledDuration, animated: animated, curve: curve)

                    let previousStart: CGFloat
                    if keepLeft > 0 {
                        previousStart = 0
                    } else if persistentSwipe {
                        let paneWidth = max(1, self.containerView.frame.width - self.slotLeadingInset - self.slotTrailingInset)
                        previousStart = -min(paneWidth, 680)
                    } else if self.controller.fullSlideAnimation {
                        previousStart = -(self.containerView.frame.width - slotLeadingInset - slotTrailingInset)
                    } else {
                        previousStart = -round((self.containerView.frame.width - slotLeadingInset - slotTrailingInset)/3.0)
                    }

                    self.fadeNavigationView(activeContainer, to: 1, duration: scaledDuration / 2, animated: animated, curve: .easeOut)
                    if persistentSwipe {
                        self.fadeNavigationView(previousContainer, to: 0, duration: scaledDuration * 0.8, animated: animated, curve: .easeOut)
                    }
                    self.moveNavigationView(previousContainer, to: previousStart + previousInsetLeft, duration: scaledDuration, animated: animated, curve: curve, completion: { [weak self, weak previous, weak previousContainer, weak activeContainer] completed in
                        if completed {
                            self?.removeSwipeBackgroundViews()
                        }
                        if persistentSwipe, completed {
                            activeContainer?.backdropView.isHidden = false
                            previousContainer?.backdropView.isHidden = false
                            self?.controller.setTransitionBackgroundHidden(false)
                            previous?.setTransitionBackgroundHidden(false)
                            self?.setPersistentTransitionBackdropActive(false)
                        }
                        if completed, keepLeft == 0 {
                            if let previous {
                                previousContainer?.layer?.opacity = 1
                                if self?.controller !== previous { previousContainer?.removeFromSuperview() }
                                previous.removeBackgroundCap()
                            }
                            self?.controller.removeBackgroundCap()
                        }
                    })
                    self.lock = false
                }
            default:
                break
            }

            return .nothing
        }, with: self.containerView, identifier: "\(self.description)", prefersEasySwipe: { [weak self] in
            guard let self, let previous = self.previousController else { return false }
            return self.controller.usesPersistentToolbar && previous.usesPersistentToolbar
        })
        
        if controller.redirectUserInterfaceCalls {
            controller.viewDidAppear(animated)
        }
    }

    private func invokeEmbeddedBack(_ result: KeyHandlerResult) -> KeyHandlerResult {
        guard result == .rejected, stackCount > 1 else { return result }
        back()
        return .invoked
    }

    open override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        self.window?.removeAllHandlers(for: self)
        if controller.redirectUserInterfaceCalls {
            controller.viewWillDisappear(animated)
        }
    }
    
    open override func scrollup(force: Bool = false) {
        super.scrollup()
        if controller.redirectUserInterfaceCalls {
            controller.scrollup()
        }
    }
    
    open override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if controller.redirectUserInterfaceCalls {
            controller.viewDidDisappear(animated)
        }
    }
    
    open override func focusSearch(animated: Bool, text: String? = nil) {
        super.focusSearch(animated: animated)
        if controller.redirectUserInterfaceCalls {
            controller.focusSearch(animated: animated, text: text)
        }
    }
}
