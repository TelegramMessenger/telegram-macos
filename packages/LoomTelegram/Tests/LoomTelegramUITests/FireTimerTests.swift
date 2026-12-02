import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class FireTimerTests: XCTestCase {
    var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        XCTAssertTrue(FireTimerPainter.idle, "no paint or flush is left scheduled once the timers are off screen")
        super.tearDown()
    }

    func view(_ source: String, state: [String: Value] = [:], shown: Bool = false, trust: LoomTrust = .untrusted) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, trust: trust).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 200, height: 200), trust: trust)
        for (k, v) in state { view.runtime.set(k, v) }
        view.updateNow()
        if shown { show(view) }
        return view
    }

    func show(_ view: NSView) {
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
    }

    func spin(_ seconds: Double, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
    }

    func timerLayer(_ v: LoomView) throws -> FireTimerLayer {
        let e = try XCTUnwrap(v.element(id: "timer"))
        return try XCTUnwrap(e.renderObject as? FireTimerLayer)
    }

    static let source = """
    state deadline = 0
    state timeout = 600
    state paused = false
    VStack { FireTimer(deadline: deadline, timeout: timeout, colors: ["green", "orange", "red"], disc: 36, paused: paused).id("timer").onChange { emit("timer", newValue) } }
    """

    func testGeometryMatchesFireTimerControl() throws {
        let now = Date().timeIntervalSince1970
        let v = try view(FireTimerTests.source, state: ["deadline": .double(now + 300)])
        let l = try timerLayer(v)
        XCTAssertEqual(l.bounds.size, CGSize(width: 50, height: 50))
        let arc = try XCTUnwrap(l.arcLayer)
        XCTAssertFalse(arc.isHidden)
        XCTAssertEqual(arc.frame, CGRect(x: 1, y: 1, width: 49, height: 49))
        XCTAssertTrue(arc.mask === l.stroke)
        XCTAssertEqual(l.stroke.frame, CGRect(x: 0, y: 0, width: 49, height: 49))
        let mask = try XCTUnwrap(l.stroke.contents as! CGImage?)
        XCTAssertEqual(mask.bitsPerPixel, 8, "the ring is an 8-bit mask over its colour")
        XCTAssertNil(mask.colorSpace)
        XCTAssertNotNil(arc.backgroundColor)
        XCTAssertNil(l.emitter, "no emitter before the ring runs on screen")
        l.clock = { now }
        show(v)
        XCTAssertEqual(l.disc.frame, CGRect(x: 7, y: 7, width: 36, height: 36))
        let emitter = try XCTUnwrap(l.emitter)
        XCTAssertEqual(emitter.frame, arc.frame)
        XCTAssertEqual(emitter.emitterPosition.x, 24.5, accuracy: 0.05)
        XCTAssertEqual(emitter.emitterPosition.y, 24.5 + 20.5, accuracy: 0.05)
        XCTAssertEqual(FireTimerLayer.geometry(CGSize(width: 250, height: 250), lineWidth: 4).radius, 120)
    }

    func testRingIsDrawnAtTheRemainingShareAndRepaintsOffTheMainThreadOnlyWhileShown() throws {
        let now = Date().timeIntervalSince1970
        let v = try view("""
        state deadline = 0
        VStack { FireTimer(deadline: deadline, timeout: 20, colors: ["white"]).frame(width: 250, height: 250).id("timer") }
        """, state: ["deadline": .double(now + 15)])
        let l = try timerLayer(v)
        let after = Date().timeIntervalSince1970
        let start = try XCTUnwrap(l.painter.drawnShare)
        let lo = FireTimerLayer.share(l.remaining(at: after), timeout: 20)
        let hi = FireTimerLayer.share(l.remaining(at: now), timeout: 20)
        XCTAssertGreaterThanOrEqual(start, lo - 0.001)
        XCTAssertLessThanOrEqual(start, hi + 0.001)
        XCTAssertFalse(l.painter.isRunning, "off-window timers don't repaint")
        show(v)
        XCTAssertTrue(l.visible)
        XCTAssertTrue(l.painter.isRunning)
        let first = l.painter.draws
        spin(5) { l.painter.draws > first + 5 && (l.painter.drawnShare ?? 1) < start - 0.01 }
        XCTAssertGreaterThan(l.painter.draws, first + 5)
        XCTAssertLessThan(try XCTUnwrap(l.painter.drawnShare), start - 0.01)
        XCTAssertFalse(v.frameClockRunning)
        v.removeFromSuperview()
        XCTAssertFalse(l.visible)
        XCTAssertFalse(l.painter.isRunning)
        XCTAssertFalse(l.scheduled, "leaving the window cancels the painter and event timers at once")
        XCTAssertTrue(FireTimerPainter.idle)
        let parked = l.painter.draws
        spin(0.2)
        XCTAssertEqual(l.painter.draws, parked)
    }

    func testRemovingAShownTimerCancelsItsWorkAtOnce() throws {
        let now = Date().timeIntervalSince1970
        let v = try view("""
        state deadline = 0
        state on = true
        VStack { if on { FireTimer(deadline: deadline, timeout: 20, colors: ["green", "red"], disc: 36).id("timer").onChange { emit("timer", newValue) } } }
        """, state: ["deadline": .double(now + 15)], shown: true)
        let l = try timerLayer(v)
        XCTAssertTrue(l.scheduled)
        spin(0.1)
        v.runtime.set("on", .bool(false))
        v.updateNow()
        XCTAssertNil(l.key)
        XCTAssertFalse(l.scheduled)
        XCTAssertTrue(FireTimerPainter.idle)
        let parked = l.painter.draws
        spin(0.2)
        XCTAssertEqual(l.painter.draws, parked)
    }

    func testHidingTheViewCancelsItsWorkAtOnce() throws {
        let now = Date().timeIntervalSince1970
        let v = try view(FireTimerTests.source, state: ["deadline": .double(now + 300)], shown: true)
        let l = try timerLayer(v)
        spin(0.1)
        XCTAssertTrue(l.scheduled)
        v.isHidden = true
        XCTAssertFalse(l.visible)
        XCTAssertFalse(l.scheduled)
        XCTAssertTrue(FireTimerPainter.idle)
        XCTAssertEqual(try XCTUnwrap(l.painter.drawnShare), l.currentShare, accuracy: 0.001, "the hidden ring keeps its last share")
        v.isHidden = false
        XCTAssertTrue(l.painter.isRunning)
    }

    func testPaintStepsFollowTheHeadSpeed() throws {
        let k = FireTimerLayer.Key(deadline: 1, timeout: 30, colors: [CGColor(gray: 1, alpha: 1)], lineWidth: 2, disc: 0, size: CGSize(width: 45, height: 45), scale: 2)
        let g = FireTimerLayer.geometry(k.size, lineWidth: 2)
        let plan = FireTimerPainter.Plan(geometry: g, lineWidth: 2, scale: 2, space: LoomRasterSpace.sRGB, remaining: 15, begin: 0, wall: 0, key: k, palette: .init(k.colors))
        let delay = try XCTUnwrap(plan.delay(at: 0))
        XCTAssertEqual(delay, 0.5 / (2 * .pi * Double(g.radius) * 2 / 30), accuracy: 0.0001)
        var week = plan
        week.key.timeout = 86400 * 7
        week.remaining = 86400
        XCTAssertGreaterThan(try XCTUnwrap(week.delay(at: 0)), 60, "a week-long ring wakes up rarely")
        XCTAssertNil(plan.delay(at: 15))
    }

    func testFreshTimerHoldsAtNinetyNinePercentLikeLegacy() throws {
        final class Clock {
            private let lock = NSLock()
            private var storedWall: Double = 1_700_000_000
            private var storedMedia: CFTimeInterval = 1_000

            var wall: Double {
                lock.lock()
                defer { lock.unlock() }
                return storedWall
            }

            var media: CFTimeInterval {
                lock.lock()
                defer { lock.unlock() }
                return storedMedia
            }

            func advance(_ seconds: Double) {
                lock.lock()
                storedWall += seconds
                storedMedia += seconds
                lock.unlock()
            }
        }

        let clock = Clock()
        let v = try view(FireTimerTests.source)
        let l = try timerLayer(v)
        l.clock = { clock.wall }
        l.mediaClock = { clock.media }
        v.runtime.set("deadline", .double(clock.wall + 599.9))
        v.updateNow()
        show(v)
        XCTAssertEqual(l.painter.drawnShare, 0.99)
        XCTAssertFalse(l.moving, "the ring holds still")
        XCTAssertNil(l.emitter?.animation(forKey: "birthRate"))
        XCTAssertTrue(l.painter.isRunning, "the painter wakes for the colour steps and the end of the hold")

        let short = try view("""
        state deadline = 0
        VStack { FireTimer(deadline: deadline, timeout: 100, colors: ["white"]).id("timer") }
        """)
        let s = try timerLayer(short)
        s.clock = { clock.wall }
        s.mediaClock = { clock.media }
        short.runtime.set("deadline", .double(clock.wall + 99.6))
        short.updateNow()
        show(short)
        XCTAssertEqual(s.painter.drawnShare, 0.99)
        XCTAssertFalse(s.moving)
        XCTAssertTrue(s.painter.isRunning)

        clock.advance(0.3)
        s.painter.tickNow()
        var drained = false
        DispatchQueue.main.async { drained = true }
        spin(5) { drained }
        XCTAssertTrue(drained)
        XCTAssertFalse(s.moving)

        clock.advance(0.3)
        s.painter.tickNow()
        spin(5) { s.moving }
        XCTAssertTrue(s.moving, "the ring starts moving once the first 1 % has passed")
        XCTAssertTrue(s.painter.isRunning)
        XCTAssertNil(s.wakeAt)
        let births = try XCTUnwrap(s.emitter?.animation(forKey: "birthRate"))
        XCTAssertEqual(births.duration, 99, accuracy: 0.001)
    }

    func testInfiniteDeadlineDrawsTheStaticNinetyNinePercentRing() throws {
        let v = try view(FireTimerTests.source, state: ["deadline": .double(.infinity)], shown: true)
        let l = try timerLayer(v)
        XCTAssertEqual(l.painter.drawnShare, 0.99)
        XCTAssertFalse(l.painter.isRunning)
        XCTAssertNil(l.wakeAt)
        XCTAssertTrue(l.emitter?.isHidden ?? true)
        XCTAssertEqual(l.disc.backgroundColor, LoomTheme.light.colors["green"])
    }

    func testPastDeadlineDrawsNoRingAndReportsHalfAndTimeoutOnce() throws {
        var events: [String] = []
        let v = try view(FireTimerTests.source, state: ["deadline": .double(Date().timeIntervalSince1970 - 10)])
        v.onEmit = { name, args in if name == "timer", case let .string(s)? = args.first { events.append(s) } }
        let l = try timerLayer(v)
        XCTAssertEqual(l.painter.drawnShare, 0)
        XCTAssertNil(l.stroke.contents, "legacy's zero-length arc strokes nothing")
        XCTAssertTrue(l.emitter?.isHidden ?? true)
        spin(0.1)
        XCTAssertEqual(events, [], "off-window timers report nothing, as legacy's paused display link")
        show(v)
        spin(0.5) { events.count == 2 }
        XCTAssertEqual(Set(events), ["half", "timeout"])
        v.updateNow()
        spin(0.1)
        XCTAssertEqual(events.count, 2)
    }

    func testTimeoutIsReportedWhenTheRingEmpties() throws {
        var events: [String] = []
        let v = try view("""
        state deadline = 0
        VStack { FireTimer(deadline: deadline, timeout: 0.4, colors: ["white"]).id("timer").onChange { emit("timer", newValue) } }
        """, state: ["deadline": .double(Date().timeIntervalSince1970 + 0.3)], shown: true)
        v.onEmit = { name, args in if name == "timer", case let .string(s)? = args.first { events.append(s) } }
        let l = try timerLayer(v)
        XCTAssertEqual(events, [])
        spin(1) { events.contains("timeout") }
        XCTAssertEqual(events, ["half", "timeout"])
        spin(0.1)
        XCTAssertFalse(l.painter.isRunning)
        XCTAssertEqual(l.painter.drawnShare, 0)
    }

    func testNoDeadlineDrawsOnlyTheDisc() throws {
        let v = try view(FireTimerTests.source)
        let l = try timerLayer(v)
        XCTAssertNil(l.arcLayer, "a disc-only timer creates no ring layers")
        XCTAssertEqual(l.sublayers?.count, 1)
        XCTAssertFalse(l.disc.isHidden)
        XCTAssertEqual(l.disc.backgroundColor, LoomTheme.light.colors["green"])
        v.runtime.set("deadline", .double(Date().timeIntervalSince1970 - 10))
        v.updateNow()
        let red = try XCTUnwrap(LoomTheme.light.colors["red"]).components ?? []
        let disc = l.disc.backgroundColor?.components ?? []
        XCTAssertEqual(disc.count, red.count)
        for (a, b) in zip(disc, red) { XCTAssertEqual(a, b, accuracy: 0.002) }
    }

    func testPausingFreezesTheRingAndSparksAndPushesTheDeadlineBack() throws {
        var wall: Double = 1_700_000_000
        let v = try view(FireTimerTests.source, state: ["deadline": .double(wall + 300)], shown: false)
        let l = try timerLayer(v)
        l.clock = { wall }
        show(v)
        XCTAssertTrue(l.painter.isRunning)
        let before = l.remaining(at: wall)
        v.runtime.set("paused", .bool(true))
        v.updateNow()
        XCTAssertFalse(l.painter.isRunning)
        XCTAssertEqual(l.emitter?.speed, 0)
        XCTAssertNil(l.emitter?.animation(forKey: "birthRate"))
        let frozen = l.currentShare
        wall += 0.3
        XCTAssertEqual(l.currentShare, frozen)
        v.runtime.set("paused", .bool(false))
        v.updateNow()
        XCTAssertTrue(l.painter.isRunning)
        XCTAssertEqual(l.emitter?.speed, 1)
        XCTAssertEqual(l.remaining(at: wall), before, accuracy: 0.0001, "the pause pushed the deadline back")
        XCTAssertNotNil(l.emitter?.animation(forKey: "birthRate"))
    }

    func testPausedLegacySparksKeepTheirFrameSubscriptionWhileVisible() throws {
        let now = Date().timeIntervalSince1970
        let source = FireTimerTests.source.replacingOccurrences(of: "paused: paused", with: "paused: paused, sparksWhilePaused: true")
        let v = try view(source, state: ["deadline": .double(now + 300)], shown: true, trust: .app)
        let l = try timerLayer(v)
        let sparks = try XCTUnwrap(l.legacySparks)
        XCTAssertNil(l.emitter)
        XCTAssertEqual(v.frameClock?.subscriberCount, 1)

        v.runtime.set("paused", .bool(true))
        v.updateNow()
        let heldShare = l.currentShare
        XCTAssertFalse(l.painter.isRunning)
        XCTAssertTrue(l.legacySparks === sparks)
        XCTAssertEqual(v.frameClock?.subscriberCount, 1)
        spin(0.1)
        XCTAssertEqual(l.currentShare, heldShare)

        v.runtime.set("paused", .bool(false))
        v.updateNow()
        XCTAssertTrue(l.painter.isRunning)
        XCTAssertTrue(l.legacySparks === sparks)
        XCTAssertEqual(v.frameClock?.subscriberCount, 1)

        v.isHidden = true
        XCTAssertNil(l.legacySparks)
        XCTAssertEqual(v.frameClock?.subscriberCount, 0)
    }

    func testLongInitialClampKeepsTheSparkSurfaceAcrossQuickMenuChanges() throws {
        let now = Date().timeIntervalSince1970
        let source = FireTimerTests.source
            .replacingOccurrences(of: "state paused = false", with: "state paused = false\nstate betaSparks = true")
            .replacingOccurrences(of: "paused: paused", with: "paused: paused, sparksWhilePaused: betaSparks")
        let v = try view(source, state: ["deadline": .double(now + 1000), "timeout": .double(1000)], shown: true, trust: .app)
        let l = try timerLayer(v)
        var time = now
        l.clock = { time }
        let original = try XCTUnwrap(l.legacySparks)
        let frameClock = try XCTUnwrap(v.frameClock)
        XCTAssertTrue(l.holding)
        XCTAssertEqual(frameClock.subscriberCount, 1)
        frameClock.deliver(1)
        let raster = try XCTUnwrap(original.layer.contents as! CGImage?)

        time += 0.2
        v.runtime.set("paused", .bool(true))
        v.updateNow()
        frameClock.deliver(1.2)

        time += 0.1
        v.runtime.set("deadline", .double(now + 1000.1))
        v.runtime.set("paused", .bool(false))
        v.updateNow()
        frameClock.deliver(1.3)
        XCTAssertTrue(l.holding)
        XCTAssertEqual(l.currentShare, 0.99)
        XCTAssertTrue(l.legacySparks === original)
        XCTAssertTrue(original.layer.contents as! CGImage? === raster)
        XCTAssertEqual(frameClock.subscriberCount, 1)

        v.runtime.set("betaSparks", .bool(false))
        v.updateNow()
        XCTAssertTrue(l.holding)
        XCTAssertNil(l.legacySparks)
        XCTAssertEqual(frameClock.subscriberCount, 0)
        v.runtime.set("betaSparks", .bool(true))
        v.updateNow()
        let replacement = try XCTUnwrap(l.legacySparks)
        XCTAssertFalse(replacement === original)
        XCTAssertEqual(frameClock.subscriberCount, 1)

        frameClock.deliver(1.4)
        let clamped = try XCTUnwrap(replacement.layer.contents as! CGImage?)
        time += 11
        frameClock.deliver(12.4)
        XCTAssertLessThan(l.currentShare, 0.99)
        XCTAssertFalse(replacement.layer.contents as! CGImage? === clamped)
    }

    func testLegacyParticleUsesQuadraticFadeAndLegacyVelocityAndLifetime() throws {
        let sparks = FireTimerSparks()
        let head = CGPoint(x: 10, y: 10)
        let random: (UInt32) -> UInt32 = { $0 == 140 ? 40 : 60 }
        sparks.advance(time: 1000, head: head, angle: 0, random: random, speedRandom: { 0 })
        let first = try XCTUnwrap(sparks.particles.first)
        XCTAssertEqual(first.position, head)
        XCTAssertEqual(first.velocity.dx, 0, accuracy: 0.0001)
        XCTAssertEqual(first.velocity.dy, -6, accuracy: 0.0001)
        XCTAssertEqual(first.lifetime, 1)
        XCTAssertEqual(first.opacity(at: 1000.25), 0.5625)
        XCTAssertEqual(first.opacity(at: 1000.5), 0.25)

        sparks.advance(time: 1000.05, head: head, angle: 0, random: random, speedRandom: { UInt32.max })
        XCTAssertEqual(sparks.particles.first?.position.y ?? 0, 9.7, accuracy: 0.0001)
        XCTAssertEqual(sparks.particles.last?.velocity.dy ?? 0, -7.2, accuracy: 0.0001)

        sparks.advance(time: 1001.01, head: head, angle: 0, random: random, speedRandom: { 0 })
        XCTAssertFalse(sparks.particles.contains { $0.birth == first.birth })
    }

    func testUnchangedValuesKeepTheRunningAnimations() throws {
        let now = Date().timeIntervalSince1970
        let v = try view(FireTimerTests.source, state: ["deadline": .double(now + 300)], shown: true)
        let l = try timerLayer(v)
        let first = l.emitter?.animation(forKey: "emitterPosition")
        XCTAssertNotNil(first)
        v.runtime.set("timeout", .int(600))
        v.updateNow()
        XCTAssertTrue(l.emitter?.animation(forKey: "emitterPosition") === first)
        v.runtime.set("deadline", .double(now + 200))
        v.updateNow()
        XCTAssertFalse(l.emitter?.animation(forKey: "emitterPosition") === first)
    }

    func testSparksFollowTheHeadIntoTheGap() throws {
        let now = Date().timeIntervalSince1970
        let v = try view(FireTimerTests.source, state: ["deadline": .double(now + 450)])
        let l = try timerLayer(v)
        l.clock = { now }
        show(v)
        let em = try XCTUnwrap(l.emitter)
        XCTAssertEqual(em.emitterCells?.first?.birthRate, 60)
        XCTAssertEqual(em.emitterCells?.first?.emissionRange ?? 0, 140 * .pi / 180, accuracy: 0.0001)
        XCTAssertEqual(em.emitterCells?.first?.scale ?? 0, 1.15 / 16, accuracy: 0.0001)
        let follow = try XCTUnwrap(em.animation(forKey: "emitterPosition") as? CAKeyframeAnimation)
        XCTAssertEqual(follow.duration, 450, accuracy: 0.001)
        let box = try XCTUnwrap(follow.path?.boundingBoxOfPath)
        XCTAssertEqual(box.maxX, 24.5 + 20.5, accuracy: 0.05)
        XCTAssertEqual(box.minY, 4, accuracy: 0.05)
        let turn = try XCTUnwrap(em.animation(forKey: "emitterCells.spark.emissionLongitude") as? CABasicAnimation)
        let head = FireTimerLayer.angle(FireTimerLayer.share(l.remaining(at: now), timeout: 600))
        XCTAssertEqual(turn.fromValue as? CGFloat ?? 0, FireTimerLayer.longitude(head), accuracy: 0.0001)
        XCTAssertEqual(FireTimerLayer.longitude(0), -.pi / 3, accuracy: 0.0001, "tangent into the gap turned 30 degrees, legacy's -40...+99 fan")
        let spark = em.value(forKeyPath: "emitterCells.spark.color") as! CGColor
        XCTAssertEqual(spark, l.disc.backgroundColor, "the sparks take the ring's colour")
    }

    func testColorShadesMatchTGUIKitDarkerAndLighter() {
        let theme = LoomTheme.light
        let red = NSColor(cgColor: theme.colors["red"]!)!.usingColorSpace(.deviceRGB)!
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        red.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        XCTAssertEqual(theme.colorOrNil(.token("red.darker")), NSColor(hue: h, saturation: s, brightness: b * 0.85, alpha: a).cgColor)
        XCTAssertEqual(theme.colorOrNil(.token("red.lighter")), NSColor(hue: h, saturation: s, brightness: b * 1.15, alpha: a).cgColor)
        XCTAssertNil(theme.colorOrNil(.token("nope.darker")))
        XCTAssertNil(theme.colorOrNil(.token("red.dark")))
    }

    func testShortTimersStepTheColourEverySecondLikeLegacy() throws {
        let now = Date().timeIntervalSince1970
        let v = try view("""
        state deadline = 0
        VStack { FireTimer(deadline: deadline, timeout: 20, colors: ["green", "orange", "red"], disc: 36).id("timer") }
        """, state: ["deadline": .double(now + 15)], shown: true)
        let l = try timerLayer(v)
        let k = try XCTUnwrap(l.key)
        let palette = FireTimerLayer.Palette(k.colors)
        XCTAssertTrue(l.disc.animationKeys()?.isEmpty ?? true, "no keyframe track: the painter steps the colour")
        var slow = k
        slow.timeout = 200
        let plan = FireTimerPainter.Plan(geometry: FireTimerLayer.geometry(k.size, lineWidth: 2), lineWidth: 2, scale: 1, space: LoomRasterSpace.sRGB, remaining: 150, begin: 0, wall: 100.4, key: slow, palette: palette)
        XCTAssertEqual(try XCTUnwrap(plan.delay(at: 0)), 0.601, accuracy: 0.0001, "the ring repaints on the next whole second, when the colour steps")
        let first = try XCTUnwrap(l.disc.backgroundColor)
        let wallBefore = Date().timeIntervalSince1970
        spin(5) { l.disc.backgroundColor != first }
        let stepped = try XCTUnwrap(l.disc.backgroundColor)
        let wallAfter = Date().timeIntervalSince1970
        XCTAssertNotEqual(stepped, first)
        let expected = (Int(wallBefore.rounded(.down))...Int(wallAfter.rounded(.down))).map {
            FireTimerLayer.color(k, palette, wall: Double($0))
        }
        XCTAssertTrue(expected.contains(stepped))
        XCTAssertEqual(l.emitter?.value(forKeyPath: "emitterCells.spark.color") as! CGColor, stepped)
    }

    func testNoDisplayLinkOrFrameClockWhileCounting() throws {
        let now = Date().timeIntervalSince1970
        let v = try view(FireTimerTests.source, state: ["deadline": .double(now + 300)], shown: true)
        XCTAssertTrue(try timerLayer(v).painter.isRunning)
        XCTAssertFalse(v.frameClockRunning)
    }

    func testFireTimerViewHasFireTimerControlsAPI() throws {
        let timer = LoomFireTimerView(frame: NSRect(x: 0, y: 0, width: 45, height: 45))
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        host.addSubview(timer)
        show(host)
        var values: [CGFloat] = []
        var half = 0, timeout = 0
        timer.updateValue = { values.append($0) }
        timer.reachedHalf = { half += 1 }
        timer.reachedTimeout = { timeout += 1 }
        let startWall = Date().timeIntervalSince1970
        let deadline = startWall + 0.5
        timer.update(color: .white, timeout: 0.6, deadlineTimestamp: deadline, lineWidth: 2)
        let endWall = Date().timeIntervalSince1970
        XCTAssertEqual(timer.timer.arcLayer?.frame, CGRect(x: 1, y: 1, width: 44, height: 44))
        let initialValue = try XCTUnwrap(values.last)
        XCTAssertGreaterThanOrEqual(initialValue, FireTimerLayer.share(max(0, deadline - endWall), timeout: 0.6) - 0.001)
        XCTAssertLessThanOrEqual(initialValue, FireTimerLayer.share(max(0, deadline - startWall), timeout: 0.6) + 0.001)
        XCTAssertTrue(timer.isCounting)
        spin(5) { timeout > 0 }
        XCTAssertEqual(half, 1)
        XCTAssertEqual(timeout, 1)
        XCTAssertEqual(values.last, 0)
        XCTAssertGreaterThan(values.count, 2)
        XCTAssertFalse(timer.isCounting)

        timer.update(color: .white, timeout: 30, deadlineTimestamp: nil)
        spin(5) { timer.timer.painter.drawnShare == 0.99 }
        XCTAssertEqual(timer.timer.painter.drawnShare, 0.99, "a ring already on screen repaints off the main thread")
        XCTAssertFalse(timer.timer.painter.isRunning)

        var wall: Double = 1_700_000_000
        timer.timer.clock = { wall }
        timer.update(color: .white, timeout: 30, deadlineTimestamp: wall + 15)
        timer.isPaused = true
        XCTAssertFalse(timer.timer.painter.isRunning)
        XCTAssertFalse(timer.isCounting)
        wall += 0.2
        timer.isPaused = false
        XCTAssertEqual(timer.timer.remaining(at: wall), 15, accuracy: 0.0001)
        timer.updateColor(.red)
        XCTAssertEqual(timer.timer.key?.colors, [NSColor.red.cgColor])
        XCTAssertTrue(timer.timer.painter.isRunning)
        timer.isHidden = true
        XCTAssertFalse(timer.timer.painter.isRunning)
        XCTAssertFalse(timer.timer.scheduled)
        XCTAssertTrue(FireTimerPainter.idle)
        timer.isHidden = false
        XCTAssertTrue(timer.timer.painter.isRunning)
        timer.stop()
        XCTAssertNil(timer.timer.key)
        XCTAssertFalse(timer.timer.painter.isRunning)
        XCTAssertFalse(timer.timer.scheduled)
        XCTAssertTrue(FireTimerPainter.idle)
        XCTAssertFalse(timer.isCounting)
    }
}
