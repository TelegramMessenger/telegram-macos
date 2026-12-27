import XCTest
import Cocoa
import LoomAppKit; import FoundationUtils; import Colors; import TelegramTheme; import PlatformServices
@testable import StoriesUI

final class StoryMorphImageShapeTests: XCTestCase {
    static func image(side: Int, radius: CGFloat) -> CGImage {
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(PlatformColor(.systemPink).cgColor)
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()
        return context.makeImage()!
    }

    func testDetectsCircleForumAndSquareShapes() {
        let display = CGSize(width: 50, height: 50)
        XCTAssertEqual(StoryMorphImageShape.cornerRadius(of: PlatformImage(Self.image(side: 100, radius: 50)), displaySize: display) ?? -1, 25, accuracy: 0.8)
        XCTAssertEqual(StoryMorphImageShape.cornerRadius(of: PlatformImage(Self.image(side: 100, radius: 25)), displaySize: display) ?? -1, 12.5, accuracy: 0.8)
        XCTAssertEqual(StoryMorphImageShape.cornerRadius(of: PlatformImage(Self.image(side: 168, radius: 56)), displaySize: CGSize(width: 56, height: 56)) ?? -1, 18.67, accuracy: 0.8)
        XCTAssertEqual(StoryMorphImageShape.cornerRadius(of: PlatformImage(Self.image(side: 100, radius: 0)), displaySize: display) ?? -1, 0, accuracy: 0.8)
    }

    func testTransparentImageHasNoShape() {
        let context = CGContext(data: nil, width: 10, height: 10, bitsPerComponent: 8, bytesPerRow: 40, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        XCTAssertNil(StoryMorphImageShape.cornerRadius(of: PlatformImage(context.makeImage()!), displaySize: CGSize(width: 50, height: 50)))
    }
}

final class StoryMorphHoldTests: XCTestCase {
    func testHoldsAreReferenceCountedAndRestoreTheOriginalAlpha() {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        view.wantsLayer = true
        view.alphaValue = 0.6
        let first = StoryMorphHold(view)
        XCTAssertEqual(view.alphaValue, 0)
        XCTAssertTrue(StoryMorphHold.isHeld(view))
        XCTAssertEqual(StoryMorphHold.originalAlpha(of: view), 0.6, accuracy: 1e-6)
        let second = StoryMorphHold(view)
        first.release()
        first.release()
        XCTAssertEqual(view.alphaValue, 0)
        second.release()
        XCTAssertEqual(view.alphaValue, 0.6, accuracy: 1e-6)
        XCTAssertFalse(StoryMorphHold.isHeld(view))
    }

    func testAStaleHoldNeverTouchesANewViewAtTheSameAddress() throws {
        var stale: StoryMorphHold?
        var address: ObjectIdentifier?
        autoreleasepool {
            let dying = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
            dying.wantsLayer = true
            address = ObjectIdentifier(dying)
            stale = StoryMorphHold(dying)
        }
        var reused: NSView?
        var spare: [NSView] = []
        for _ in 0 ..< 2000 {
            let candidate = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
            candidate.wantsLayer = true
            if ObjectIdentifier(candidate) == address {
                reused = candidate
                break
            }
            spare.append(candidate)
        }
        guard let fresh = reused else {
            stale?.release()
            throw XCTSkip("allocator did not reuse the address")
        }
        let hold = StoryMorphHold(fresh)
        XCTAssertEqual(fresh.alphaValue, 0)
        stale?.release()
        stale = nil
        XCTAssertEqual(fresh.alphaValue, 0)
        XCTAssertTrue(StoryMorphHold.isHeld(fresh))
        hold.release()
        XCTAssertEqual(fresh.alphaValue, 1)
        XCTAssertFalse(StoryMorphHold.isHeld(fresh))
        _ = spare
    }

    func testHoldingDuringAReleaseFadeCancelsTheFade() {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        view.wantsLayer = true
        let first = StoryMorphHold(view)
        first.release(fadesIn: true)
        let fade = view.layer?.animation(forKey: "loom.mirror.opacity") as? CAKeyframeAnimation
        XCTAssertEqual(fade?.values?.compactMap { ($0 as? NSNumber)?.doubleValue }, [0, 1])
        XCTAssertEqual(fade?.duration ?? 0, 0.2, accuracy: 1e-9)
        let second = StoryMorphHold(view)
        XCTAssertNil(view.layer?.animation(forKey: "loom.mirror.opacity"), "a new hold must not keep fading the avatar in")
        XCTAssertEqual(view.alphaValue, 0)
        second.release()
        XCTAssertEqual(view.alphaValue, 1)
    }

