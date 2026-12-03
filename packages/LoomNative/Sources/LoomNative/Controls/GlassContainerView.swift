import Cocoa

public final class GlassContainerView: FlippableView {
    final class GhostPress {
        weak var effect: NSView?
        var layers: [CALayer] = []
        var layer: CALayer? { layers.first }
        var transform: CATransform3D?
        var retry: DispatchWorkItem?
        var retriesLeft = 3
        var revision = 0

        func cancelRetry() {
            retry?.cancel()
            retry = nil
            revision += 1
        }
    }

    public let glassContainer: NSView & GlassEffectContainer
    public let glassContent: GlassContentView
    private(set) public var ghosts: [LiquidGlassView] = []
    private(set) var ghostPresses: [ObjectIdentifier: GhostPress] = [:]
    private var pressWindowObserver: NSObjectProtocol?
    private let mergesGhosts: Bool
    private var validLayout: NSSize?
    private var deferredUnflippedLayout: NSSize?
    private var deferredUnflippedLayoutToken: UInt = 0

    public init(frame frameRect: NSRect, flipped: Bool = true, spacing: CGFloat = 5) {
        let container = makeGlassEffectContainer(frame: frameRect, flipped: flipped, spacing: spacing)
        container.wantsLayer = true
        container.layer?.masksToBounds = false

        let content = GlassContentView(frame: NSRect(origin: .zero, size: frameRect.size))
        content.layer?.masksToBounds = false
        container.contentView = content

        self.glassContainer = container
        self.glassContent = content
        self.mergesGhosts = !(container is LegacyGlassEffectContainerView)

        super.init(frame: frameRect)

        self.flip = flipped
        content.flip = flipped

        self.layer?.masksToBounds = false
        addSubview(container)
    }

    public required convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    public required init(frame frameRect: NSRect) { fatalError("use init(frame:flipped:spacing:)") }

