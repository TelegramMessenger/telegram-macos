import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class GlassTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func element(_ view: LoomView, id: String) -> Element? {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    func testGlassModifierCompilesToBackdropRecord() throws {
        let view = try makeView("VStack { ZStack {}.frame(width: 120, height: 40).glass(radius: 20, tintAlpha: 0.4).id(\"g\") }")
        let e = try XCTUnwrap(element(view, id: "g"))
        XCTAssertEqual(LoomSurfaceValues.field(e.style.backdrop, "material")?.text, "glass")
        XCTAssertEqual(LoomSurfaceValues.number(e.style.backdrop, "radius", default: 0), 20)
        XCTAssertEqual(LoomSurfaceValues.number(e.style.backdrop, "tintAlpha", default: 0), 0.4, accuracy: 0.0001)
    }

    func testGlassSitsUnderChildrenAndFollowsTheSize() throws {
        let view = try makeView("state w = 120\nVStack { ZStack { Text(\"Hi\") }.frame(width: w, height: 40).glass(radius: 999).id(\"g\") }")
        let e = try XCTUnwrap(element(view, id: "g"))
        let layer = try XCTUnwrap(e.renderObject as? LoomLayer)
        let glass = try XCTUnwrap(layer.surface?.glass)
        XCTAssertTrue(layer.sublayers?.first === glass.root)
        XCTAssertEqual(glass.root.bounds.size, CGSize(width: 120, height: 40))
        if LoomGlassTemplates.available {
            XCTAssertFalse(glass.root.sublayers?.isEmpty ?? true)
            let radii = Set(allLayers(glass.root).filter { $0.cornerRadius > 0 }.map { $0.cornerRadius })
            XCTAssertEqual(radii, [20])
        }
        view.runtime.set("w", .int(200))
        view.updateNow()
        XCTAssertEqual(glass.root.bounds.size, CGSize(width: 200, height: 40))
        let metrics = LoomGlass.metrics(CGSize(width: 200, height: 40))
        XCTAssertEqual(metrics.bleed, 14, accuracy: 0.001)
        XCTAssertEqual(metrics.refraction, -20)
        XCTAssertEqual(metrics.refractionHeight, 10)
    }

    func testChildrenAddedLaterAndRerenderedStayAboveTheGlass() throws {
        let view = try makeView("state on = false\nVStack { ZStack { if on { Text(\"Done\").id(\"t\") } }.frame(width: 120, height: 40).glass(radius: 999).id(\"g\") }")
        view.runtime.set("on", .bool(true))
        view.updateNow()
        func check() throws {
            let layer = try XCTUnwrap(element(view, id: "g")?.renderObject as? LoomLayer)
            let glass = try XCTUnwrap(layer.surface?.glass)
            let text = try XCTUnwrap(element(view, id: "t")?.renderObject as? CALayer)
            let sublayers = layer.sublayers ?? []
            let g = try XCTUnwrap(sublayers.firstIndex { $0 === glass.root })
            let t = try XCTUnwrap(sublayers.firstIndex { $0 === text })
            XCTAssertLessThan(g, t)
        }
        try check()
        view.window?.colorSpace = view.window?.colorSpace == .sRGB ? .displayP3 : .sRGB
        view.viewDidChangeBackingProperties()
        view.updateNow()
        try check()
    }

    func testGlassButtonRenderedBeforeJoiningAWindowKeepsItsTitleAbove() throws {
        let doc = try LoomCompiler.compile("VStack(spacing: 0) { TextButton(title: \"Connect\", size: 13, weight: \"medium\", color: \"accentText\", height: 40, scale: 1.03).fillWidth().glass(radius: 20, tint: .accent, tintAlpha: 1).id(\"g\") }.padding(h: 10, v: 10).fillWidth()", prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.updateNow()
        for space in [NSColorSpace.sRGB, .displayP3] {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.colorSpace = space
            windows.append(window)
            window.contentView = view
            view.viewDidChangeBackingProperties()
            view.updateNow()
            let layer = try XCTUnwrap(element(view, id: "g")?.renderObject as? LoomLayer)
            let glass = try XCTUnwrap(layer.surface?.glass)
            XCTAssertTrue(layer.sublayers?.first === glass.root)
            var text: Element?
            element(view, id: "g")?.forEachDescendant { if text == nil, $0.kind == .text { text = $0 } }
            let textLayer = try XCTUnwrap(text?.renderObject as? CALayer)
            var top: CALayer = textLayer
            while let s = top.superlayer, s !== layer { top = s }
            let sublayers = layer.sublayers ?? []
            XCTAssertLessThan(try XCTUnwrap(sublayers.firstIndex { $0 === glass.root }), try XCTUnwrap(sublayers.firstIndex { $0 === top }))
            window.contentView = nil
        }
    }

    func testGlassIsPooledAndFreed() throws {
        weak var weakView: LoomView?
        weak var weakGlass: LoomGlass?
        try autoreleasepool {
            let view = try makeView("state on = true\nVStack { if on { ZStack {}.frame(width: 80, height: 32).glass().id(\"g\") } }")
            let e = try XCTUnwrap(element(view, id: "g"))
            let glass = try XCTUnwrap((e.renderObject as? LoomLayer)?.surface?.glass)
            view.runtime.set("on", .bool(false))
            view.updateNow()
            XCTAssertNil(glass.root.superlayer)
            weakView = view
            weakGlass = glass
            windows.forEach { $0.contentView = nil; $0.close() }
            windows = []
        }
        XCTAssertNil(weakView)
        XCTAssertNil(weakGlass)
    }

    private func allLayers(_ l: CALayer) -> [CALayer] {
        [l] + (l.sublayers ?? []).flatMap { allLayers($0) }
    }
}
