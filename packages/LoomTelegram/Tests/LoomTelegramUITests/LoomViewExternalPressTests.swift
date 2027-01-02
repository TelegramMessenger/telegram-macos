import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class LoomViewExternalPressTests: XCTestCase {
    private final class FakeGlass: LoomHostedGlass {
        let view = NSView()
        init() { view.wantsLayer = true }
        func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) {}
    }

    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }

    private final class FakeGroup: LoomHostedGlassGroup {
        let view: NSView = FlippedView()
        var placements: [CGRect] = []
        var presses: [(glass: ObjectIdentifier, transform: CATransform3D, spring: LoomSpring?)] = []
        init() { view.wantsLayer = true }
        func add(_ glass: LoomHostedGlass) { view.addSubview(glass.view) }
        func remove(_ glass: LoomHostedGlass) { glass.view.removeFromSuperview() }
        func setOrder(_ glasses: [LoomHostedGlass]) -> Bool {
            view.subviews = glasses.map(\.view)
            return true
        }
        func place(_ glass: LoomHostedGlass, frame: CGRect, transition: LoomGlassTransition?) -> [CALayer] {
            glass.view.frame = frame
            placements.append(frame)
            return [glass.view.layer].compactMap { $0 }
        }
        func press(_ glass: LoomHostedGlass, transform: CATransform3D, spring: LoomSpring?) {
            presses.append((ObjectIdentifier(glass), transform, spring))
        }
        func layout(size: CGSize) { view.frame = CGRect(origin: .zero, size: size) }
    }

    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private let source = """
    ZStack(alignment: .topLeading) {
        HStack(spacing: 0) {
            ZStack {}.frame(width: 40, height: 40).glass(radius: 20, interactive: true).id("glass.voice")
        }.padding(leading: 30, top: 50)
        HStack(spacing: 0) {
            ZStack {}.frame(width: 200, height: 40).glass(radius: 20, interactive: true).id("glass.text")
        }.padding(leading: 80, top: 50)
        HStack(spacing: 0) {
            ZStack { Rect().fill("accent") }.frame(width: 40, height: 40).animation(0.2).id("content.press")
        }.padding(leading: 300, top: 50)
    }.frame(width: 400, height: 300).glassGroup(spacing: 5).id("group")
    """

    private func makeView(prefix: String = "") throws -> any LoomPageView {
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.makeGlass = { _ in FakeGlass() }
        context.makeGlassGroup = { _ in FakeGroup() }
        let frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        let text = prefix.isEmpty ? source : "ZStack(alignment: .topLeading) {\n" + prefix + "\n" + source + "\n}"
        let document = try LoomCompiler.compile(text, prelude: LoomPrelude.telegram)
        let view = LoomPlatformView.openPage(document: try Document(data: document.encoded()), context: context, frame: frame, rendersInitially: false)
        return mountTestView(view, windows: &windows, adoptingBacking: true)
    }

    private func slot(_ view: any LoomPageView, _ id: String) throws -> LoomHostedGlassSlot {
        try XCTUnwrap(XCTUnwrap(view.glassLayer(id: id), id).surface?.hostedGlass, id)
    }

    func testExternalPressReachesTheGroupMemberWithLegacySprings() throws {
        let view = try makeView()
        let member = try slot(view, "glass.voice")
        let group = try XCTUnwrap(member.group?.group as? FakeGroup)
        XCTAssertTrue(view.isGlassGrouped(id: "glass.voice"))
        let placed = member.placed
        let placements = group.placements.count

        let down = LoomPlatformView.glassPressTransform(size: CGSize(width: 40, height: 40), stretch: .zero)
        XCTAssertEqual(down.m11, 1.1, accuracy: 0.000001)
        XCTAssertTrue(view.pressGlass(id: "glass.voice", transform: down, motion: .liftOn))
        let pressed = try XCTUnwrap(group.presses.last)
        XCTAssertEqual(pressed.glass, ObjectIdentifier(member.glass))
        XCTAssertEqual(pressed.spring, .liftOn)
        XCTAssertEqual(pressed.transform.m11, down.m11, accuracy: 0.000001)

        let stretch = LoomPlatformView.glassPressTransform(size: CGSize(width: 40, height: 40), stretch: CGPoint(x: 12, y: -4))
        XCTAssertTrue(view.pressGlass(id: "glass.voice", transform: stretch, motion: .immediate))
        XCTAssertNil(try XCTUnwrap(group.presses.last).spring)
        XCTAssertNotEqual(stretch.m41, 0)

        view.updateNow()
        XCTAssertEqual(member.placed, placed)
        XCTAssertEqual(group.placements.count, placements)

        XCTAssertTrue(view.pressGlass(id: "glass.voice", transform: nil, motion: .liftOff))
        let released = try XCTUnwrap(group.presses.last)
        XCTAssertTrue(CATransform3DIsIdentity(released.transform))
        XCTAssertEqual(released.spring, .liftOff)
        XCTAssertNil(member.pressTransform)

        let count = group.presses.count
        XCTAssertTrue(view.pressGlass(id: "glass.voice", transform: nil, motion: .liftOff))
        XCTAssertEqual(group.presses.count, count)
    }

    func testExternalPressOnlyTouchesTheNamedMember() throws {
        let view = try makeView()
        let voice = try slot(view, "glass.voice")
        let text = try slot(view, "glass.text")
        let group = try XCTUnwrap(voice.group?.group as? FakeGroup)
        XCTAssertTrue(view.pressGlass(id: "glass.text", transform: LoomPlatformView.glassPressTransform(size: CGSize(width: 40, height: 40), stretch: .zero), motion: .liftOn))
        XCTAssertEqual(group.presses.map(\.glass), [ObjectIdentifier(text.glass)])
        XCTAssertNil(voice.pressTransform)
        XCTAssertFalse(view.pressGlass(id: "missing", transform: nil, motion: .immediate))
        XCTAssertTrue(view.pressGlass(id: "glass.text", transform: nil, motion: .liftOff))
    }

    func testExternalPressPrefersTheGlassOverAnEarlierElementWithTheSameId() throws {
        let view = try makeView(prefix: """
        Rect().frame(width: 40, height: 40).margin(leading: 30, top: 50).id("glass.voice")
        """)
        let member = try slot(view, "glass.voice")
        let group = try XCTUnwrap(member.group?.group as? FakeGroup)
        let press = LoomPlatformView.glassPressTransform(size: CGSize(width: 40, height: 40), stretch: CGPoint(x: 12, y: 0))
        XCTAssertTrue(view.pressGlass(id: "glass.voice", transform: press, motion: .liftOn))
        XCTAssertEqual(group.presses.map(\.glass), [ObjectIdentifier(member.glass)])
        XCTAssertNotNil(member.pressTransform)
        XCTAssertTrue(view.pressGlass(id: "glass.voice", transform: nil, motion: .liftOff))
        XCTAssertNil(member.pressTransform)
    }

    private func target(_ layer: CALayer) throws -> CATransform3D {
        try XCTUnwrap((layer.animation(forKey: LoomGlassTouch.key) as? CABasicAnimation)?.toValue as? NSValue).caTransform3DValue
    }

    func testExternalPressOnPlainContentTransformsItsLayer() throws {
        let view = try makeView()
        let layer = try XCTUnwrap(view.attachmentLayer(id: "content.press"))
        let press = LoomPlatformView.glassPressTransform(size: CGSize(width: 40, height: 40), stretch: .zero)
        XCTAssertTrue(view.pressGlass(id: "content.press", transform: press, motion: .immediate))
        var anchored = press
        anchored.m41 += (layer.anchorPoint.x - 0.5) * 40 * (press.m11 - 1)
        anchored.m42 += (layer.anchorPoint.y - 0.5) * 40 * (press.m22 - 1)
        XCTAssertTrue(CATransform3DEqualToTransform(try target(layer), anchored))
        XCTAssertTrue(view.pressGlass(id: "content.press", transform: nil, motion: .immediate))
        XCTAssertTrue(CATransform3DIsIdentity(try target(layer)))
    }

    func testHostedGlassFrameIsThePlacedFrameInViewSpace() throws {
        let view = try makeView()
        view.window?.display()
        let frame = try XCTUnwrap(view.hostedGlassFrame(id: "glass.voice"))
        XCTAssertEqual(frame, CGRect(x: 30, y: 50, width: 40, height: 40))
        XCTAssertNotNil(view.hostedGlassView(id: "glass.voice"))
        XCTAssertNil(view.hostedGlassFrame(id: "missing"))
        view.removeLayerAnimations(id: "glass.voice")
    }
}
