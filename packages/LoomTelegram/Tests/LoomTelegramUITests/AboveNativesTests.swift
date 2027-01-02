import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram
@_spi(LoomTools) @testable import LoomUI

private final class NativeBox: LoomNativeControl {
    let view = NSView()
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class AboveNativesTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var boxes: [String: NativeBox] = [:]
    private static var compiledDocs: [String: Data] = [:]

    override class func setUp() { super.setUp(); LoomCompilation.useInProcessCompiler() }
    override func tearDown() { windows.forEach { $0.close() }; windows = []; boxes = [:]; super.tearDown() }

    private func makeView(_ source: String, size: NSSize = NSSize(width: 300, height: 200)) throws -> LoomMacPageView {
        let data: Data
        if let cached = Self.compiledDocs[source] { data = cached }
        else { data = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded(); Self.compiledDocs[source] = data }
        let view = LoomPlatformView.openPage(document: try Document(data: data), frame: NSRect(origin: .zero, size: size))
        view.media = { [weak self] e, _ in let box = NativeBox(); self?.boxes[e.style.image] = box; return box }
        windows.append(makeTestWindow(showing: view))
        view.updateNow(); CATransaction.flush()
        return try XCTUnwrap(view as? LoomMacPageView)
    }

    private static let panel = """
    state panel = true
    state top = 0
    on hide() { withAnimation(0.2) { panel = false } }
    ZStack(alignment: .bottom) {
        Media("video").fillWidth().fillHeight()
        if panel {
            VStack { Spacer().frame(height: top); HStack(spacing: 0) { Rect().frame(width: 60, height: 40).background(.accent).id("chip"); Spacer() }.frame(height: 40).fillWidth().id("bar") }.fillWidth().id("panel").aboveNatives()
        }
    }
    """