    func testAbandonedHoldRestoresOnDeinit() {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        view.wantsLayer = true
        do {
            _ = StoryMorphHold(view)
        }
        XCTAssertEqual(view.alphaValue, 1)
        XCTAssertFalse(StoryMorphHold.isHeld(view))
    }
}

final class StoryMorphTransitionTests: XCTestCase {
    private var window: NSWindow!
    private var home: View!
    private var content: View!
    private var media: View!
    private var chrome: View!

    override func setUp() {
        super.setUp()
        StoriesTestTheme.installWithApplication()
        self.window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
        self.window.isReleasedWhenClosed = false
        let root = View(frame: NSRect(x: 0, y: 0, width: 1200, height: 760))
        self.window.contentView = root
        self.home = View(frame: NSRect(x: 397, y: 20, width: 406, height: 740))
        root.addSubview(self.home)
        let sibling = View(frame: NSRect(x: 0, y: 700, width: 406, height: 40))
        self.home.addSubview(sibling)
        self.content = View(frame: NSRect(x: 0.5, y: 0, width: 405, height: 720))
        self.home.addSubview(self.content, positioned: .below, relativeTo: sibling)
        self.media = View(frame: self.content.bounds)
        self.chrome = View(frame: NSRect(x: 0, y: 0, width: 405, height: 60))
        self.content.addSubview(self.media)
        self.content.addSubview(self.chrome)
        self.window.orderFrontRegardless()
    }

    override func tearDown() {
        self.window.orderOut(nil)
        self.window = nil
        super.tearDown()
    }

    private func avatar(frame: NSRect, radius: CGFloat? = nil) -> View {
        let avatar = View(frame: frame)
        avatar.layer?.contents = StoryMorphImageShapeTests.image(side: Int(frame.width * 2), radius: (radius ?? frame.width / 2) * 2)
        self.window.contentView!.addSubview(avatar)
        return avatar
    }

