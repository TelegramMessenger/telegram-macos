import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI
import LoomCompiler
import LoomTelegram

final class ButtonContentStateTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private static func image(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGImage {
        let ctx = CGContext(data: nil, width: 48, height: 48, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 8, y: 8, width: 32, height: 32))
        return ctx.makeImage()!
    }

    private static let images: [String: CGImage] = ["a": image(1, 0, 0), "b": image(0, 1, 0), "c": image(0, 0, 1)]

    private func makeView(_ source: String, prelude: Bool = true) throws -> LoomView {
        let doc = prelude ? try LoomCompiler.compile(source, prelude: LoomPrelude.telegram) : try LoomCompiler.compile(source)
        var theme = LoomTheme.light
        theme.images = { ButtonContentStateTests.images[$0] }
        let view = LoomView(document: try Document(data: doc.encoded()), theme: theme, frame: NSRect(x: 0, y: 0, width: 240, height: 120))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 120), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func first(_ view: LoomView, _ kind: NodeKind) throws -> Element {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.kind == kind { found = $0 } }
        return try XCTUnwrap(found)
    }

    private func mouse(_ type: NSEvent.EventType, at e: Element, in view: LoomView, dx: CGFloat = 0) -> NSEvent {
        let r = view.rect(of: e)
        let p = view.convert(NSPoint(x: r.midX + dx, y: r.midY), to: nil)
        return NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func contents(_ e: Element) -> CGImage? {
        guard let c = (e.renderObject as? CALayer)?.contents else { return nil }
        return (c as! CGImage)
    }

    private func centre(_ image: CGImage?) -> [UInt8] {
        guard let image else { return [] }
        var px = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2, width: CGFloat(image.width), height: CGFloat(image.height)))
        return Array(px[0..<3])
    }

    func testNewPropertiesSurviveTheBinaryRoundTrip() throws {
        let doc = try LoomCompiler.compile("Button { Image(\"a\").hoverImage(\"b\").pressImage(\"c\").hoverTint(.accent).pressTint(.red) }.cursor(\"pointingHand\")")
        let decoded = try Document(data: doc.encoded())
        for key in [PropKey.hoverImage, .pressImage, .hoverTint, .pressTint, .cursor] {
            XCTAssertTrue(decoded.nodes.contains { $0.props.contains { $0.key == key } }, "\(key)")
        }
    }

    func testHoverAndPressImagesFollowTGUIKitStates() throws {
        let view = try makeView("VStack { ImageButton(image: \"a\", width: 40, height: 40, hoverImage: \"b\", highlightImage: \"c\").onTap { emit(\"tap\") } }")
        let b = try first(view, .button), i = try first(view, .image)
        XCTAssertTrue(contents(i) === Self.images["a"])
        view.mouseMoved(with: mouse(.mouseMoved, at: b, in: view))
        XCTAssertTrue(contents(i) === Self.images["b"])
        XCTAssertNotNil((i.renderObject as? CALayer)?.animation(forKey: "contents"))
        view.mouseDown(with: mouse(.leftMouseDown, at: b, in: view))
        XCTAssertTrue(contents(i) === Self.images["c"])
        view.mouseUp(with: mouse(.leftMouseUp, at: b, in: view))
        XCTAssertTrue(contents(i) === Self.images["b"])
        view.mouseExited(with: mouse(.mouseMoved, at: b, in: view, dx: 500))
        XCTAssertTrue(contents(i) === Self.images["a"])
    }

    func testAnUpdateWhileHoveredKeepsTheHoverContentAndBackground() throws {
        let view = try makeView("state bg = \"card\"\nVStack { ImageButton(image: \"a\", width: 40, height: 40, background: bg, hover: \"track\", hoverImage: \"b\") }")
        let b = try first(view, .button), i = try first(view, .image)
        view.mouseMoved(with: mouse(.mouseMoved, at: b, in: view))
        view.runtime.set("bg", .string("surface"))
        view.updateNow()
        XCTAssertTrue(contents(i) === Self.images["b"])
        XCTAssertEqual((b.renderObject as? CALayer)?.backgroundColor, view.theme.colors["track"])
    }

    func testDisabledAndSelectedButtonsUseTheNormalContent() throws {
        let view = try makeView("VStack { ImageButton(image: \"a\", width: 40, height: 40, background: \"card\", highlight: \"surface\", enabled: false, selected: true, hoverImage: \"b\", highlightImage: \"c\") }")
        let b = try first(view, .button), i = try first(view, .image)
        XCTAssertTrue(contents(i) === Self.images["a"])
        XCTAssertEqual((b.renderObject as? CALayer)?.backgroundColor, view.theme.colors["card"])
        view.mouseMoved(with: mouse(.mouseMoved, at: b, in: view))
        XCTAssertTrue(contents(i) === Self.images["a"])
    }

    func testSelectedShowsTheHighlightImageAndIgnoresHover() throws {
        let view = try makeView("VStack { ImageButton(image: \"a\", width: 40, height: 40, selected: true, hoverImage: \"b\", highlightImage: \"c\") }")
        let b = try first(view, .button), i = try first(view, .image)
        XCTAssertTrue(contents(i) === Self.images["c"])
        view.mouseMoved(with: mouse(.mouseMoved, at: b, in: view))
        XCTAssertTrue(contents(i) === Self.images["c"])
    }

    func testPressTintFillsTheImageAlpha() throws {
        let view = try makeView("VStack { ImageButton(image: \"a\", width: 40, height: 40, tint: \"accent\") }")
        let b = try first(view, .button), i = try first(view, .image)
        XCTAssertEqual(centre(contents(i)), [255, 0, 0])
        view.mouseDown(with: mouse(.leftMouseDown, at: b, in: view))
        let accent = try XCTUnwrap(view.theme.colors["accent"]?.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components)
        let tinted = centre(contents(i))
        for (c, v) in zip(tinted, accent.prefix(3)) { XCTAssertEqual(Double(c), Double(v) * 255, accuracy: 1.5) }
        view.mouseUp(with: mouse(.leftMouseUp, at: b, in: view))
        XCTAssertEqual(centre(contents(i)), [255, 0, 0])
    }

    func testPressTintRecoloursTheTitle() throws {
        let view = try makeView("VStack { TextButton(title: \"Send\", width: 200, height: 40, color: \"accent\", highlightColor: \"red\") }")
        let b = try first(view, .button), t = try first(view, .text)
        let layer = try XCTUnwrap(t.renderObject as? TextLayer)
        XCTAssertEqual(layer.color, view.theme.colors["accent"])
        view.mouseDown(with: mouse(.leftMouseDown, at: b, in: view))
        XCTAssertEqual(layer.color, view.theme.colors["red"])
        view.mouseUp(with: mouse(.leftMouseUp, at: b, in: view))
        XCTAssertEqual(layer.color, view.theme.colors["accent"])
    }

    func testStateContentKeepsItsOwnLayer() throws {
        let view = try makeView("VStack { Button { Image(\"a\").hoverImage(\"b\") } }", prelude: false)
        XCTAssertFalse(Flattener.isFlattenable(try first(view, .image)))
        XCTAssertNotNil(try first(view, .image).renderObject as? ImageLayer)
    }

    func testCursorResolvesOverTheView() throws {
        let view = try makeView("VStack(spacing: 0) { Rect().frame(width: 100, height: 40).cursor(\"pointingHand\"); Rect().frame(width: 100, height: 40).cursor(\"resizeLeftRight\"); Rect().frame(width: 100, height: 40) }", prelude: false)
        var rects: [Element] = []
        view.runtime.root.forEachDescendant { if $0.kind == .rect { rects.append($0) } }
        func at(_ e: Element) -> CGPoint { let r = view.frameInRoot(e); return CGPoint(x: r.midX, y: r.midY) }
        XCTAssertEqual(view.elementCursor(at: at(rects[0])), .pointingHand)
        XCTAssertEqual(view.elementCursor(at: at(rects[1])), .resizeLeftRight)
        XCTAssertNil(view.elementCursor(at: at(rects[2])))
        XCTAssertNil(LoomView.cursor(named: "unknown"))
        XCTAssertEqual(LoomView.cursor(named: "iBeam"), .iBeam)
    }

    func testPressScaledLayersDropEdgeAntialiasingLikeNSViews() throws {
        let view = try makeView("VStack { TextButton(title: \"Send\", width: 200, height: 40, background: \"accent\", radius: 10, scale: 1.03) }")
        let b = try first(view, .button), t = try first(view, .text)
        XCTAssertEqual((b.renderObject as? CALayer)?.edgeAntialiasingMask, [])
        XCTAssertEqual((b.renderObject as? CALayer)?.masksToBounds, true)
        XCTAssertEqual((t.renderObject as? CALayer)?.edgeAntialiasingMask, [.layerLeftEdge, .layerRightEdge, .layerBottomEdge, .layerTopEdge])
    }

    func testRoundPixelCenterRoundsHalfPointsUpOnBothAxes() throws {
        let view = try makeView("""
        VStack(spacing: 0) {
            HStack { Rect().frame(width: 16, height: 16).id("floor") }.frame(width: 201, height: 41)
            HStack { Rect().frame(width: 16, height: 16).id("round") }.frame(width: 201, height: 41).pixelCenter("round")
            VStack(alignment: .center) { Rect().frame(width: 91, height: 10); Rect().frame(width: 86, height: 10).id("line") }.pixelCenter("round")
        }
        """, prelude: false)
        var byId: [String: Element] = [:]
        view.runtime.root.forEachDescendant { if !$0.style.id.isEmpty { byId[$0.style.id] = $0 } }
        XCTAssertEqual(byId["floor"]?.frame.origin, CGPoint(x: 92, y: 12))
        XCTAssertEqual(byId["round"]?.frame.origin, CGPoint(x: 93, y: 13))
        XCTAssertEqual(byId["line"]?.frame.minX, 3)
    }

    func testChildrenOfAMovedLayerlessStackFollowIt() throws {
        let view = try makeView("state top = false\nVStack(spacing: 0) { if top { Rect().frame(width: 10, height: 30) }; HStack { Rect().frame(width: 20, height: 20).background(.red).id(\"r\") } }", prelude: false)
        var r: Element?
        view.runtime.root.forEachDescendant { if $0.style.id == "r" { r = $0 } }
        let e = try XCTUnwrap(r)
        let y0 = view.rect(of: e).minY
        view.runtime.set("top", .bool(true))
        view.updateNow()
        XCTAssertEqual(view.rect(of: e).minY - y0, 15, accuracy: 0.01)
        XCTAssertEqual(view.rect(of: e), view.frameInRoot(e))
    }

    func testStatefulButtonViewIsReleased() throws {
        weak var weakView: LoomView?
        autoreleasepool {
            let view = try? makeView("VStack { ImageButton(image: \"a\", width: 40, height: 40, hoverImage: \"b\", highlightImage: \"c\", cursor: \"pointingHand\") }")
            if let view, let b = try? first(view, .button) {
                view.mouseMoved(with: mouse(.mouseMoved, at: b, in: view))
                view.mouseDown(with: mouse(.leftMouseDown, at: b, in: view))
            }
            weakView = view
            windows.forEach { $0.contentView = nil; $0.close() }
            windows = []
        }
        let deadline = Date().addingTimeInterval(5)
        while weakView != nil && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(weakView)
    }
}
