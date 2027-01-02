import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class ButtonContentStateTests: WindowTestCase {
    private static func image(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGImage {
        let ctx = CGContext(data: nil, width: 48, height: 48, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 8, y: 8, width: 32, height: 32))
        return ctx.makeImage()!
    }

    private static let images: [String: CGImage] = ["a": image(1, 0, 0), "b": image(0, 1, 0), "c": image(0, 0, 1)]

    private func makeView(_ source: String, prelude: Bool = true) throws -> any LoomPageView {
        var theme = LoomTheme.light
        theme.images = { ButtonContentStateTests.images[$0] }
        return try makeButtonTestView(source, theme: theme, prelude: prelude ? LoomPrelude.telegram : nil)
    }

    private func contents(_ view: any LoomPageView, _ e: Element) -> CGImage? { displayLayers(view, e).compactMap(\.contents).first.map { $0 as! CGImage } }

    private func centre(_ image: CGImage?) -> [UInt8] {
        guard let image else { return [] }
        var px = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2, width: CGFloat(image.width), height: CGFloat(image.height)))
        return Array(px[0..<3])
    }

    func testHoverAndPressImagesFollowTGUIKitStates() throws {
        let view = try makeView("VStack { ImageButton(image: \"a\", width: 40, height: 40, hoverImage: \"b\", highlightImage: \"c\").onTap { emit(\"tap\") } }")
        let b = try firstElement(view, .button), i = try firstElement(view, .image)
        XCTAssertTrue(contents(view, i) === Self.images["a"])
        view.mouseMoved(with: mouse(.mouseMoved, at: b, in: view))
        XCTAssertTrue(contents(view, i) === Self.images["b"])
        let fade = try XCTUnwrap(displayLayers(view, i).first?.animation(forKey: "contents") as? CABasicAnimation)
        XCTAssertEqual(fade.duration, 0.2, accuracy: 0.0001)
        XCTAssertTrue(fade.fromValue as AnyObject? === Self.images["a"])
        XCTAssertTrue(fade.toValue as AnyObject? === Self.images["b"])
        view.mouseDown(with: mouse(.leftMouseDown, at: b, in: view))
        XCTAssertTrue(contents(view, i) === Self.images["c"])
        view.mouseUp(with: mouse(.leftMouseUp, at: b, in: view))
        XCTAssertTrue(contents(view, i) === Self.images["b"])
        view.mouseExited(with: mouse(.mouseMoved, at: b, in: view, dx: 500))
        XCTAssertTrue(contents(view, i) === Self.images["a"])
    }

    func testAnUpdateWhileHoveredKeepsTheHoverContentAndBackground() throws {
        let view = try makeView("state bg = \"card\"\nVStack { ImageButton(image: \"a\", width: 40, height: 40, background: bg, hover: \"track\", hoverImage: \"b\") }")
        let b = try firstElement(view, .button), i = try firstElement(view, .image)
        view.mouseMoved(with: mouse(.mouseMoved, at: b, in: view))
        view.setAndUpdate("bg", .string("surface"))
        XCTAssertTrue(contents(view, i) === Self.images["b"])
        XCTAssertEqual(displayLayers(view, b).compactMap(\.backgroundColor).first, view.theme.colors["track"])
    }

    func testDisabledAndSelectedButtonsUseTheNormalContent() throws {
        let view = try makeView("VStack { ImageButton(image: \"a\", width: 40, height: 40, background: \"card\", highlight: \"surface\", enabled: false, selected: true, hoverImage: \"b\", highlightImage: \"c\") }")
        let b = try firstElement(view, .button), i = try firstElement(view, .image)
        XCTAssertTrue(contents(view, i) === Self.images["a"])
        XCTAssertEqual(displayLayers(view, b).compactMap(\.backgroundColor).first, view.theme.colors["card"])
        view.mouseMoved(with: mouse(.mouseMoved, at: b, in: view))
        XCTAssertTrue(contents(view, i) === Self.images["a"])
    }

    func testSelectedShowsTheHighlightImageAndIgnoresHover() throws {
        let view = try makeView("VStack { ImageButton(image: \"a\", width: 40, height: 40, selected: true, hoverImage: \"b\", highlightImage: \"c\") }")
        let b = try firstElement(view, .button), i = try firstElement(view, .image)
        XCTAssertTrue(contents(view, i) === Self.images["c"])
        view.mouseMoved(with: mouse(.mouseMoved, at: b, in: view))
        XCTAssertTrue(contents(view, i) === Self.images["c"])
    }

    func testPressTintFillsTheImageAlpha() throws {
        let view = try makeView("VStack { ImageButton(image: \"a\", width: 40, height: 40, tint: \"accent\") }")
        let b = try firstElement(view, .button), i = try firstElement(view, .image)
        XCTAssertEqual(centre(contents(view, i)), [255, 0, 0])
        view.mouseDown(with: mouse(.leftMouseDown, at: b, in: view))
        let accent = try XCTUnwrap(view.theme.colors["accent"]?.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components)
        let tinted = centre(contents(view, i))
        for (c, v) in zip(tinted, accent.prefix(3)) { XCTAssertEqual(Double(c), Double(v) * 255, accuracy: 1.5) }
        view.mouseUp(with: mouse(.leftMouseUp, at: b, in: view))
        XCTAssertEqual(centre(contents(view, i)), [255, 0, 0])
    }

    func testPressTintRecoloursTheTitle() throws {
        let view = try makeView("VStack { TextButton(title: \"Send\", width: 200, height: 40, color: \"accent\", highlightColor: \"red\") }")
        let b = try firstElement(view, .button), t = try firstElement(view, .text)
        let original = try XCTUnwrap(contents(view, t))
        func color() -> CGColor? {
            var style = Style()
            guard var reader = view.runtime.handle?.observe([.string("textLeaf"), .int(Int(t.node)), .string(t.style.id), .int(-1)]), reader.double() != nil else { return nil }
            return reader.readLeaf(into: &style).map { view.theme.color($0.foreground, default: "text") }
        }
        XCTAssertEqual(color(), view.theme.colors["accent"])
        view.mouseDown(with: mouse(.leftMouseDown, at: b, in: view))
        XCTAssertEqual(color(), view.theme.colors["red"])
        XCTAssertFalse(contents(view, t) === original)
        view.mouseUp(with: mouse(.leftMouseUp, at: b, in: view))
        XCTAssertEqual(color(), view.theme.colors["accent"])
    }

    func testStateContentKeepsItsOwnLayer() throws {
        let view = try makeView("VStack { Button { Image(\"a\").hoverImage(\"b\") } }", prelude: false)
        let image = try firstElement(view, .image)
        XCTAssertNotNil(view.attachmentLayer(for: image))
        XCTAssertNotNil(displayLayers(view, image).first { $0.contents != nil })
    }

    func testCursorResolvesOverTheView() throws {
        let view = try makeView("VStack(spacing: 0) { Rect().frame(width: 100, height: 40).cursor(\"pointingHand\"); Rect().frame(width: 100, height: 40).cursor(\"resizeLeftRight\"); Rect().frame(width: 100, height: 40) }", prelude: false)
        var rects: [Element] = []
        view.runtime.root.forEachDescendant { if $0.kind == .rect { rects.append($0) } }
        func at(_ e: Element) -> CGPoint { let r = view.rect(of: e); return CGPoint(x: r.midX, y: r.midY) }
        XCTAssertEqual(view.resolvedCursor(at: at(rects[0])), .pointingHand)
        XCTAssertEqual(view.resolvedCursor(at: at(rects[1])), .resizeLeftRight)
        XCTAssertNil(view.resolvedCursor(at: at(rects[2])))
        XCTAssertNil(LoomPlatformView.cursor(named: "unknown"))
        XCTAssertEqual(LoomPlatformView.cursor(named: "iBeam"), .iBeam)
    }

    func testPressScaledLayersDropEdgeAntialiasingLikeNSViews() throws {
        let view = try makeView("VStack { TextButton(title: \"Send\", width: 200, height: 40, background: \"accent\", radius: 10, scale: 1.03) }")
        let b = try firstElement(view, .button), t = try firstElement(view, .text)
        XCTAssertEqual(displayLayers(view, b).first?.edgeAntialiasingMask, [])
        XCTAssertEqual(displayLayers(view, b).first?.masksToBounds, true)
        XCTAssertEqual(displayLayers(view, t).first?.edgeAntialiasingMask, [.layerLeftEdge, .layerRightEdge, .layerBottomEdge, .layerTopEdge])
    }

    func testChildrenOfAMovedLayerlessStackFollowIt() throws {
        let view = try makeView("state top = false\nVStack(spacing: 0) { if top { Rect().frame(width: 10, height: 30) }; HStack { Rect().frame(width: 20, height: 20).background(.red).id(\"r\") } }", prelude: false)
        let e = try XCTUnwrap(view.element(withId: "r"))
        let y0 = view.rect(of: e).minY
        view.setAndUpdate("top", .bool(true))
        XCTAssertEqual(view.rect(of: e).minY - y0, 15, accuracy: 0.01)
        XCTAssertEqual(view.rect(of: e), view.frame(ofElement: "r"))
    }

    func testStatefulButtonViewIsReleased() throws {
        try assertPressedViewReleased {
            try makeView("VStack { ImageButton(image: \"a\", width: 40, height: 40, hoverImage: \"b\", highlightImage: \"c\", cursor: \"pointingHand\") }")
        }
    }
}
