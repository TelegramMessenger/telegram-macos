import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomTelegram
@testable import LoomUI

final class MaterialEdgeTests: XCTestCase {
    static let legacyBehaviors = [
        "1. Without edge: the material keeps the template edge: its root takes only the unlabelled cornerRadius, all four corners, and a shape mask stays at contentsScale 1",
        "2. edge: \"material\" is NSVisualEffectView propagating its layer's corner geometry to the material: the root takes the element's resolved radius, curve and masked corners (labelled or unlabelled) and clips, as a layer separate from the element's own clip and mask",
        "3. A capsule or circle shape mask under an edge is a SimpleShapeLayer at the backing scale (PeerCallTooltipStatusView's maskLayer)",
        "4. edge: \"layer\" is `layer.mask = imageLayer` on the effect view (PeerCallActionView): one image mask over the material and the content, no separate material and tint masks",
        "5. Recycled materials return to the template edge",
    ]

    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String, theme: LoomTheme = .light) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), context: LoomUIContext(theme: theme, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func layer(_ view: LoomView, _ id: String) throws -> LoomLayer {
        try XCTUnwrap(view.element(id: id)?.renderObject as? LoomLayer)
    }

    private func circle() -> CGImage {
        let ctx = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        ctx.fillEllipse(in: CGRect(x: 0, y: 0, width: 8, height: 8))
        return ctx.makeImage()!
    }

    func testDefaultMaterialKeepsTheTemplateEdge() throws {
        let view = try makeView("ZStack {}.frame(width: 120, height: 30).backdrop(material: \"light\").cornerRadius(15, curve: \"continuous\").clip().mask(\"capsule\").id(\"m\")")
        let l = try layer(view, "m")
        let m = try XCTUnwrap(l.surface?.material)
        XCTAssertEqual(l.cornerRadius, 15, Self.legacyBehaviors[0])
        XCTAssertEqual(l.cornerCurve, .continuous)
        XCTAssertTrue(l.masksToBounds)
        XCTAssertEqual(m.root.cornerRadius, 0, Self.legacyBehaviors[0])
        XCTAssertEqual(m.root.maskedCorners, LoomCornerRadii.all)
        let shape = try XCTUnwrap(l.mask as? LoomPathLayer)
        XCTAssertEqual(shape.contentsScale, 1, Self.legacyBehaviors[0])
    }

    func testMaterialEdgeRoundsTheMaterialWithTheElementCorners() throws {
        let view = try makeView("state edge = \"material\"\nVStack { ZStack {}.frame(width: 120, height: 30).backdrop(material: \"light\", edge: edge).cornerRadius(15, curve: \"continuous\").mask(\"capsule\").id(\"m\") }")
        let l = try layer(view, "m")
        let m = try XCTUnwrap(l.surface?.material)
        XCTAssertEqual(m.root.cornerRadius, 15, Self.legacyBehaviors[1])
        XCTAssertEqual(m.root.cornerCurve, .continuous, Self.legacyBehaviors[1])
        XCTAssertTrue(m.root.masksToBounds, Self.legacyBehaviors[1])
        XCTAssertFalse(l.masksToBounds)
        XCTAssertTrue(l.sublayers?.first === m.root)
        let shape = try XCTUnwrap(l.mask as? LoomPathLayer)
        XCTAssertEqual(shape.contentsScale, l.contentsScale, Self.legacyBehaviors[2])
        XCTAssertEqual(shape.path?.boundingBox, CGRect(x: 0, y: 0, width: 120, height: 30))
        view.runtime.set("edge", .string(""))
        view.updateNow()
        XCTAssertEqual(m.root.cornerRadius, 0, Self.legacyBehaviors[0])
        XCTAssertEqual((l.mask as? LoomPathLayer)?.contentsScale, 1, Self.legacyBehaviors[0])
    }

    func testMaterialEdgeFollowsPartialAndUnlabelledCorners() throws {
        let view = try makeView("""
        VStack {
            ZStack {}.frame(width: 100, height: 40).backdrop(material: "window", edge: "material").cornerRadius(topLeading: 10, topTrailing: 10).id("top")
            ZStack {}.frame(width: 50, height: 50).backdrop(material: "light", edge: "material").cornerRadius(25).clip().id("round")
        }
        """)
        let top = try layer(view, "top")
        let topMaterial = try XCTUnwrap(top.surface?.material)
        XCTAssertEqual(topMaterial.root.cornerRadius, 10, Self.legacyBehaviors[1])
        XCTAssertNotEqual(top.modelMaskedCorners, LoomCornerRadii.all)
        XCTAssertEqual(topMaterial.root.maskedCorners, top.modelMaskedCorners, Self.legacyBehaviors[1])
        let round = try layer(view, "round")
        let roundMaterial = try XCTUnwrap(round.surface?.material)
        XCTAssertEqual(roundMaterial.root.cornerRadius, 25, Self.legacyBehaviors[1])
        XCTAssertEqual(roundMaterial.root.cornerCurve, .circular)
        XCTAssertEqual(roundMaterial.root.maskedCorners, LoomCornerRadii.all)
    }

    func testLayerEdgeMasksTheWholeElementWithTheImage() throws {
        let image = circle()
        var theme = LoomTheme.light
        theme.images = { $0 == "cut" ? image : nil }
        let view = try makeView("state edge = \"layer\"\nVStack { ZStack { Rect().frame(width: 50, height: 50).color(\"white\").id(\"art\") }.frame(width: 50, height: 50).backdrop(material: \"light\", edge: edge).cornerRadius(25).mask(image: \"cut\").id(\"m\") }", theme: theme)
        let l = try layer(view, "m")
        let m = try XCTUnwrap(l.surface?.material)
        let backdrop = try XCTUnwrap(m.backdrop)
        XCTAssertTrue((l.mask?.contents as AnyObject?) === image, Self.legacyBehaviors[3])
        XCTAssertEqual(l.mask?.bounds.size, CGSize(width: 50, height: 50))
        XCTAssertNil(m.tint.mask, Self.legacyBehaviors[3])
        XCTAssertTrue(backdrop.superlayer === m.root, Self.legacyBehaviors[3])
        XCTAssertEqual(m.root.cornerRadius, 25, Self.legacyBehaviors[1])
        let art = try layer(view, "art")
        var p: CALayer? = art.superlayer
        while let x = p, x !== l { p = x.superlayer }
        XCTAssertTrue(p === l, Self.legacyBehaviors[3])
        view.runtime.set("edge", .string(""))
        view.updateNow()
        XCTAssertNil(l.mask, Self.legacyBehaviors[0])
        XCTAssertTrue((m.tint.mask?.contents as AnyObject?) === image)
        XCTAssertFalse(backdrop.superlayer === m.root)
        view.runtime.set("edge", .string("layer"))
        view.updateNow()
        XCTAssertTrue((l.mask?.contents as AnyObject?) === image, Self.legacyBehaviors[3])
        XCTAssertNil(m.tint.mask)
        XCTAssertTrue(backdrop.superlayer === m.root)
    }

    func testRecycledMaterialReturnsToTheTemplateEdge() throws {
        let view = try makeView("""
        state a = true
        VStack {
            if a { ZStack {}.frame(width: 100, height: 40).backdrop(material: "window", edge: "material").cornerRadius(topLeading: 10).id("a") }
            if !a { ZStack {}.frame(width: 100, height: 40).backdrop(material: "window").cornerRadius(10).id("b") }
        }
        """)
        let first = try XCTUnwrap(try layer(view, "a").surface?.material)
        XCTAssertNotEqual(first.root.maskedCorners, LoomCornerRadii.all)
        view.runtime.set("a", .bool(false))
        view.updateNow()
        let second = try XCTUnwrap(try layer(view, "b").surface?.material)
        XCTAssertEqual(second.root.maskedCorners, LoomCornerRadii.all, Self.legacyBehaviors[4])
        XCTAssertEqual(second.root.cornerRadius, 10)
        XCTAssertEqual(first.root.maskedCorners, LoomCornerRadii.all, Self.legacyBehaviors[4])
    }
}
