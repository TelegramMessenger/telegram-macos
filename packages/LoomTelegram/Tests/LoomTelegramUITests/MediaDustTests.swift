import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class MediaDustTests: XCTestCase {
    override func setUp() {
        super.setUp()
        LoomFrameClock.assumeVisible = true
        addTeardownBlock { LoomFrameClock.assumeVisible = false }
    }

    func render(_ source: String, state: [String: Value] = [:], window style: NSWindow.StyleMask = [.titled], trust: LoomTrust = .app) throws -> (LoomView, NSWindow) {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, theme: .light, initialState: state, frame: NSRect(x: 0, y: 0, width: 400, height: 300), trust: trust)
        let window = NSWindow(contentRect: view.frame, styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    static let media = """
    state revealed = false
    state wide = false
    VStack(alignment: .leading, spacing: 0) {
        ZStack {
            Rect().fill("#3a6ea5").frame(width: 241, height: 160)
            ZStack {
                HStack(spacing: 0) { Rect().frame(width: wide ? 120 : 101, height: 30) }.cornerRadius(15).background("#000000").id("pill")
            }.pixelCenter("round").particles(style: "spoiler", revealed: revealed).fillWidth().fillHeight().id("dust")
        }.frame(width: 241, height: 160).clip()
    }.padding(20)
    """

    func dust(_ view: LoomView) throws -> LoomMediaDustLayer {
        let e = try XCTUnwrap(view.element(id: "dust"))
        let l = try XCTUnwrap(e.renderObject as? CALayer)
        return try XCTUnwrap(l.sublayers?.compactMap { $0 as? LoomMediaDustLayer }.first)
    }

    func holes(_ d: LoomMediaDustLayer) -> CGPath? {
        (d.mask as? CAShapeLayer)?.path
    }

    func testSpoilerDustCoversTheMediaWithLegacyEmitterSettings() throws {
        let (view, window) = try render(MediaDustTests.media)
        let d = try dust(view)
        XCTAssertEqual(d.frame, CGRect(x: -20, y: -20, width: 281, height: 200))
        XCTAssertEqual(d.emitterSize, CGSize(width: 281, height: 200))
        XCTAssertEqual(d.emitterPosition, CGPoint(x: 140.5, y: 100))
        XCTAssertEqual(d.emitterShape, .rectangle)
        XCTAssertTrue(d.masksToBounds)
        XCTAssertEqual(d.lifetime, 1)
        let cell = try XCTUnwrap(d.emitterCells?.first)
        XCTAssertEqual(cell.birthRate, Float(281 * 200) * 0.02, accuracy: 0.01)
        XCTAssertEqual(cell.lifetime, 8)
        XCTAssertEqual(cell.scale, 0.5)
        XCTAssertEqual(cell.contentsScale, 1.8)
        XCTAssertEqual(cell.alphaRange, 1)
        XCTAssertEqual(cell.color?.alpha, 0)
        XCTAssertEqual((d.value(forKey: "emitterBehaviors") as? [NSObject])?.count, 5)
        XCTAssertEqual((d.value(forKeyPath: "emitterBehaviors.fingerAttractor.radius") as? NSNumber)?.doubleValue, 281)
        XCTAssertEqual((d.value(forKeyPath: "emitterBehaviors.fingerAttractor.falloff") as? NSNumber)?.doubleValue, -140.5)
        XCTAssertNotNil(d.animation(forKey: "emitterBehaviors.randomAttractor0.position"))
        XCTAssertNotNil(d.animation(forKey: "emitterBehaviors.randomAttractor1.falloff"))
        XCTAssertEqual(d.opacity, 1)
        _ = window
    }

    func testChildrenCutRoundedHolesThatFollowTheirFrames() throws {
        let (view, window) = try render(MediaDustTests.media)
        let d = try dust(view)
        let pill = try XCTUnwrap(view.element(id: "pill"))
        XCTAssertEqual(pill.frame.minX, 70, "(241 - 101) / 2 rounds to the nearest point like TGUIKit center()")
        let path = try XCTUnwrap(holes(d))
        let centre = CGPoint(x: 20 + 70 + 50, y: 20 + 65 + 15)
        XCTAssertFalse(path.contains(centre, using: .evenOdd), "no dust under the pill")
        XCTAssertTrue(path.contains(CGPoint(x: 20 + 70 + 2, y: 20 + 65 + 2), using: .evenOdd), "the pill's rounded corner keeps dust")
        XCTAssertTrue(path.contains(CGPoint(x: 10, y: 10), using: .evenOdd), "dust beyond the media edge")
        view.runtime.set("wide", .bool(true))
        view.updateNow()
        let wider = try XCTUnwrap(holes(d))
        XCTAssertFalse(wider.contains(CGPoint(x: 20 + 61 + 2 + 15, y: centre.y), using: .evenOdd), "the hole follows the resized pill")
        XCTAssertTrue(wider.contains(CGPoint(x: 20 + 60, y: centre.y), using: .evenOdd))
        _ = window
    }

    func testRevealFadesOutThenFreezesAndHidingFadesBackIn() throws {
        let savedSchedule = LoomMediaDustLayer.scheduleRevealFreeze
        var scheduled: [(TimeInterval, () -> Void)] = []
        LoomMediaDustLayer.scheduleRevealFreeze = { delay, work in scheduled.append((delay, work)) }
        defer { LoomMediaDustLayer.scheduleRevealFreeze = savedSchedule }
        let (view, window) = try render(MediaDustTests.media, window: [.borderless])
        let d = try dust(view)
        XCTAssertEqual(d.speed, 1, "a window that can't become key plays the dust, as WindowKeyObserver.isKey")
        view.runtime.set("revealed", .bool(true))
        view.updateNow()
        let out = try XCTUnwrap(d.animation(forKey: "opacity") as? CABasicAnimation)
        XCTAssertEqual(out.duration, 0.3)
        XCTAssertEqual(out.timingFunction, CAMediaTimingFunction(name: .linear))
        XCTAssertEqual(d.opacity, 0)
        XCTAssertEqual(d.speed, 1)
        XCTAssertEqual(scheduled.count, 1)
        XCTAssertEqual(scheduled[0].0, LoomMediaDustLayer.revealDuration + 0.05, accuracy: 0.0001)
        scheduled[0].1()
        XCTAssertEqual(d.speed, 0, "frozen once faded out")
        view.runtime.set("revealed", .bool(false))
        view.updateNow()
        XCTAssertEqual(d.speed, 1)
        let back = try XCTUnwrap(d.animation(forKey: "opacity") as? CABasicAnimation)
        XCTAssertEqual(back.duration, 0.4)
        XCTAssertEqual(back.timingFunction, CAMediaTimingFunction(name: .linear))
        XCTAssertEqual(d.opacity, 1)
        _ = window
    }

    func testHidingAgainBeforeTheFadeEndsKeepsItPlaying() throws {
        let savedSchedule = LoomMediaDustLayer.scheduleRevealFreeze
        var scheduled: [() -> Void] = []
        LoomMediaDustLayer.scheduleRevealFreeze = { _, work in scheduled.append(work) }
        defer { LoomMediaDustLayer.scheduleRevealFreeze = savedSchedule }
        let (view, window) = try render(MediaDustTests.media, window: [.borderless])
        let d = try dust(view)
        view.runtime.set("revealed", .bool(true))
        view.updateNow()
        view.runtime.set("revealed", .bool(false))
        view.updateNow()
        XCTAssertEqual(scheduled.count, 1)
        scheduled[0]()
        XCTAssertEqual(d.speed, 1)
        XCTAssertEqual(d.opacity, 1)
        _ = window
    }

    func testCreatedRevealedIsInvisibleAndFrozenWithoutAnimation() throws {
        let (view, window) = try render(MediaDustTests.media, state: ["revealed": .bool(true)], window: [.borderless])
        let d = try dust(view)
        XCTAssertEqual(d.opacity, 0)
        XCTAssertEqual(d.speed, 0)
        XCTAssertNil(d.animation(forKey: "opacity"))
        _ = window
    }

    func testDustFreezesWhileTheWindowIsNotKey() throws {
        let (view, window) = try render(MediaDustTests.media)
        let d = try dust(view)
        XCTAssertEqual(d.speed, 0, "a titled window that is not key")
        view.renderer.dustFrozen = false
        XCTAssertEqual(d.speed, 1)
        view.renderer.dustFrozen = true
        XCTAssertEqual(d.speed, 0)
        _ = window
    }

    func testPlainParticlesStayAPlainEmitterAndSwitchingStylesReplacesTheLayer() throws {
        let source = """
        state spoiler = false
        ZStack { Text("a") }.frame(width: 100, height: 100).particles(style: spoiler ? "spoiler" : "", birthRate: 5).id("p")
        """
        let (view, window) = try render(source)
        let e = try XCTUnwrap(view.element(id: "p"))
        let l = try XCTUnwrap(e.renderObject as? CALayer)
        XCTAssertEqual(l.sublayers?.filter { $0 is CAEmitterLayer }.count, 1)
        XCTAssertFalse(l.sublayers?.contains { $0 is LoomMediaDustLayer } ?? true)
        view.runtime.set("spoiler", .bool(true))
        view.updateNow()
        XCTAssertEqual(l.sublayers?.filter { $0 is CAEmitterLayer }.count, 1)
        XCTAssertTrue(l.sublayers?.contains { $0 is LoomMediaDustLayer } ?? false)
        _ = window
    }

    func testUntrustedDocumentsCapTheLiveParticles() throws {
        let (view, window) = try render(MediaDustTests.media, trust: .untrusted)
        let cell = try XCTUnwrap(dust(view).emitterCells?.first)
        XCTAssertEqual(cell.birthRate * cell.lifetime, 300, accuracy: 0.01)
        _ = window
    }

    func testRoundCentredZStackRoundsAndPlainPixelCentreKeepsFlooring() throws {
        let (view, window) = try render("""
        VStack(alignment: .leading, spacing: 0) {
            ZStack { Rect().frame(width: 101, height: 31).id("r") }.pixelCenter("round").frame(width: 240, height: 160)
            ZStack { Rect().frame(width: 101, height: 31).id("f") }.pixelCenter().frame(width: 240, height: 160)
        }
        """)
        let r = try XCTUnwrap(view.element(id: "r"))
        let f = try XCTUnwrap(view.element(id: "f"))
        XCTAssertEqual(r.frame.origin, CGPoint(x: 70, y: 65))
        XCTAssertEqual(f.frame.origin, CGPoint(x: 69, y: 64), "pixelCenter() alone leaves a ZStack flooring to whole points")
        _ = window
    }

    func testUltraDarkMaterialKeepsTheSystemGroup() throws {
        let (view, window) = try render("ZStack { Text(\"a\") }.frame(width: 120, height: 30).backdrop(material: \"ultraDark\").cornerRadius(15).id(\"m\")")
        let e = try XCTUnwrap(view.element(id: "m"))
        let l = try XCTUnwrap(e.renderObject as? LoomLayer)
        let m = try XCTUnwrap(l.surface?.material)
        XCTAssertEqual(m.key?.material, LoomMaterialTemplates.ultraDarkRaw)
        XCTAssertNotNil(m.backdrop)
        XCTAssertEqual(m.root.cornerRadius, 15)
        XCTAssertEqual(m.tint.backgroundColor?.alpha ?? 0, 0, "no extra tint over the system material")
        _ = window
    }

    func testPreludeMediaSpoilerCutsItsPillsOutOfTheDust() throws {
        let doc = try LoomCompiler.compile("""
        state revealed = false
        ZStack {
            Rect().frame(width: 240, height: 160)
            MediaSpoiler(revealed: revealed) { SensitivePill(title: "Sensitive content", icon: "").id("s") }
        }.frame(width: 240, height: 160).id("m")
        """, prelude: LoomPrelude.telegram, trust: .app)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 240, height: 160), trust: .app)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.updateNow()
        let pill = try XCTUnwrap(view.element(id: "s"))
        XCTAssertEqual(pill.frame.height, 30)
        XCTAssertEqual(pill.frame.minY, 65)
        let pillLayer = try XCTUnwrap(pill.renderObject as? LoomLayer)
        XCTAssertEqual(pillLayer.surface?.material?.key?.material, LoomMaterialTemplates.ultraDarkRaw)
        XCTAssertFalse(pillLayer.masksToBounds, "the material clips itself; a second clip would thin the capsule edge")
        let host = try XCTUnwrap(pillLayer.superlayer)
        let d = try XCTUnwrap(host.sublayers?.compactMap { $0 as? LoomMediaDustLayer }.first)
        let path = try XCTUnwrap(holes(d))
        XCTAssertFalse(path.contains(CGPoint(x: 20 + pill.frame.midX, y: 20 + pill.frame.midY), using: .evenOdd))
        let price = try LoomCompiler.compile("PricePill(amount: 50)", prelude: LoomPrelude.telegram, trust: .app)
        XCTAssertFalse(price.nodes.isEmpty)
        _ = window
    }
}