    private func hit(_ view: any LoomPageView, _ p: CGPoint) -> NSView? { view.hitTest(view.convert(p, to: view.superview)) }
    private func layer(_ view: any LoomPageView, _ id: String) throws -> CALayer { try XCTUnwrap(view.attachmentLayers(id: id).first) }
    private func isDescendant(_ l: CALayer, of top: CALayer) -> Bool {
        var x: CALayer? = l
        while let y = x { if y === top { return true }; x = y.superlayer }
        return false
    }
    private func waitRaisedGone(_ view: LoomMacPageView, timeout: TimeInterval = 4) {
        let gone = expectation(description: "raised gone")
        func poll() { view.updateNow(); if view.display.upperRoot.sublayers?.contains { $0.contents != nil || $0.sublayers?.isEmpty == false } != true { gone.fulfill(); return }; DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: poll) }
        poll()
        wait(for: [gone], timeout: timeout)
    }

    func testModifierCompileRaisingHitsOrderingClippingAndScroll() throws {
        let doc = try LoomCompiler.compile("state on = false\nVStack { Text(\"a\").id(\"a\").aboveNatives(); Text(\"b\").id(\"b\").aboveNatives(on); Text(\"c\").id(\"c\") }")
        let rt = LoomRustSession(document: try Document(data: doc.encoded()))
        _ = rt.flush()
        func el(_ id: String) -> Element? { var f: Element?; rt.root.forEachDescendant { if $0.style.id == id { f = $0 } }; return f }
        XCTAssertTrue((el("a")?.style.aboveNatives, el("b")?.style.aboveNatives, el("c")?.style.aboveNatives) == (true, false, false))
        rt.set("on", .bool(true)); _ = rt.flush()
        XCTAssertEqual(el("b")?.style.aboveNatives, true)

        let view = try makeView(Self.panel)
        let raised = try XCTUnwrap(view.display.upperRoot.superlayer == nil ? nil : view.display.upperRoot), video = try XCTUnwrap(boxes["video"]?.view)
        XCTAssertTrue(video.superview === view && raised.zPosition > (video.layer?.zPosition ?? 0))
        let chip = try layer(view, "chip")
        XCTAssertTrue(try isDescendant(chip, of: raised) && !isDescendant(chip, of: XCTUnwrap(view.content)))
        XCTAssertTrue(hit(view, CGPoint(x: 30, y: 180)) === view)
        XCTAssertTrue(hit(view, CGPoint(x: 200, y: 180)) === video)
        XCTAssertTrue(hit(view, CGPoint(x: 30, y: 40)) === video)
        let extra = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.addSubview(extra)
        XCTAssertTrue(raised.zPosition > (extra.layer?.zPosition ?? 0) && hit(view, CGPoint(x: 200, y: 180)) === extra)

        let moved = try makeView("state top = 0\nZStack(alignment: .topLeading) { Media(\"video\").fillWidth().fillHeight(); VStack(spacing: 0) { Spacer().frame(height: top); VStack { Rect().frame(width: 50, height: 30).background(.accent).id(\"chip\") }.background(.card).id(\"card\") }.aboveNatives() }")
        moved.runtime.set("top", .int(70)); moved.updateNow()
        XCTAssertEqual(moved.pageRect(id: "chip")?.minY, 70)

        let nested = try makeView("ZStack(alignment: .bottom) { Media(\"video\").fillWidth().fillHeight(); HStack { Media(\"badge\").frame(width: 20, height: 20); Spacer() }.frame(height: 40).fillWidth().background(.card).aboveNatives() }")
        let badge = try XCTUnwrap(boxes["badge"]?.view)
        XCTAssertTrue(badge.superview === nested && (badge.layer?.zPosition ?? 0) > 0 && boxes["video"]?.view.superview === nested)
        XCTAssertTrue(hit(nested, badge.frame.offsetBy(dx: 1, dy: 1).origin) === badge)

        let clipped = try makeView("ZStack { Media(\"video\").fillWidth().fillHeight(); ZStack(alignment: .topLeading) { Rect().frame(width: 200, height: 200).background(.accent).id(\"chip\").aboveNatives() }.frame(width: 100, height: 80).background(.card).clip().cornerRadius(10).id(\"clip\") }")
        let anchor = try XCTUnwrap(layer(clipped, "chip").superlayer)
        XCTAssertTrue(anchor.masksToBounds && anchor.cornerRadius == 10)
        XCTAssertTrue(hit(clipped, CGPoint(x: anchor.frame.minX + 5, y: anchor.frame.minY + 5)) === clipped)
        XCTAssertTrue(hit(clipped, CGPoint(x: anchor.frame.maxX + 5, y: anchor.frame.maxY + 5)) === boxes["video"]?.view)

        let plain = try makeView("ZStack(alignment: .bottom) { Media(\"video\").fillWidth().fillHeight(); Rect().frame(height: 40).fillWidth().background(.accent).id(\"chip\") }")
        XCTAssertTrue(plain.display.upperRoot.sublayers?.contains { $0.contents != nil || $0.sublayers?.isEmpty == false } != true)

        let scrollSrc = "ScrollView { VStack { Media(\"video\").frame(height: 100).fillWidth(); Rect().frame(width: 40, height: 40).background(.accent).id(\"chip\").aboveNatives() } }.id(\"scroll\")"
        let noContainer = try makeView(scrollSrc)
        XCTAssertTrue(noContainer.display.upperRoot.sublayers?.contains { $0.contents != nil || $0.sublayers?.isEmpty == false } != true)
        XCTAssertTrue(isDescendant(try layer(noContainer, "chip"), of: try XCTUnwrap(noContainer.content)))

        let scrollDoc = try LoomCompiler.compile(scrollSrc, prelude: LoomPrelude.telegram)
        let scrollView = LoomPlatformView.openPage(document: try Document(data: scrollDoc.encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        scrollView.aboveNativesInScrolls = true
        scrollView.media = { [weak self] e, _ in let box = NativeBox(); self?.boxes[e.style.image] = box; return box }
        scrollView.updateNow()
        let scroll = try XCTUnwrap(scrollView.element(withId: "scroll")), raisedRoot = try XCTUnwrap((scrollView as? LoomMacPageView)?.display.upperRoot)
        let scrollRaised = try XCTUnwrap(scrollView.attachmentLayers(id: "scroll").first { isDescendant($0, of: raisedRoot) })
        XCTAssertTrue(scrollRaised.masksToBounds && scrollRaised.frame == scrollView.rect(of: scroll))
        XCTAssertTrue(try isDescendant(layer(scrollView, "chip"), of: scrollRaised))
    }

    func testRemovalToggleFadeSnapshotAndRelease() throws {
        let view = try makeView(Self.panel)
        view.runtime.set("panel", .bool(false)); view.updateNow()
        XCTAssertTrue(view.display.upperRoot.sublayers?.contains { $0.contents != nil || $0.sublayers?.isEmpty == false } != true)
        XCTAssertTrue(hit(view, CGPoint(x: 30, y: 180)) === boxes["video"]?.view)
        view.runtime.set("panel", .bool(true)); view.updateNow()
        XCTAssertFalse(view.display.upperRoot.sublayers?.isEmpty ?? true)

        XCTAssertTrue(view.runtime.handle("hide")); view.updateNow()
        XCTAssertTrue(view.attachmentLayers(id: "chip").isEmpty)
        waitRaisedGone(view)

        let fade = try makeView("state up = true\nZStack(alignment: .bottom) { Media(\"video\").fillWidth().fillHeight(); if up { Rect().frame(height: 40).fillWidth().background(.accent).id(\"chip\").transition(.fade).animation(duration: 0.3, curve: \"easeOut\").aboveNatives() } }")
        let fChip = try layer(fade, "chip")
        fade.runtime.set("up", .bool(false)); fade.updateNow()
        XCTAssertTrue(isDescendant(fChip, of: fade.display.upperRoot))
        waitRaisedGone(fade)

        let toggle = try makeView("state up = true\nZStack { Media(\"video\").fillWidth().fillHeight(); Rect().frame(width: 40, height: 40).background(.accent).id(\"chip\").aboveNatives(up) }")
        toggle.runtime.set("up", .bool(false)); toggle.updateNow()
        XCTAssertTrue(isDescendant(try layer(toggle, "chip"), of: try XCTUnwrap(toggle.content)) && toggle.display.upperRoot.sublayers?.contains { $0.contents != nil || $0.sublayers?.isEmpty == false } != true)
        toggle.runtime.set("up", .bool(true)); toggle.updateNow()
        XCTAssertTrue(try isDescendant(layer(toggle, "chip"), of: toggle.display.upperRoot))

        let snap = try makeView("ZStack { Rect().fillWidth().fillHeight().background(.background); Rect().frame(width: 300, height: 200).background(\"#ff0000\").aboveNatives() }")
        let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(snap.snapshotPNG(scale: 1))))
        let c = try XCTUnwrap(rep.colorAt(x: 150, y: 100)?.usingColorSpace(.sRGB))
        XCTAssertTrue(c.redComponent > 0.9 && c.greenComponent < 0.3 && c.blueComponent < 0.3)

        weak var raised: AnyObject?
        weak var loom: (any LoomPageView)?
        try autoreleasepool {
            let v = try makeView(Self.panel)
            raised = try layer(v, "chip"); loom = v
            XCTAssertNotNil(raised)
            windows.forEach { $0.contentView = nil; $0.close() }
            windows = []
        }
        XCTAssertNil(loom)
        XCTAssertNil(raised)
    }
}
