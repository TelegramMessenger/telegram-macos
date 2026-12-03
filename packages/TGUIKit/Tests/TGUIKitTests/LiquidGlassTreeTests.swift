import XCTest
import AppKit
@testable import TGUIKit
@testable import LoomNative

final class LiquidGlassTreeTests: XCTestCase {
    private final class PlacementTestLayer: CALayer {
        var displayed: PlacementTestLayer?

        override func presentation() -> Self? { displayed as? Self }
    }

    private final class PlacementTestGlass: LiquidGlassView {
        override func makeBackingLayer() -> CALayer { PlacementTestLayer() }
    }

    private final class RecordingGlass: LiquidGlassView {
        var layouts: [(NSSize, ContainedViewLayoutTransition)] = []

        override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
            layouts.append((size, transition))
            super.updateLayout(size: size, transition: transition)
        }
    }

    private final class RecordingEffect: NSView {
        var animatorCalls = 0

        override func makeBackingLayer() -> CALayer { PlacementTestLayer() }

        override func animator() -> Self {
            animatorCalls += 1
            return super.animator()
        }
    }

    @available(macOS 26.0, *)
    private final class RecordingSDKGlassEffect: NSGlassEffectView {
        var animatorDuration: Double?

        override func animator() -> Self {
            animatorDuration = NSAnimationContext.current.duration
            return super.animator()
        }
    }

    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
    }

    override func tearDown() {
        System.liquidGlass = false
        super.tearDown()
    }

    private func modes() -> [Bool] {
        return System.liquidGlassAvailable ? [false, true] : [false]
    }

    func testGlassHostsItsEffectViewDirectly() {
        for liquidGlass in modes() {
            System.liquidGlass = liquidGlass
            let glass = LiquidGlassView(frame: NSMakeRect(0, 0, 40, 40), cornerRadius: 20)
            XCTAssertEqual(glass.subviews.count, 1, "liquidGlass \(liquidGlass)")
            XCTAssertTrue(glass.subviews.first === glass.effectView)
            XCTAssertNil(glass.appearanceContainer.superview)
            glass.setFrameSize(NSMakeSize(60, 40))
            glass.layout()
            XCTAssertEqual(glass.effectView.frame, NSMakeRect(0, 0, 60, 40))
        }
    }

    func testRebuiltEffectViewStaysBelowContent() {
        for liquidGlass in modes() {
            System.liquidGlass = liquidGlass
            let glass = LiquidGlassView(frame: NSMakeRect(0, 0, 40, 40), cornerRadius: 20, forceAppearance: .forceLight)
            let content = View(frame: NSMakeRect(4, 4, 32, 32))
            glass.addSubview(content)
            let previous = glass.effectView
            glass.forceAppearance = .forceDark
            XCTAssertFalse(previous === glass.effectView, "liquidGlass \(liquidGlass)")
            XCTAssertTrue(glass.subviews.first === glass.effectView, "liquidGlass \(liquidGlass)")
            XCTAssertTrue(glass.subviews.last === content, "liquidGlass \(liquidGlass)")
        }
    }

    func testGhostAddsOnlyItsEffectViewAsSibling() throws {
        guard System.liquidGlassAvailable else {
            throw XCTSkip("liquid glass is not available")
        }
        System.liquidGlass = true
        let container = GlassContainerView(frame: NSMakeRect(0, 0, 200, 40), flipped: true, spacing: 5)
        let glass = LiquidGlassView(frame: NSMakeRect(0, 0, 40, 40), cornerRadius: 20)
        container.addGhost(glass)
        XCTAssertEqual(container.glassContent.subviews.count, 2)
        XCTAssertTrue(container.glassContent.subviews.contains { $0 === glass })
        XCTAssertTrue(container.glassContent.subviews.contains { $0 === glass.effectView })
        XCTAssertNil(glass.appearanceContainer.superview)
        container.setGhostFrame(glass, frame: NSMakeRect(10, 0, 40, 40), transition: .immediate)
        XCTAssertEqual(glass.effectView.frame, NSMakeRect(10, 0, 40, 40))
        container.removeGhost(glass)
        XCTAssertNil(glass.effectView.superview)
        XCTAssertNil(glass.superview)
    }

    func testGhostOrderKeepsEffectsWithTheirGhostsAndPreservesOtherSubviews() {
        for liquidGlass in modes() {
            System.liquidGlass = liquidGlass
            let container = GlassContainerView(frame: NSMakeRect(0, 0, 200, 40), flipped: true, spacing: 5)
            let first = LiquidGlassView(frame: .zero, cornerRadius: 20)
            let middle = LiquidGlassView(frame: .zero, cornerRadius: 20)
            let last = LiquidGlassView(frame: .zero, cornerRadius: 20)
            let marker = View(frame: .zero)
            container.addGhost(first)
            container.glassContent.addSubview(marker)
            container.addGhost(middle)
            container.addGhost(last)
            container.removeGhost(middle)
            XCTAssertTrue(container.setGhostOrder([last, first]))
            let expected: [NSView] = liquidGlass ? [last, last.effectView, marker, first, first.effectView] : [last, marker, first]
            XCTAssertTrue(container.ghosts.elementsEqual([last, first], by: { $0 === $1 }))
            XCTAssertTrue(container.glassContent.subviews.elementsEqual(expected, by: { $0 === $1 }))
            XCTAssertNil(middle.superview)
            XCTAssertFalse(middle.effectView.superview === container.glassContent)
            XCTAssertTrue(container.setGhostOrder([last, first]))
            XCTAssertFalse(container.setGhostOrder([first, first]))
            XCTAssertTrue(container.ghosts.elementsEqual([last, first], by: { $0 === $1 }))
            XCTAssertTrue(container.glassContent.subviews.elementsEqual(expected, by: { $0 === $1 }))
        }
    }

    private func placementWindow(merging: Bool, glass: LiquidGlassView) -> (GlassContainerView, NSWindow) {
        let frame = NSMakeRect(0, 0, 300, 100)
        let container = GlassContainerView(frame: frame, spacing: 5)
        XCTAssertEqual(merging, !(container.glassContainer is LegacyGlassEffectContainerView))
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = container
        container.addGhost(glass)
        container.setGhostFrame(glass, frame: NSMakeRect(10, 10, 40, 40), duration: 0, timingFunction: nil)
        window.orderFront(nil)
        window.displayIfNeeded()
        CATransaction.flush()
        return (container, window)
    }

    private func installEffect(_ effect: NSView, in glass: LiquidGlassView) {
        effect.wantsLayer = true
        glass.effectView.removeFromSuperview()
        glass.effectView = effect
    }

    private func placeWithActionsDisabled(
        _ glass: LiquidGlassView, in container: GlassContainerView, frame: NSRect, duration: Double,
        timing: CAMediaTimingFunction
    ) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.setGhostFrame(glass, frame: frame, duration: duration, timingFunction: timing)
        XCTAssertTrue(CATransaction.disableActions())
        CATransaction.commit()
    }

    @discardableResult
    private func assertPlacementAnimation(
        _ key: String, on layer: CALayer?, duration: Double, timing: CAMediaTimingFunction
    ) throws -> CABasicAnimation {
        let animation = try XCTUnwrap(layer?.animation(forKey: key) as? CABasicAnimation, key)
        XCTAssertEqual(animation.keyPath, key)
        XCTAssertEqual(animation.duration, duration, accuracy: 0.0001)
        let function = try XCTUnwrap(animation.timingFunction)
        for index in 1...2 {
            var actual = [Float](repeating: 0, count: 2)
            var expected = actual
            function.getControlPoint(at: index, values: &actual)
            timing.getControlPoint(at: index, values: &expected)
            XCTAssertEqual(actual[0], expected[0], accuracy: 0.0001)
            XCTAssertEqual(actual[1], expected[1], accuracy: 0.0001)
        }
        return animation
    }

    func testMergingPlacementInstallsThePassedCurveInsideDisabledActions() throws {
        guard System.liquidGlassAvailable else { throw XCTSkip("liquid glass is not available") }
        System.liquidGlass = true
        let glass = RecordingGlass(frame: .zero, cornerRadius: 20, customTint: .white)
        let effect = RecordingEffect()
        installEffect(effect, in: glass)
        let (container, window) = placementWindow(merging: true, glass: glass)
        defer { window.close() }
        container.layer?.speed = 0
        glass.layouts.removeAll()

        let end = NSMakeRect(30, 15, 120, 50)
        let timing = CAMediaTimingFunction(controlPoints: 0.35, 1.35, 0.5, 1)
        placeWithActionsDisabled(glass, in: container, frame: end, duration: 0.5, timing: timing)
        XCTAssertEqual(effect.animatorCalls, 1)
        XCTAssertTrue(glass.layouts.isEmpty)
        for layer in [glass.layer, glass.effectView.layer] {
            try assertPlacementAnimation("position", on: layer, duration: 0.5, timing: timing)
            try assertPlacementAnimation("bounds", on: layer, duration: 0.5, timing: timing)
        }
        XCTAssertEqual(glass.validGhostFrame, end)
    }

    func testMergingPlacementCallsTheSDKGlassAnimatorInsideDisabledActions() throws {
        guard System.liquidGlassAvailable, #available(macOS 26.0, *) else {
            throw XCTSkip("liquid glass is not available")
        }
        System.liquidGlass = true
        let glass = LiquidGlassView(frame: .zero, cornerRadius: 20)
        let effect = RecordingSDKGlassEffect()
        installEffect(effect, in: glass)
        let (container, window) = placementWindow(merging: true, glass: glass)
        defer { window.close() }

        placeWithActionsDisabled(glass, in: container, frame: NSMakeRect(30, 15, 120, 50), duration: 0.5,
                                 timing: CAMediaTimingFunction(name: .easeOut))
        XCTAssertEqual(effect.animatorDuration, 0.5)
    }

    func testFallbackPlacementAnimatesTheFirstLayoutInsideDisabledActions() throws {
        System.liquidGlass = false
        let glass = RecordingGlass(frame: .zero, cornerRadius: 20, customTint: .white)
        let (container, window) = placementWindow(merging: false, glass: glass)
        defer { window.close() }
        container.layer?.speed = 0
        glass.layouts.removeAll()

        let end = NSMakeRect(30, 15, 120, 50)
        let timing = CAMediaTimingFunction(controlPoints: 0.35, 1.35, 0.5, 1)
        placeWithActionsDisabled(glass, in: container, frame: end, duration: 0.5, timing: timing)
        let firstResize = try XCTUnwrap(glass.layouts.first { $0.0 == end.size })
        guard case let .animated(duration, curve) = firstResize.1 else {
            return XCTFail("The first resize must animate")
        }
        XCTAssertEqual(duration, 0.22)
        XCTAssertEqual(curve.timingFunction, .easeOut)
        let effectAnimation = try assertPlacementAnimation("bounds", on: glass.effectView.layer, duration: 0.22,
                                                           timing: CAMediaTimingFunction(name: .easeOut))
        XCTAssertEqual((effectAnimation.fromValue as? NSValue)?.rectValue.size, NSSize(width: 40, height: 40))
        XCTAssertEqual(glass.effectView.frame.size, end.size)
        XCTAssertEqual(glass.validGhostFrame, end)
        let count = glass.layouts.count
        placeWithActionsDisabled(glass, in: container, frame: end, duration: 0.5, timing: timing)
        XCTAssertEqual(glass.layouts.count, count)
        container.removeGhost(glass)
        XCTAssertNil(glass.effectView.layer?.animation(forKey: "bounds"))
    }

    func testMergingInterruptionRestartsAtTheDisplayedFrame() throws {
        guard System.liquidGlassAvailable else { throw XCTSkip("liquid glass is not available") }
        try assertInterruptedPlacement(merging: true)
    }

    func testFallbackInterruptionRestartsAtTheDisplayedFrame() throws {
        try assertInterruptedPlacement(merging: false)
    }

    private func assertInterruptedPlacement(merging: Bool) throws {
        System.liquidGlass = merging
        let glass = PlacementTestGlass(frame: .zero, cornerRadius: 20)
        if merging { installEffect(RecordingEffect(), in: glass) }
        let (container, window) = placementWindow(merging: merging, glass: glass)
        defer { window.close() }
        container.layer?.speed = 0
        let wrapper = try XCTUnwrap(glass.layer as? PlacementTestLayer)
        let effect = try XCTUnwrap(glass.effectView.layer)
        let timing = CAMediaTimingFunction(name: .linear)
        let first = NSMakeRect(20, 10, 140, 50)
        placeWithActionsDisabled(glass, in: container, frame: first, duration: 1, timing: timing)

        let displayed = PlacementTestLayer()
        let visible = NSMakeRect(15, 10, 90, 45)
        displayed.frame = visible
        wrapper.displayed = displayed

        let second = NSMakeRect(30, 15, 200, 60)
        placeWithActionsDisabled(glass, in: container, frame: second, duration: 0.5, timing: timing)
        let secondTiming = merging ? timing : CAMediaTimingFunction(name: .easeOut)
        let animation = try assertPlacementAnimation("bounds", on: effect, duration: merging ? 0.5 : 0.22,
                                                     timing: secondTiming)
        let from = try XCTUnwrap(animation.fromValue as? NSValue).rectValue
        XCTAssertEqual(from.width, visible.width, accuracy: 1)
        XCTAssertEqual(glass.validGhostFrame, second)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.removeGhost(glass)
        CATransaction.commit()
        for layer in [wrapper, effect] {
            XCTAssertNil(layer.animation(forKey: "position"))
            XCTAssertNil(layer.animation(forKey: "bounds"))
        }
    }

    private let pressFrame = NSMakeRect(20, 20, 80, 40)

    private func pressContainer(x: CGFloat = 0, flipped: Bool = true, ghosts count: Int = 1) -> (GlassContainerView, [LiquidGlassView]) {
        let container = GlassContainerView(frame: NSMakeRect(x, 0, 160, 100), flipped: flipped, spacing: 5)
        let ghosts = (0..<count).map { _ in LiquidGlassView(frame: .zero, cornerRadius: 20) }
        for ghost in ghosts {
            container.addGhost(ghost)
            container.setGhostFrame(ghost, frame: pressFrame, duration: 0, timingFunction: nil)
        }
        return (container, ghosts)
    }

    private func pressWindow(_ containers: [GlassContainerView]) -> (NSWindow, NSView) {
        let frame = NSMakeRect(0, 0, 400, 120)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = NSView(frame: frame)
        content.wantsLayer = true
        window.contentView = content
        for container in containers { content.addSubview(container) }
        window.orderFront(nil)
        window.displayIfNeeded()
        CATransaction.flush()
        return (window, content)
    }

    private func effectFrame(_ container: GlassContainerView, _ ghost: LiquidGlassView) throws -> NSRect {
        let root = try XCTUnwrap(container.layer)
        let effect = try XCTUnwrap(ghost.effectView.layer)
        return effect.convert(effect.bounds, to: root)
    }

    private func nativeElementLayers(_ container: GlassContainerView, _ ghost: LiquidGlassView, count: Int = 1) throws -> (layers: [CALayer], inserted: Bool) {
        let root = try XCTUnwrap(container.layer)
        let frame = try effectFrame(container, ghost)
        let real = GlassTouchEffect.collectSDFElementLayers(in: root, matchingWindowFrame: frame, rootLayer: root)
        if real.count == count || (count > 1 && !real.isEmpty) { return (real, false) }
        guard real.isEmpty else { throw XCTSkip("\(real.count) native element layers match \(count) ghosts") }
        guard let type = NSClassFromString("CASDFElementLayer") as? CALayer.Type else {
            throw XCTSkip("CASDFElementLayer is unavailable")
        }
        let layers = (0..<count).map { _ -> CALayer in
            let layer = type.init()
            layer.frame = frame
            root.addSublayer(layer)
            return layer
        }
        return (layers, true)
    }

    private func centered(_ transform: CATransform3D, _ layer: CALayer) -> CATransform3D {
        let cx = layer.bounds.midX, cy = layer.bounds.midY
        var composed = CATransform3DMakeTranslation(-cx, -cy, 0)
        composed = CATransform3DConcat(composed, transform)
        return CATransform3DConcat(composed, CATransform3DMakeTranslation(cx, cy, 0))
    }

    private func assertSpring(_ layer: CALayer, _ expected: GlassTouchEffect.SpringParameters, file: StaticString = #filePath, line: UInt = #line) throws {
        let spring = try XCTUnwrap(layer.animation(forKey: "transform") as? CASpringAnimation, file: file, line: line)
        XCTAssertEqual(spring.mass, expected.mass, accuracy: 0.0001, file: file, line: line)
        XCTAssertEqual(spring.stiffness, expected.stiffness, accuracy: 0.0001, file: file, line: line)
        XCTAssertEqual(spring.damping, expected.damping, accuracy: 0.0001, file: file, line: line)
        XCTAssertFalse(spring.isRemovedOnCompletion, file: file, line: line)
        XCTAssertEqual(spring.fillMode, .both, file: file, line: line)
    }

    private func assertUntouched(_ layer: CALayer, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(CATransform3DIsIdentity(layer.transform), file: file, line: line)
        XCTAssertNil(layer.animation(forKey: "transform"), file: file, line: line)
    }

    private func assertNoPlacementAnimations(_ ghost: LiquidGlassView, file: StaticString = #filePath, line: UInt = #line) {
        for layer in [ghost.layer, ghost.effectView.layer].compactMap({ $0 }) {
            for key in layer.animationKeys() ?? [] {
                let path = (layer.animation(forKey: key) as? CAPropertyAnimation)?.keyPath ?? key
                XCTAssertFalse(path.hasPrefix("position") || path.hasPrefix("bounds"), key, file: file, line: line)
            }
        }
    }

    private var liftOn: GlassTouchEffect.SpringParameters { GlassTouchEffect.Parameters().liftOn }
    private var liftOff: GlassTouchEffect.SpringParameters { GlassTouchEffect.Parameters().liftOff }

    private var stretch: CATransform3D {
        var transform = CATransform3DMakeScale(1.12, 0.94, 1)
        transform.m41 = 6
        transform.m42 = -3
        return transform
    }

    func testNativePressTransformsOnlyTheContainersMatchedElementLayer() throws {
        guard System.liquidGlassAvailable, #available(macOS 26.0, *) else { throw XCTSkip("liquid glass is not available") }
        System.liquidGlass = true
        let (a, ghostsA) = pressContainer(x: 0)
        let (b, ghostsB) = pressContainer(x: 200)
        let ghostA = ghostsA[0], ghostB = ghostsB[0]
        let (window, content) = pressWindow([a, b])
        defer { window.close() }
        XCTAssertTrue(ghostA.effectView is NSGlassEffectView)
        let (matchedA, insertedA) = try nativeElementLayers(a, ghostA)
        let (matchedB, insertedB) = try nativeElementLayers(b, ghostB)
        XCTAssertEqual(insertedA, insertedB)
        print("LiquidGlassTreeTests native press variant \(insertedA ? "B (inserted CASDFElementLayer)" : "A (native CASDFElementLayer)")")
        let layerA = matchedA[0], layerB = matchedB[0]
        let id = ObjectIdentifier(ghostA)
        let press = CATransform3DMakeScale(1.1, 1.1, 1)

        a.setGhostTransform(ghostA, transform: press, spring: liftOn)
        XCTAssertTrue(CATransform3DEqualToTransform(layerA.transform, centered(press, layerA)))
        try assertSpring(layerA, liftOn)
        assertUntouched(layerB)
        XCTAssertTrue(a.ghostPresses[id]?.layer === layerA)
        XCTAssertTrue(b.ghostPresses.isEmpty)

        a.setGhostTransform(ghostA, transform: stretch, spring: nil)
        XCTAssertTrue(a.ghostPresses[id]?.layer === layerA)
        XCTAssertTrue(CATransform3DEqualToTransform(layerA.transform, centered(stretch, layerA)))
        XCTAssertNil(layerA.animation(forKey: "transform"))
        assertUntouched(layerB)

        a.setGhostTransform(ghostA, transform: CATransform3DIdentity, spring: liftOff)
        XCTAssertTrue(CATransform3DIsIdentity(layerA.transform))
        try assertSpring(layerA, liftOff)
        let releasing = try XCTUnwrap(a.ghostPresses[id])
        XCTAssertNil(releasing.transform)
        XCTAssertTrue(releasing.layer === layerA)

        a.setGhostTransform(ghostA, transform: press, spring: liftOn)
        XCTAssertTrue(a.ghostPresses[id] === releasing)
        XCTAssertTrue(releasing.layer === layerA)
        XCTAssertTrue(CATransform3DEqualToTransform(layerA.transform, centered(press, layerA)))
        try assertSpring(layerA, liftOn)

        a.setGhostTransform(ghostA, transform: CATransform3DIdentity, spring: nil)
        XCTAssertNil(a.ghostPresses[id])
        assertUntouched(layerA)

        a.setGhostTransform(ghostA, transform: press, spring: liftOn)
        XCTAssertTrue(a.ghostPresses[id]?.layer === layerA)
        a.removeGhost(ghostA)
        XCTAssertTrue(a.ghostPresses.isEmpty)
        assertUntouched(layerA)
        assertUntouched(layerB)

        let offset = CALayer()
        offset.frame = NSMakeRect(30, 20, 400, 120)
        let hostLayer = try XCTUnwrap(content.layer)
        let containerLayer = try XCTUnwrap(b.layer)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hostLayer.addSublayer(offset)
        offset.addSublayer(containerLayer)
        CATransaction.commit()
        window.displayIfNeeded()
        CATransaction.flush()
        let (moved, _) = try nativeElementLayers(b, ghostB)
        b.setGhostTransform(ghostB, transform: press, spring: liftOn)
        XCTAssertTrue(b.ghostPresses[ObjectIdentifier(ghostB)]?.layer === moved[0])
        XCTAssertTrue(CATransform3DEqualToTransform(moved[0].transform, centered(press, moved[0])))
        b.setGhostTransform(ghostB, transform: CATransform3DIdentity, spring: nil)
        XCTAssertTrue(b.ghostPresses.isEmpty)
        assertUntouched(moved[0])
    }

    func testCoincidentNativeGhostsLeaveEveryElementLayerUntouched() throws {
        guard System.liquidGlassAvailable, #available(macOS 26.0, *) else { throw XCTSkip("liquid glass is not available") }
        System.liquidGlass = true
        let (container, ghosts) = pressContainer(ghosts: 2)
        let (window, _) = pressWindow([container])
        defer { window.close() }
        let (layers, _) = try nativeElementLayers(container, ghosts[0], count: 2)
        let first = ObjectIdentifier(ghosts[0])

        container.setGhostTransform(ghosts[0], transform: CATransform3DMakeScale(1.1, 1.1, 1), spring: liftOn)
        let press = try XCTUnwrap(container.ghostPresses[first])
        XCTAssertNil(press.layer)
        XCTAssertNotNil(press.transform)
        for layer in layers { assertUntouched(layer) }
        for ghost in ghosts { assertUntouched(try XCTUnwrap(ghost.effectView.layer)) }

        container.setGhostTransform(ghosts[0], transform: stretch, spring: nil)
        XCTAssertNil(container.ghostPresses[first]?.layer)
        for layer in layers { assertUntouched(layer) }
        XCTAssertEqual(ghosts[0].validGhostFrame, pressFrame)
        XCTAssertEqual(ghosts[1].validGhostFrame, pressFrame)

        container.setGhostTransform(ghosts[0], transform: CATransform3DIdentity, spring: nil)
        XCTAssertTrue(container.ghostPresses.isEmpty)
        XCTAssertNil(press.retry)
        for layer in layers { assertUntouched(layer) }
    }

    func testCoincidentFallbackGhostsTransformOnlyThePressedEffect() throws {
        System.liquidGlass = false
        let (container, ghosts) = pressContainer(ghosts: 2)
        let pressed = try XCTUnwrap(ghosts[0].effectView.layer)
        let sibling = try XCTUnwrap(ghosts[1].effectView.layer)
        container.setGhostTransform(ghosts[0], transform: CATransform3DMakeScale(1.1, 1.1, 1), spring: liftOn)
        XCTAssertTrue(container.ghostPresses[ObjectIdentifier(ghosts[0])]?.layer === pressed)
        XCTAssertFalse(CATransform3DIsIdentity(pressed.transform))
        assertUntouched(sibling)
        container.setGhostTransform(ghosts[0], transform: CATransform3DIdentity, spring: nil)
        assertUntouched(pressed)
        assertUntouched(sibling)
    }

    func testFallbackPressComposesAboutTheEffectCenterAndFollowsFlippedness() throws {
        System.liquidGlass = false
        var negations: [Bool] = []
        for flipped in [true, false] {
            let (container, ghosts) = pressContainer(flipped: flipped)
            let ghost = ghosts[0]
            let effect = try XCTUnwrap(ghost.effectView)
            let layer = try XCTUnwrap(effect.layer)
            XCTAssertEqual(container.isFlipped, flipped)
            container.setGhostTransform(ghost, transform: stretch, spring: liftOn)
            let negated = container.isFlipped != effect.isFlipped
            var expected = stretch
            if negated { expected.m42 = -expected.m42 }
            XCTAssertTrue(CATransform3DEqualToTransform(layer.transform, centered(expected, layer)), "flipped \(flipped)")
            try assertSpring(layer, liftOn)
            negations.append(negated)
            container.setGhostTransform(ghost, transform: CATransform3DIdentity, spring: nil)
            XCTAssertTrue(container.ghostPresses.isEmpty)
            assertUntouched(layer)
        }
        XCTAssertNotEqual(negations[0], negations[1])
    }

    func testFallbackReleaseOwnsItsLayerUntilRemovalReuseOrInterruption() throws {
        System.liquidGlass = false
        let (container, ghosts) = pressContainer()
        let ghost = ghosts[0]
        let id = ObjectIdentifier(ghost)
        let layer = try XCTUnwrap(ghost.effectView.layer)
        let press = CATransform3DMakeScale(1.1, 1.1, 1)

        container.setGhostTransform(ghost, transform: press, spring: liftOn)
        container.setGhostTransform(ghost, transform: CATransform3DIdentity, spring: liftOff)
        let releasing = try XCTUnwrap(container.ghostPresses[id])
        XCTAssertNil(releasing.transform)
        XCTAssertTrue(releasing.layer === layer)
        XCTAssertTrue(CATransform3DIsIdentity(layer.transform))
        try assertSpring(layer, liftOff)

        container.removeGhost(ghost)
        XCTAssertTrue(container.ghostPresses.isEmpty)
        assertUntouched(layer)

        container.addGhost(ghost)
        container.setGhostFrame(ghost, frame: pressFrame, duration: 0, timingFunction: nil)
        let reused = try XCTUnwrap(ghost.effectView.layer)
        container.setGhostTransform(ghost, transform: press, spring: liftOn)
        XCTAssertTrue(container.ghostPresses[id]?.layer === reused)
        XCTAssertTrue(CATransform3DEqualToTransform(reused.transform, centered(press, reused)))

        container.setGhostTransform(ghost, transform: CATransform3DIdentity, spring: liftOff)
        container.setGhostTransform(ghost, transform: press, spring: liftOn)
        XCTAssertNotNil(container.ghostPresses[id]?.transform)
        XCTAssertTrue(CATransform3DEqualToTransform(reused.transform, centered(press, reused)))
        try assertSpring(reused, liftOn)

        container.setGhostTransform(ghost, transform: CATransform3DIdentity, spring: nil)
        XCTAssertTrue(container.ghostPresses.isEmpty)
        assertUntouched(reused)
    }

    func testDetachingAPressedContainerResetsItsLayer() throws {
        System.liquidGlass = false
        let (container, ghosts) = pressContainer()
        let (window, _) = pressWindow([container])
        defer { window.close() }
        let layer = try XCTUnwrap(ghosts[0].effectView.layer)
        container.setGhostTransform(ghosts[0], transform: CATransform3DMakeScale(1.1, 1.1, 1), spring: liftOn)
        XCTAssertFalse(container.ghostPresses.isEmpty)
        container.removeFromSuperview()
        XCTAssertTrue(container.ghostPresses.isEmpty)
        assertUntouched(layer)
    }

    func testReleasedPressResetsAMatchedLayerThatLeftTheHierarchy() throws {
        guard System.liquidGlassAvailable, #available(macOS 26.0, *) else { throw XCTSkip("liquid glass is not available") }
        System.liquidGlass = true
        let (container, ghosts) = pressContainer()
        let (window, _) = pressWindow([container])
        defer { window.close() }
        let ghost = ghosts[0]
        let (matched, _) = try nativeElementLayers(container, ghost)
        let layer = matched[0]
        let unrelated = CALayer()
        unrelated.frame = NSMakeRect(0, 0, 10, 10)
        let root = try XCTUnwrap(container.layer)
        root.addSublayer(unrelated)
        unrelated.transform = CATransform3DMakeScale(2, 2, 1)

        container.setGhostTransform(ghost, transform: CATransform3DMakeScale(1.1, 1.1, 1), spring: liftOn)
        XCTAssertTrue(container.ghostPresses[ObjectIdentifier(ghost)]?.layer === layer)
        let parent = layer.superlayer
        layer.removeFromSuperlayer()
        container.setGhostTransform(ghost, transform: stretch, spring: nil)
        assertUntouched(layer)
        XCTAssertFalse(container.ghostPresses[ObjectIdentifier(ghost)]?.layer === layer)
        container.setGhostTransform(ghost, transform: CATransform3DIdentity, spring: nil)
        XCTAssertTrue(container.ghostPresses.isEmpty)
        XCTAssertTrue(CATransform3DEqualToTransform(unrelated.transform, CATransform3DMakeScale(2, 2, 1)))
        parent?.addSublayer(layer)
    }

    func testHeldPressReplaysOnTheFirstResolvedNativeMatchWithoutMovingTheGhost() throws {
        guard System.liquidGlassAvailable, #available(macOS 26.0, *) else { throw XCTSkip("liquid glass is not available") }
        System.liquidGlass = true
        let container = GlassContainerView(frame: NSMakeRect(0, 0, 160, 100), flipped: true, spacing: 5)
        let (window, _) = pressWindow([container])
        defer { window.close() }
        let ghost = LiquidGlassView(frame: .zero, cornerRadius: 20)
        let id = ObjectIdentifier(ghost)
        let press = CATransform3DMakeScale(1.1, 1.1, 1)
        container.addGhost(ghost)
        container.setGhostTransform(ghost, transform: press, spring: nil)
        let held = try XCTUnwrap(container.ghostPresses[id])
        XCTAssertNil(held.layer)
        XCTAssertNil(held.retry)
        XCTAssertTrue(CATransform3DEqualToTransform(try XCTUnwrap(held.transform), press))

        container.setGhostFrame(ghost, frame: pressFrame, duration: 0, timingFunction: nil)
        window.displayIfNeeded()
        CATransaction.flush()
        let (matched, inserted) = try nativeElementLayers(container, ghost)
        let layer = matched[0]
        if held.layer == nil {
            container.setGhostTransform(ghost, transform: press, spring: nil)
        }
        XCTAssertTrue(container.ghostPresses[id] === held)
        XCTAssertTrue(held.layer === layer, inserted ? "inserted element layer" : "native element layer")
        XCTAssertNil(held.retry)
        XCTAssertTrue(CATransform3DEqualToTransform(layer.transform, centered(press, layer)))
        XCTAssertNil(layer.animation(forKey: "transform"))
        XCTAssertEqual(ghost.validGhostFrame, pressFrame)
        XCTAssertEqual(ghost.effectView.frame, pressFrame)
        assertNoPlacementAnimations(ghost)

        container.setGhostFrame(ghost, frame: pressFrame, duration: 0, timingFunction: nil)
        XCTAssertTrue(held.layer === layer)
        XCTAssertEqual(ghost.effectView.frame, pressFrame)
        assertNoPlacementAnimations(ghost)

        container.setGhostTransform(ghost, transform: CATransform3DIdentity, spring: nil)
        XCTAssertTrue(container.ghostPresses.isEmpty)
        assertUntouched(layer)
    }

    func testPressedContainerIsFreedWhenItsWindowCloses() throws {
        try assertPressedContainerIsFreed(closingWindow: true)
    }

    func testPressedContainerIsFreedAfterDetach() throws {
        try assertPressedContainerIsFreed(closingWindow: false)
    }

    private func assertPressedContainerIsFreed(closingWindow: Bool) throws {
        weak var weakContainer: GlassContainerView?
        weak var weakGhost: LiquidGlassView?
        weak var weakInserted: CALayer?
        weak var weakWindow: NSWindow?
        try autoreleasepool {
            let liquid = System.liquidGlassAvailable
            System.liquidGlass = liquid
            let (container, ghosts) = pressContainer()
            let (window, _) = pressWindow([container])
            let ghost = ghosts[0]
            if liquid {
                let (matched, inserted) = try nativeElementLayers(container, ghost)
                if inserted { weakInserted = matched[0] }
            }
            container.setGhostTransform(ghost, transform: CATransform3DMakeScale(1.1, 1.1, 1), spring: liftOn)
            XCTAssertNotNil(container.ghostPresses[ObjectIdentifier(ghost)]?.layer)
            weakContainer = container
            weakGhost = ghost
            weakWindow = window
            if closingWindow {
                window.close()
            } else {
                container.removeFromSuperview()
                window.close()
            }
            XCTAssertTrue(container.ghostPresses.isEmpty)
            window.contentView = nil
        }
        let deadline = Date().addingTimeInterval(1.5)
        while (weakContainer != nil || weakGhost != nil || weakInserted != nil || weakWindow != nil) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertNil(weakContainer, "pressed glass container leaked")
        XCTAssertNil(weakGhost, "pressed ghost leaked")
        XCTAssertNil(weakInserted, "inserted element layer leaked")
    }
}