    deinit {
        clearGhostPresses()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            clearGhostPresses()
        } else if !ghostPresses.isEmpty {
            observePressWindow()
        }
    }

    public func addGhost(_ ghost: LiquidGlassView) {
        ghosts.append(ghost)
        glassContent.addSubview(ghost)
        if mergesGhosts {
            ghost.effectView.removeFromSuperview()
            glassContent.addSubview(ghost.effectView)
            ghost.effectView.frame = ghost.frame
        }
        ghost.validGhostFrame = nil
    }

    public func removeGhost(_ ghost: LiquidGlassView) {
        clearGhostPress(ObjectIdentifier(ghost))
        if glassContainer.spacing > 0 { removeGhostPlacementAnimations(ghost) }
        ghosts.removeAll { $0 === ghost }
        if mergesGhosts {
            ghost.effectView.removeFromSuperview()
        }
        ghost.removeFromSuperview()
        ghost.validGhostFrame = nil
    }

    public func setGhostOrder(_ ordered: [LiquidGlassView]) -> Bool {
        guard !ghosts.elementsEqual(ordered, by: { $0 === $1 }) else { return true }
        var remaining = Set(ghosts.map(ObjectIdentifier.init))
        guard ordered.allSatisfy({ remaining.remove(ObjectIdentifier($0)) != nil }), remaining.isEmpty else { return false }
        ghosts = ordered
        let views = ordered.flatMap { ghost -> [NSView] in
            if mergesGhosts, let effect = ghost.effectView, effect.superview === glassContent { return [ghost, effect] }
            return [ghost]
        }
        let members = Set(views.map(ObjectIdentifier.init))
        var arranged = views.makeIterator()
        glassContent.subviews = glassContent.subviews.map { view in
            members.contains(ObjectIdentifier(view)) ? (arranged.next() ?? view) : view
        }
        return true
    }

    public func setGhostFrame(_ ghost: LiquidGlassView, frame: NSRect, transition: ContainedViewLayoutTransition) {
        if ghost.validGhostFrame == frame {
            ghost.updateCornerRadius(size: frame.size)
            return
        }
        ghost.validGhostFrame = frame
        ghost.updateCornerRadius(size: frame.size)
        if mergesGhosts {
            switch transition {
            case .immediate:
                ghost.frame = frame
                ghost.effectView.frame = frame
            case let .animated(duration, curve):
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = duration
                    if curve.timingFunction == .spring {
                        context.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 1.0 + 0.4 / 3.0, 1.0, 1.0)
                    } else {
                        context.timingFunction = CAMediaTimingFunction(name: curve.timingFunction)
                    }
                    context.allowsImplicitAnimation = true
                    ghost.setAnimatorFrame(frame)
                    ghost.effectView.animator().frame = frame
                })
            }
        } else {
            transition.updateFrame(view: ghost, frame: frame)
            ghost.updateLayout(size: frame.size, transition: transition)
        }
        if !transition.isAnimated {
            ghost.updateLayout(size: frame.size, transition: .immediate)
        }
    }

    public func setGhostFrame(_ ghost: LiquidGlassView, frame: NSRect, duration: Double, timingFunction: CAMediaTimingFunction?) {
        defer { refreshGhostPress(ghost) }
        guard glassContainer.spacing > 0 else {
            setGhostFrame(ghost, frame: frame, transition: .immediate)
            return
        }
        guard ghost.validGhostFrame != frame else {
            ghost.updateCornerRadius(size: frame.size)
            return
        }
        guard duration.isFinite, duration > 0, let timingFunction else {
            _ = removeGhostPlacementAnimations(ghost)
            setGhostFrame(ghost, frame: frame, transition: .immediate)
            return
        }
        let effect = ghost.effectView!
        let visibleFrame: CGRect?
        if mergesGhosts, let effectLayer = effect.layer, let presentation = effectLayer.presentation() {
            if ghostPresses[ObjectIdentifier(ghost)]?.layer === effectLayer {
                let size = presentation.bounds.size
                visibleFrame = CGRect(x: presentation.position.x - presentation.anchorPoint.x * size.width,
                                      y: presentation.position.y - presentation.anchorPoint.y * size.height,
                                      width: size.width, height: size.height)
            } else {
                visibleFrame = presentation.frame
            }
        } else {
            visibleFrame = ghost.layer?.presentation()?.frame
        }
        let removedGeometry = removeGhostPlacementAnimations(ghost)
        CATransaction.begin()
        defer { CATransaction.commit() }
        if removedGeometry, let visibleFrame {
            CATransaction.setDisableActions(true)
            if mergesGhosts {
                ghost.frame = visibleFrame
                effect.frame = visibleFrame
            } else {
                setGhostFrame(ghost, frame: visibleFrame, transition: .immediate)
            }
        }
        CATransaction.setDisableActions(false)
        guard mergesGhosts else {
            let transition = ContainedViewLayoutTransition.animated(duration: 0.22, curve: .easeOut)
            ghost.validGhostFrame = frame
            ghost.updateLayout(size: frame.size, transition: transition)
            transition.updateFrame(view: ghost, frame: frame)
            return
        }
        ghost.validGhostFrame = frame
        ghost.updateCornerRadius(size: frame.size)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = timingFunction
            context.allowsImplicitAnimation = true
            ghost.setAnimatorFrame(frame)
            effect.animator().frame = frame
        }
    }

    public func setGhostTransform(_ ghost: LiquidGlassView, transform: CATransform3D, spring: GlassTouchEffect.SpringParameters?) {
        guard ghosts.contains(where: { $0 === ghost }) else { return }
        let id = ObjectIdentifier(ghost)
        if CATransform3DIsIdentity(transform) {
            guard let press = ghostPresses[id] else { return }
            guard let spring, !press.layers.isEmpty, let root = layer,
                  press.effect === ghost.effectView, press.layers.allSatisfy({ Self.containsPressLayer($0, in: root) }) else {
                clearGhostPress(id)
                return
            }
            press.cancelRetry()
            press.transform = nil
            let revision = press.revision
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            CATransaction.setCompletionBlock { [weak self, weak press] in
                guard let self, let press, self.ghostPresses[id] === press, press.revision == revision else { return }
                self.clearGhostPress(id)
            }
            for pressedLayer in press.layers {
                GlassTouchEffect.applyCenterComposedTransform(transform, to: pressedLayer, animated: true, spring: spring)
            }
            CATransaction.commit()
            return
        }
        let press = ghostPresses[id] ?? GhostPress()
        let wasReleased = press.transform == nil
        press.transform = transform
        ghostPresses[id] = press
        observePressWindow()
        if wasReleased {
            press.cancelRetry()
            press.retriesLeft = 3
        }
        applyGhostPress(press, to: ghost, spring: spring, rematch: wasReleased)
    }

    private func applyGhostPress(_ press: GhostPress, to ghost: LiquidGlassView, spring: GlassTouchEffect.SpringParameters?, rematch: Bool) {
        guard let transform = press.transform, let effect = ghost.effectView else { return }
        if press.effect !== effect {
            resetGhostPressLayers(press.layers)
            press.layers = []
            press.effect = effect
        }
        guard let frame = ghost.validGhostFrame, !frame.isEmpty else { return }
        let previous = press.layers
        let cached = rematch ? [] : previous
        let layers: [CALayer]
        var target = transform
        if #available(macOS 26.0, *), effect is NSGlassEffectView {
            layers = nativeGhostPressLayers(ghost, effect: effect, cached: cached)
        } else {
            layers = effect.layer.map { [$0] } ?? []
            if isFlipped != effect.isFlipped { target.m42 = -target.m42 }
        }
        resetGhostPressLayers(previous.filter { old in !layers.contains { $0 === old } })
        press.layers = layers
        guard !layers.isEmpty else {
            scheduleGhostPressRetry(press, ghost: ghost)
            return
        }
        press.cancelRetry()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in layers {
            GlassTouchEffect.applyCenterComposedTransform(target, to: layer, animated: spring != nil, spring: spring)
        }
        CATransaction.commit()
    }

    @available(macOS 26.0, *)
    private func nativeGhostPressLayers(_ ghost: LiquidGlassView, effect: NSView, cached: [CALayer]) -> [CALayer] {
        guard let root = layer, let effectLayer = effect.layer else { return [] }
        let frame = effectLayer.convert(effectLayer.bounds, to: root)
        guard frame.width > 0, frame.height > 0 else { return [] }
        for other in ghosts where other !== ghost {
            guard let peer = other.effectView, peer is NSGlassEffectView, let peerLayer = peer.layer else { continue }
            let peerFrame = peerLayer.convert(peerLayer.bounds, to: root)
            if GlassTouchEffect.matchesSDFFrame(peerFrame, frame) { return [] }
        }
        if !cached.isEmpty, cached.allSatisfy({ Self.containsPressLayer($0, in: root) }) { return cached }
        let matches = GlassTouchEffect.collectSDFElementLayers(in: root, matchingWindowFrame: frame, rootLayer: root)
        let id = ObjectIdentifier(ghost)
        guard !ghostPresses.contains(where: { $0.key != id && $0.value.layers.contains { taken in matches.contains { $0 === taken } } }) else { return [] }
        return matches
    }

    private static func containsPressLayer(_ layer: CALayer, in root: CALayer) -> Bool {
        var current = layer.superlayer
        while let parent = current {
            if parent === root { return true }
            current = parent.superlayer
        }
        return false
    }

    private func refreshGhostPress(_ ghost: LiquidGlassView) {
        let id = ObjectIdentifier(ghost)
        guard let press = ghostPresses[id] else { return }
        if press.transform == nil {
            if press.effect !== ghost.effectView { clearGhostPress(id) }
            return
        }
        if !press.layers.isEmpty, let root = layer, press.effect === ghost.effectView,
           press.layers.allSatisfy({ Self.containsPressLayer($0, in: root) }) { return }
        applyGhostPress(press, to: ghost, spring: nil, rematch: true)
    }

    private func scheduleGhostPressRetry(_ press: GhostPress, ghost: LiquidGlassView) {
        guard press.retry == nil, press.retriesLeft > 0, let frame = ghost.validGhostFrame, !frame.isEmpty else { return }
        press.retriesLeft -= 1
        let id = ObjectIdentifier(ghost)
        let revision = press.revision
        let work = DispatchWorkItem { [weak self, weak ghost, weak press] in
            guard let self, let ghost, let press, self.ghostPresses[id] === press, press.revision == revision else { return }
            press.cancelRetry()
            self.applyGhostPress(press, to: ghost, spring: nil, rematch: true)
        }
        press.retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60, execute: work)
    }

    private func resetGhostPressLayers(_ layers: [CALayer]) {
        guard !layers.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in layers {
            GlassTouchEffect.applyCenterComposedTransform(CATransform3DIdentity, to: layer, animated: false, spring: nil)
        }
        CATransaction.commit()
    }

    private func clearGhostPress(_ id: ObjectIdentifier) {
        guard let press = ghostPresses.removeValue(forKey: id) else { return }
        press.cancelRetry()
        resetGhostPressLayers(press.layers)
        if ghostPresses.isEmpty, let observer = pressWindowObserver {
            NotificationCenter.default.removeObserver(observer)
            pressWindowObserver = nil
        }
    }

    private func clearGhostPresses() {
        for id in Array(ghostPresses.keys) { clearGhostPress(id) }
    }

    private func observePressWindow() {
        guard pressWindowObserver == nil, let window else { return }
        pressWindowObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { [weak self] _ in
            self?.clearGhostPresses()
        }
    }

    @discardableResult
    private func removeGhostPlacementAnimations(_ ghost: LiquidGlassView) -> Bool {
        var removed = false
        let views: [NSView] = [ghost] + (mergesGhosts ? [ghost.effectView] : ghost.subviews)
        for view in views {
            guard let layer = view.layer else { continue }
            for key in layer.animationKeys() ?? [] {
                let path = (layer.animation(forKey: key) as? CAPropertyAnimation)?.keyPath ?? key
                guard path == "position" || path.hasPrefix("position.") ||
                      path == "bounds" || path.hasPrefix("bounds.") else { continue }
                layer.removeAnimation(forKey: key)
                removed = true
            }
        }
        return removed
    }

    private func applyHostLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        let rect = NSRect(origin: .zero, size: size)
        let containerTransition: ContainedViewLayoutTransition = self.flip ? transition : .immediate
        containerTransition.updateFrame(view: self, frame: NSRect(origin: frame.origin, size: size))
        containerTransition.updateFrame(view: glassContainer, frame: rect)
        containerTransition.updateFrame(view: glassContent, frame: rect)
    }

    public func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        if size == validLayout { return }
        validLayout = size

        let hasOverflowingGlass = ghosts.contains { $0.frame.maxY > size.height }
        guard mergesGhosts, transition.isAnimated, !self.flip || hasOverflowingGlass else {
            deferredUnflippedLayout = nil
            deferredUnflippedLayoutToken &+= 1
            applyHostLayout(size: size, transition: transition)
            return
        }

        let retainedHeight = max(frame.height, glassContainer.frame.height, glassContent.frame.height)
        guard size.height < retainedHeight else {
            deferredUnflippedLayout = nil
            deferredUnflippedLayoutToken &+= 1
            applyHostLayout(size: size, transition: .immediate)
            return
        }

        let retainedSize = NSSize(width: size.width, height: retainedHeight)
        applyHostLayout(size: retainedSize, transition: .immediate)

        deferredUnflippedLayout = size
        deferredUnflippedLayoutToken &+= 1
        let token = deferredUnflippedLayoutToken
        let duration = transition.duration
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self else { return }
            guard self.deferredUnflippedLayoutToken == token,
                  let deferredSize = self.deferredUnflippedLayout else {
                return
            }
            self.deferredUnflippedLayout = nil
            self.applyHostLayout(size: deferredSize, transition: .immediate)
        }
    }
}