    private func spin(until condition: () -> Bool, timeout: TimeInterval = 3) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.005))
        }
    }

    private func startPending() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.001))
    }

    private func spin(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.005))
        }
    }

    private func restore() {
        self.home.addSubview(content, positioned: .below, relativeTo: self.home.subviews.first)
        content.frame = NSRect(x: 0.5, y: 0, width: 405, height: 720)
    }

    func testResolvesImageViewsWithTheirRealShape() {
        let circle = self.avatar(frame: NSRect(x: 30, y: 400, width: 50, height: 50))
        let resolvedCircle = StoryMorphEndpoint.resolve(circle, in: self.window.contentView!)
        XCTAssertEqual(resolvedCircle?.shape.rect, NSRect(x: 30, y: 400, width: 50, height: 50))
        XCTAssertEqual(resolvedCircle?.shape.cornerRadius ?? -1, 25, accuracy: 1)
        XCTAssertNotNil(resolvedCircle?.snapshot)
        XCTAssertTrue(resolvedCircle?.view === circle)

        let forum = self.avatar(frame: NSRect(x: 30, y: 300, width: 48, height: 48), radius: 12)
        XCTAssertEqual(StoryMorphEndpoint.resolve(forum, in: self.window.contentView!)?.shape.cornerRadius ?? -1, 12, accuracy: 1)
    }

    func testResolvesGenericViewsWithTheirLayerCornerRadius() {
        let thumb = View(frame: NSRect(x: 200, y: 200, width: 90, height: 160))
        thumb.layer?.cornerRadius = 8
        self.window.contentView!.addSubview(thumb)
        let resolved = StoryMorphEndpoint.resolve(thumb, in: self.window.contentView!)
        XCTAssertEqual(resolved?.shape, StoryMorphShape(rect: NSRect(x: 200, y: 200, width: 90, height: 160), cornerRadius: 8))
        XCTAssertNil(resolved?.snapshot)
    }

    func testRejectsSourcesThatCannotBeMorphedFrom() {
        let host = self.window.contentView!
        let hidden = self.avatar(frame: NSRect(x: 30, y: 400, width: 50, height: 50))
        hidden.isHidden = true
        XCTAssertNil(StoryMorphEndpoint.resolve(hidden, in: host))

        let empty = View(frame: NSRect(x: 10, y: 10, width: 0, height: 30))
        host.addSubview(empty)
        XCTAssertNil(StoryMorphEndpoint.resolve(empty, in: host))

        let detached = View(frame: NSRect(x: 0, y: 0, width: 40, height: 40))
        XCTAssertNil(StoryMorphEndpoint.resolve(detached, in: host))

        let other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        let foreign = View(frame: NSRect(x: 10, y: 10, width: 40, height: 40))
        other.contentView!.addSubview(foreign)
        XCTAssertNil(StoryMorphEndpoint.resolve(foreign, in: host))

        let scroll = NSScrollView(frame: NSRect(x: 600, y: 600, width: 100, height: 100))
        let document = View(frame: NSRect(x: 0, y: 0, width: 100, height: 1000))
        scroll.documentView = document
        host.addSubview(scroll)
        let clipped = View(frame: NSRect(x: 0, y: 900, width: 50, height: 50))
        document.addSubview(clipped)
        scroll.contentView.scroll(to: .zero)
        XCTAssertNil(StoryMorphEndpoint.resolve(clipped, in: host))

        let offscreen = View(frame: NSRect(x: -400, y: -400, width: 50, height: 50))
        host.addSubview(offscreen)
        XCTAssertNil(StoryMorphEndpoint.resolve(offscreen, in: host))
    }

    func testVisibilityFollowsClippingRowsNotVisibleRect() {
        let host = self.window.contentView!
        let row = View(frame: NSRect(x: 0, y: 600, width: 300, height: 70))
        row.layer?.masksToBounds = true
        host.addSubview(row)
        let half = self.avatar(frame: NSRect(x: 10, y: 40, width: 50, height: 50))
        row.addSubview(half)
        XCTAssertEqual(half.visibleFraction, 0.6, accuracy: 1e-6)
        XCTAssertNotNil(StoryMorphEndpoint.resolve(half, in: host))
        let sliver = self.avatar(frame: NSRect(x: 100, y: 60, width: 50, height: 50))
        row.addSubview(sliver)
        XCTAssertEqual(sliver.visibleFraction, 0.2, accuracy: 1e-6)
        XCTAssertNil(StoryMorphEndpoint.resolve(sliver, in: host))
        let inside = self.avatar(frame: NSRect(x: 200, y: 10, width: 50, height: 50))
        row.addSubview(inside)
        XCTAssertEqual(inside.visibleFraction, 1, accuracy: 1e-6)
    }

    #if DEBUG
    func testOpeningCommitsTheDocumentTracksOnOneClock() throws {
        let avatar = self.avatar(frame: NSRect(x: 30, y: 400, width: 50, height: 50))
        let previous = StoryMorphTransition.debugDidRun
        defer { StoryMorphTransition.debugDidRun = previous }
        var started = false
        StoryMorphTransition.debugDidRun = { [self] transition in
            guard transition.content === content, let timeline = transition.timeline else { return }
            started = true
            let tracks: [(CALayer?, String)] = [
                (transition.bubble.layer, "position"), (transition.bubble.layer, "bounds"),
                (content.layer, "transform"), (chrome.layer, "opacity"), (transition.snapshotLayer, "opacity")
            ]
            for (layer, key) in tracks {
                guard let layer, let animation = layer.animation(forKey: "storyMorph." + key) as? CAKeyframeAnimation else {
                    XCTFail("Missing " + key)
                    continue
                }
                XCTAssertEqual(animation.values?.count, timeline.samples.count, key)
                XCTAssertEqual(animation.keyTimes, timeline.keyTimes, key)
                XCTAssertEqual(animation.duration, timeline.plan.duration, accuracy: 1e-9)
                XCTAssertEqual(animation.beginTime, layer.convertTime(transition.startTime, from: nil), accuracy: 1e-6)
            }
        }
        let transition = try XCTUnwrap(StoryMorphTransition.open(content: content, from: avatar, targetRadius: 10, chrome: { [chrome] in $0 === chrome }, restore: { [weak self] in self?.restore() }))
        defer { transition.finish() }
        spin(until: { started })
        XCTAssertTrue(started)
    }
    #endif

    func testOpenMorphsFromTheAvatarAboveTheModalAndHandsTheContentBack() throws {
        let avatar = self.avatar(frame: NSRect(x: 30, y: 400, width: 50, height: 50))
        let siblingAbove = self.home.subviews[1]
        let transition = try XCTUnwrap(StoryMorphTransition.open(content: self.content, from: avatar, targetRadius: 10, chrome: { [chrome] in $0 === chrome }, restore: { [weak self] in self?.restore() }))
        XCTAssertNil(transition.bubble.layer?.animation(forKey: "storyMorph.bounds"), "keyframes start right before the commit, not mid-turn")
        self.startPending()
        let host = transition.host
        XCTAssertTrue(self.window.contentView!.subviews.last === host)
        XCTAssertNil(host.hitTest(NSPoint(x: 600, y: 300)))
        XCTAssertTrue(self.content.superview === transition.bubble)
        XCTAssertEqual(avatar.alphaValue, 0)
        XCTAssertEqual(transition.bubble.frame, self.window.contentView!.convert(NSRect(x: 0.5, y: 0, width: 405, height: 720), from: self.home))
        XCTAssertEqual(transition.phase, .opening)
        XCTAssertEqual(StoryMorphTransition.activeCount, 1)

        self.window.displayIfNeeded()
        CATransaction.flush()
        let bubbleSublayers = try XCTUnwrap(transition.bubble.layer?.sublayers)
        let contentIndex = try XCTUnwrap(bubbleSublayers.firstIndex { $0 === self.content.layer })
        let snapshotIndex = try XCTUnwrap(bubbleSublayers.firstIndex { $0 === transition.snapshotHost.layer })
        XCTAssertGreaterThan(snapshotIndex, contentIndex, "the avatar snapshot must draw above the story")
        XCTAssertTrue(transition.snapshotLayer.superlayer === transition.snapshotHost.layer)
        XCTAssertTrue(transition.bubble.subviews.last === transition.snapshotHost)

        let timeline = try XCTUnwrap(transition.timeline)
        let first = timeline.samples[0].geometry
        XCTAssertEqual(first.bubble, avatar.frame)
        let animation = try XCTUnwrap(transition.bubble.layer?.animation(forKey: "storyMorph.bounds") as? CAKeyframeAnimation)
        XCTAssertEqual((animation.values?.first as? NSValue)?.rectValue.size, avatar.frame.size)
        XCTAssertEqual(animation.duration, timeline.plan.duration, accuracy: 1e-9)
        XCTAssertNotNil(self.content.layer?.animation(forKey: "storyMorph.transform"))
        XCTAssertNotNil(self.chrome.layer?.animation(forKey: "storyMorph.opacity"))
        XCTAssertEqual(transition.snapshotLayer.animation(forKey: "storyMorph.opacity").flatMap { ($0 as? CAKeyframeAnimation)?.values?.first as? NSNumber }?.doubleValue, 1)

        CATransaction.flush()
        self.spin(0.03)
        let presentation = try XCTUnwrap(transition.bubble.layer?.presentation())
        let size = presentation.bounds.size
        XCTAssertLessThan(size.height, 720)
        XCTAssertGreaterThanOrEqual(size.height, 49)
        let target = transition.bubble.frame
        XCTAssertGreaterThan(presentation.frame.midY, target.midY, "the bubble must start at the avatar (below the story centre in flipped coordinates), not mirrored")
        XCTAssertLessThan(presentation.frame.midY, avatar.frame.midY + 1)
        XCTAssertGreaterThan(presentation.frame.midX, avatar.frame.midX - 1)
        XCTAssertLessThan(presentation.frame.midX, target.midX)
        let contentPresentation = try XCTUnwrap(self.content.layer?.presentation())
        let contentScale = contentPresentation.transform.m11
        XCTAssertGreaterThan(contentScale, 0.12)
        XCTAssertLessThan(contentScale, 1)
        XCTAssertEqual(contentPresentation.transform.m22, contentScale, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(contentPresentation.bounds.width * contentScale, size.width - 0.5)
        XCTAssertGreaterThanOrEqual(contentPresentation.bounds.height * contentScale, size.height - 0.5)

        var completedPhase: StoryMorphTransition.Phase?
        transition.onPhaseCompleted = { completedPhase = $0 }
        self.spin(until: { completedPhase != nil })
        XCTAssertEqual(completedPhase, .open)
        XCTAssertEqual(transition.phase, .open)
        XCTAssertTrue(self.content.superview === self.home)
        XCTAssertEqual(self.home.subviews.firstIndex(of: self.content), 0)
        XCTAssertTrue(self.home.subviews[1] === siblingAbove)
        XCTAssertEqual(self.content.frame, NSRect(x: 0.5, y: 0, width: 405, height: 720))
        XCTAssertNil(host.superview)
        XCTAssertEqual(avatar.alphaValue, 1)
        XCTAssertFalse(StoryMorphHold.isHeld(avatar))
        XCTAssertNil(self.content.layer?.animation(forKey: "storyMorph.transform"))
        XCTAssertNil(self.chrome.layer?.animation(forKey: "storyMorph.opacity"))
        XCTAssertEqual(StoryMorphTransition.activeCount, 0)
    }

    func testAnimationContextLeakedByTablesDoesNotWarpTheMorph() throws {
        let avatar = self.avatar(frame: NSRect(x: 30, y: 400, width: 50, height: 50))
        let leak = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 1_000_000, { _, _ in
            NSAnimationContext.current.duration = 0
            NSAnimationContext.current.timingFunction = CAMediaTimingFunction(name: .easeOut)
        })
        CFRunLoopAddObserver(CFRunLoopGetMain(), leak, .commonModes)
        defer {
            CFRunLoopObserverInvalidate(leak)
        }
        NSAnimationContext.current.duration = 0
        NSAnimationContext.current.timingFunction = CAMediaTimingFunction(name: .easeOut)
        let transition = try XCTUnwrap(StoryMorphTransition.open(content: self.content, from: avatar, targetRadius: 10, chrome: { _ in false }, restore: { [weak self] in self?.restore() }))
        self.startPending()
        CATransaction.flush()
        let plan = try XCTUnwrap(transition.timeline?.plan)
        var worst: CGFloat = 0
        for _ in 0 ..< 6 {
            self.spin(0.03)
            let presented = try XCTUnwrap(transition.bubble.layer?.presentation()).bounds.size.height
            let expected = plan.state(at: CACurrentMediaTime() - transition.startTime).size.height
            worst = max(worst, abs(presented - expected))
        }
        XCTAssertLessThan(worst, 12, "keyframes must follow the spring even when the run loop's implicit transaction carries an ease-out curve")
        transition.finish()
    }

    func testCloseDuringOpenReversesFromWhereTheBubbleIs() throws {
        let avatar = self.avatar(frame: NSRect(x: 30, y: 400, width: 50, height: 50))
        let transition = try XCTUnwrap(StoryMorphTransition.open(content: self.content, from: avatar, targetRadius: 10, chrome: { [chrome] in $0 === chrome }, restore: { [weak self] in self?.restore() }))
        CATransaction.flush()
        self.spin(0.1)
        let openPlan = try XCTUnwrap(transition.timeline?.plan)
        var closed = false
        transition.close(to: avatar, completion: { closed = true })
        XCTAssertEqual(transition.phase, .closing)
        XCTAssertTrue(transition.isStartPending)
        self.startPending()
        let closePlan = try XCTUnwrap(transition.timeline?.plan)
        XCTAssertNotEqual(openPlan, closePlan)
        let elapsed = closePlan.from
        XCTAssertGreaterThan(elapsed.size.height, 50)
        XCTAssertLessThan(elapsed.size.height, 760)
        XCTAssertGreaterThan(elapsed.openness, 0)
        XCTAssertLessThan(elapsed.openness, 1)
        XCTAssertGreaterThan(closePlan.velocity(at: 0).center.y * (openPlan.to.center.y - openPlan.from.center.y), 0, "the bubble keeps its momentum when the close starts")
        XCTAssertEqual(closePlan.to.rect, avatar.frame)
        XCTAssertEqual(avatar.alphaValue, 0)
        XCTAssertTrue(StoryMorphHold.isHeld(avatar))

        self.spin(until: { closed })
        XCTAssertTrue(closed)
        XCTAssertEqual(transition.phase, .closed)
        XCTAssertNil(transition.host.superview)
        XCTAssertNil(self.content.window)
        XCTAssertEqual(avatar.alphaValue, 1)
        XCTAssertFalse(StoryMorphHold.isHeld(avatar))
        XCTAssertEqual(StoryMorphTransition.activeCount, 0)
    }

    func testCloseFromRestLandsOnTheAvatarAsTheAvatar() throws {
        let avatar = self.avatar(frame: NSRect(x: 30, y: 400, width: 50, height: 50))
        var closed = false
        let transition = try XCTUnwrap(StoryMorphTransition.close(content: self.content, to: avatar, targetRadius: 10, chrome: { [chrome] in $0 === chrome }, completion: { closed = true }))
        XCTAssertTrue(self.content.superview === transition.bubble)
        XCTAssertEqual(avatar.alphaValue, 0)
        self.startPending()
        let timeline = try XCTUnwrap(transition.timeline)
        let first = timeline.samples[0]
        let last = timeline.samples[timeline.samples.count - 1]
        XCTAssertEqual(first.geometry.bubble, self.window.contentView!.convert(NSRect(x: 0.5, y: 0, width: 405, height: 720), from: self.home))
        XCTAssertEqual(first.fades.chrome, 1)
        XCTAssertEqual(first.fades.snapshot, 0)
        XCTAssertEqual(last.geometry.bubble, avatar.frame)
        XCTAssertEqual(last.geometry.cornerRadius, 25, accuracy: 1)
        XCTAssertEqual(last.fades.snapshot, 1)
        XCTAssertEqual(last.fades.chrome, 0)
        XCTAssertNotNil(transition.snapshotLayer.contents)
        let fade = try XCTUnwrap(self.chrome.layer?.animation(forKey: "storyMorph.opacity") as? CAKeyframeAnimation)
        XCTAssertFalse(fade.isRemovedOnCompletion)
        XCTAssertEqual(fade.keyTimes, timeline.keyTimes)

        self.spin(until: { closed })
        XCTAssertTrue(closed)
        XCTAssertNil(transition.host.superview)
        XCTAssertEqual(avatar.alphaValue, 1)
        XCTAssertEqual(StoryMorphTransition.activeCount, 0)
    }

    func testCloseToAGenericViewCrossfadesIntoTheRealView() throws {
        let thumb = View(frame: NSRect(x: 200, y: 200, width: 90, height: 160))
        thumb.layer?.cornerRadius = 8
        self.window.contentView!.addSubview(thumb)
        var closed = false
        let transition = try XCTUnwrap(StoryMorphTransition.close(content: self.content, to: thumb, targetRadius: 10, chrome: { _ in false }, completion: { closed = true }))
        self.startPending()
        let timeline = try XCTUnwrap(transition.timeline)
        let last = timeline.samples[timeline.samples.count - 1]
        XCTAssertEqual(last.geometry.bubble, thumb.frame)
        XCTAssertEqual(last.fades.bubble, 0)
        XCTAssertEqual(last.fades.source, 1)
        let fade = try XCTUnwrap(thumb.layer?.animation(forKey: "storyMorph.opacity") as? CAKeyframeAnimation)
        XCTAssertEqual((fade.values?.first as? NSNumber)?.doubleValue ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual((fade.values?.last as? NSNumber)?.doubleValue ?? -1, 1, accuracy: 1e-9)
        self.spin(until: { closed })
        XCTAssertEqual(thumb.alphaValue, 1)
        XCTAssertNil(thumb.layer?.animation(forKey: "storyMorph.opacity"))
    }

    func testCloseWithoutDestinationShrinksAndFadesInPlace() throws {
        var closed = false
        let transition = try XCTUnwrap(StoryMorphTransition.close(content: self.content, to: nil, targetRadius: 10, chrome: { _ in false }, completion: { closed = true }))
        self.startPending()
        let timeline = try XCTUnwrap(transition.timeline)
        let first = timeline.samples[0].geometry.bubble
        let last = timeline.samples[timeline.samples.count - 1]
        XCTAssertEqual(last.geometry.bubble.midX, first.midX, accuracy: 1e-6)
        XCTAssertEqual(last.geometry.bubble.midY, first.midY, accuracy: 1e-6)
        XCTAssertEqual(last.geometry.bubble.width, first.width * 0.9, accuracy: 1e-6)
        XCTAssertEqual(last.fades.bubble, 0)
        self.spin(until: { closed })
        XCTAssertNil(transition.host.superview)
    }

    func testReopeningDuringACloseNeverLeavesTheAvatarHidden() throws {
        let avatar = self.avatar(frame: NSRect(x: 30, y: 400, width: 50, height: 50))
        var closed = false
        _ = try XCTUnwrap(StoryMorphTransition.close(content: self.content, to: avatar, targetRadius: 10, chrome: { _ in false }, completion: { closed = true }))
        self.spin(0.05)

        let secondHome = View(frame: NSRect(x: 397, y: 20, width: 406, height: 740))
        self.window.contentView!.addSubview(secondHome)
        let secondContent = View(frame: NSRect(x: 0.5, y: 0, width: 405, height: 720))
        secondHome.addSubview(secondContent)
        let reopened = try XCTUnwrap(StoryMorphTransition.open(content: secondContent, from: avatar, targetRadius: 10, chrome: { _ in false }, restore: {
            secondHome.addSubview(secondContent)
            secondContent.frame = NSRect(x: 0.5, y: 0, width: 405, height: 720)
        }))
        XCTAssertEqual(avatar.alphaValue, 0)
        var opened = false
        reopened.onPhaseCompleted = { _ in opened = true }
        self.spin(until: { closed && opened })
        XCTAssertTrue(closed)
        XCTAssertTrue(opened)
        XCTAssertEqual(avatar.alphaValue, 1)
        XCTAssertFalse(StoryMorphHold.isHeld(avatar))
        XCTAssertTrue(secondContent.superview === secondHome)
        XCTAssertEqual(StoryMorphTransition.activeCount, 0)
    }

    func testReopeningDuringALandingTakesOverTheSameBubble() throws {
        let avatar = self.avatar(frame: NSRect(x: 30, y: 400, width: 50, height: 50))
        var closed = false
        let closing = try XCTUnwrap(StoryMorphTransition.close(content: self.content, to: avatar, targetRadius: 10, chrome: { _ in false }, completion: { closed = true }))
        CATransaction.flush()
        self.spin(0.12)
        let closingPlan = try XCTUnwrap(closing.timeline?.plan)
        let secondHome = View(frame: NSRect(x: 397, y: 20, width: 406, height: 740))
        self.window.contentView!.addSubview(secondHome)
        let secondContent = View(frame: NSRect(x: 0.5, y: 0, width: 405, height: 720))
        secondHome.addSubview(secondContent)
        let before = CACurrentMediaTime() - closing.startTime
        let reopened = try XCTUnwrap(StoryMorphTransition.open(content: secondContent, from: avatar, targetRadius: 10, chrome: { _ in false }, restore: {
            secondHome.addSubview(secondContent)
        }))
        XCTAssertEqual(closing.phase, .closing, "the takeover happens at the commit, while the landing keeps rendering")
        self.startPending()
        let after = CACurrentMediaTime() - closing.startTime
        XCTAssertTrue(closed)
        XCTAssertEqual(closing.phase, .closed)
        XCTAssertNil(closing.host.superview)
        XCTAssertEqual(self.window.contentView!.subviews.filter { $0.identifier?.rawValue == StoryMorphTransition.hostIdentifier }.count, 1)
        XCTAssertEqual(avatar.alphaValue, 0)
        let openPlan = try XCTUnwrap(reopened.timeline?.plan)
        let expectedLow = closingPlan.state(at: after)
        let expectedHigh = closingPlan.state(at: before)
        XCTAssertGreaterThan(openPlan.from.size.height, avatar.frame.height + 1, "the new open starts where the landing bubble was, not at the avatar")
        XCTAssertLessThanOrEqual(openPlan.from.size.height, expectedHigh.size.height + 0.5)
        XCTAssertGreaterThanOrEqual(openPlan.from.size.height, expectedLow.size.height - 0.5)
        XCTAssertLessThan(openPlan.velocity(at: 0).size.height, 0, "the landing momentum carries into the reopen")
        let firstFades = try XCTUnwrap(reopened.timeline?.samples.first?.fades)
        let landingFades = StoryMorphFades.closing(hasSnapshot: true, hasDestination: true, startOpenness: 1, start: .init(snapshot: 0, chrome: 1, bubble: 1, source: 0)).values(openness: openPlan.from.openness)
        XCTAssertEqual(firstFades.snapshot, landingFades.snapshot, accuracy: 1e-6)
        XCTAssertEqual(firstFades.chrome, landingFades.chrome, accuracy: 1e-6)
        var opened = false
        reopened.onPhaseCompleted = { _ in opened = true }
        self.spin(until: { opened })
        XCTAssertEqual(avatar.alphaValue, 1)
        XCTAssertFalse(StoryMorphHold.isHeld(avatar))
        XCTAssertEqual(StoryMorphTransition.activeCount, 0)
    }

    func testViewsAddedDuringTheMorphJoinTheChromeFadeInSync() throws {
        let avatar = self.avatar(frame: NSRect(x: 30, y: 400, width: 50, height: 50))
        let home = View(frame: NSRect(x: 397, y: 20, width: 406, height: 740))
        self.window.contentView!.addSubview(home)
        let content = View(frame: NSRect(x: 0.5, y: 0, width: 405, height: 720))
        home.addSubview(content)
        let media = View(frame: content.bounds)
        content.addSubview(media)
        let effect = CALayer()
        content.layer?.addSublayer(effect)
        var mediaChecks = 0
        let transition = try XCTUnwrap(StoryMorphTransition.open(content: content, from: avatar, targetRadius: 10, chrome: { [weak media] view in
            if view === media {
                mediaChecks += 1
                return false
            }
            return true
        }, restore: {
            home.addSubview(content)
        }))
        CATransaction.flush()
        self.spin(0.05)
        let begin = try XCTUnwrap(transition.bubble.layer?.animation(forKey: "storyMorph.position")).beginTime
        XCTAssertEqual(begin, transition.bubble.layer!.convertTime(transition.startTime, from: nil), accuracy: 1e-9)
        let caption = View(frame: NSRect(x: 0, y: 600, width: 405, height: 80))
        content.addSubview(caption)
        transition.syncChrome([caption])
        XCTAssertNotNil(effect.animation(forKey: "storyMorph.opacity"))
        let fade = try XCTUnwrap(caption.layer?.animation(forKey: "storyMorph.opacity") as? CAKeyframeAnimation)
        XCTAssertEqual(fade.beginTime, caption.layer!.convertTime(transition.startTime, from: nil), accuracy: 1e-6)
        XCTAssertEqual((fade.values?.first as? NSNumber)?.doubleValue ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(fade.duration, transition.timeline!.plan.duration, accuracy: 1e-9)
        XCTAssertTrue(fade.isRemovedOnCompletion)
        XCTAssertEqual(fade.keyTimes, transition.timeline!.keyTimes)
        XCTAssertNil(media.layer?.animation(forKey: "storyMorph.opacity"))
        let late = View(frame: .zero)
        content.addSubview(late)
        transition.syncChrome([late, caption])
        let lateEffect = CALayer()
        content.layer?.addSublayer(lateEffect)
        transition.syncChrome(layers: [lateEffect])
        XCTAssertNotNil(lateEffect.animation(forKey: "storyMorph.opacity"))
        XCTAssertEqual(mediaChecks, 1)
        XCTAssertNotNil(caption.layer?.animation(forKey: "storyMorph.opacity"))
        transition.finish()
        XCTAssertNil(caption.layer?.animation(forKey: "storyMorph.opacity"))
    }

    func testClosingBeforeTheOpenRendersEndsWhereItStarted() throws {
        let avatar = self.avatar(frame: NSRect(x: 30, y: 400, width: 50, height: 50))
        let transition = try XCTUnwrap(StoryMorphTransition.open(content: self.content, from: avatar, targetRadius: 10, chrome: { _ in false }, restore: {}))
        var closed = false
        transition.close(to: avatar, completion: { closed = true })
        self.startPending()
        XCTAssertTrue(closed)
        XCTAssertEqual(transition.phase, .closed)
        XCTAssertNil(transition.host.superview)
        XCTAssertEqual(avatar.alphaValue, 1)
        XCTAssertEqual(StoryMorphTransition.activeCount, 0)
    }

    func testFinishSnapsToTheEndImmediately() throws {
        let avatar = self.avatar(frame: NSRect(x: 30, y: 400, width: 50, height: 50))
        let transition = try XCTUnwrap(StoryMorphTransition.open(content: self.content, from: avatar, targetRadius: 10, chrome: { [chrome] in $0 === chrome }, restore: { [weak self] in self?.restore() }))
        transition.finish()
        XCTAssertEqual(transition.phase, .open)
        XCTAssertTrue(self.content.superview === self.home)
        XCTAssertNil(transition.host.superview)
        XCTAssertEqual(avatar.alphaValue, 1)
        XCTAssertNil(self.content.layer?.animation(forKey: "storyMorph.position"))
        transition.finish()
        var called = false
        transition.close(to: avatar, completion: { called = true })
        XCTAssertTrue(called)
        XCTAssertEqual(StoryMorphTransition.activeCount, 0)
    }

    func testInvalidSourceLeavesNothingBehind() {
        let before = self.window.contentView!.subviews.count
        let hidden = self.avatar(frame: NSRect(x: 30, y: 400, width: 50, height: 50))
        hidden.isHidden = true
        XCTAssertNil(StoryMorphTransition.open(content: self.content, from: hidden, targetRadius: 10, chrome: { _ in false }, restore: {}))
        XCTAssertEqual(self.window.contentView!.subviews.count, before + 1)
        XCTAssertTrue(self.content.superview === self.home)
        XCTAssertEqual(hidden.alphaValue, 1)
        XCTAssertEqual(StoryMorphTransition.activeCount, 0)
    }
}
