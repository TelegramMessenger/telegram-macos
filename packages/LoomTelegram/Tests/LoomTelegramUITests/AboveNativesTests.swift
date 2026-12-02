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

    override class func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        boxes = [:]
        super.tearDown()
    }

    private static var compiledDocs: [String: Data] = [:]

    private func makeView(_ source: String, size: NSSize = NSSize(width: 300, height: 200)) throws -> LoomView {
        let data: Data
        if let cached = Self.compiledDocs[source] {
            data = cached
        } else {
            let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
            let encoded = doc.encoded()
            Self.compiledDocs[source] = encoded
            data = encoded
        }
        let view = LoomView(document: try Document(data: data), frame: NSRect(origin: .zero, size: size))
        view.media = { [weak self] e, _ in
            let box = NativeBox()
            self?.boxes[e.style.image] = box
            return box
        }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        CATransaction.flush()
        return view
    }

    private static let panel = """
    state panel = true
    state top = 0
    on hide() { withAnimation(0.2) { panel = false } }
    ZStack(alignment: .bottom) {
        Media("video").fillWidth().fillHeight()
        if panel {
            VStack {
                Spacer().frame(height: top)
                HStack(spacing: 0) {
                    Rect().frame(width: 60, height: 40).background(.accent).id("chip")
                    Spacer()
                }.frame(height: 40).fillWidth().id("bar")
            }.fillWidth().id("panel").aboveNatives()
        }
    }
    """

    private func hit(_ view: LoomView, _ p: CGPoint) -> NSView? {
        view.hitTest(view.convert(p, to: view.superview))
    }

    private func layer(_ view: LoomView, _ id: String) throws -> CALayer {
        try XCTUnwrap(view.element(id: id)?.renderObject as? CALayer)
    }

    private func isDescendant(_ l: CALayer, of top: CALayer) -> Bool {
        var x: CALayer? = l
        while let y = x {
            if y === top { return true }
            x = y.superlayer
        }
        return false
    }

    func testTheModifierCompilesToAStyleFlag() throws {
        let doc = try LoomCompiler.compile("state on = false\nVStack { Text(\"a\").id(\"a\").aboveNatives(); Text(\"b\").id(\"b\").aboveNatives(on); Text(\"c\").id(\"c\") }")
        let runtime = LoomRuntime(document: try Document(data: doc.encoded()))
        _ = runtime.flush()
        func element(_ id: String) -> Element? {
            var found: Element?
            runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
            return found
        }
        XCTAssertEqual(element("a")?.style.aboveNatives, true)
        XCTAssertEqual(element("b")?.style.aboveNatives, false)
        XCTAssertEqual(element("c")?.style.aboveNatives, false)
        runtime.set("on", .bool(true))
        _ = runtime.flush()
        XCTAssertEqual(element("b")?.style.aboveNatives, true)
    }

    func testTheSubtreeDrawsInOneViewAboveEveryNative() throws {
        let view = try makeView(Self.panel)
        let raised = try XCTUnwrap(view.raisedView)
        let video = try XCTUnwrap(boxes["video"]?.view)
        XCTAssertTrue(video.superview === view)
        XCTAssertTrue(view.subviews.last === raised)
        let chip = try layer(view, "chip")
        XCTAssertTrue(isDescendant(chip, of: raised.content))
        XCTAssertFalse(isDescendant(chip, of: view.content))
        XCTAssertEqual(view.rect(of: try XCTUnwrap(view.element(id: "chip"))), CGRect(x: 0, y: 160, width: 60, height: 40))
        XCTAssertEqual(view.renderer.raised.count, 1)
    }

    func testClicksReachNativesOutsideThePaintedShapes() throws {
        let view = try makeView(Self.panel)
        let video = try XCTUnwrap(boxes["video"]?.view)
        XCTAssertTrue(hit(view, CGPoint(x: 30, y: 180)) === view, "the painted chip takes the click")
        XCTAssertTrue(hit(view, CGPoint(x: 200, y: 180)) === video, "the bar has no paint there, so the native below takes it")
        XCTAssertTrue(hit(view, CGPoint(x: 30, y: 40)) === video, "outside the subtree the native takes it")
        let target = view.hit(view.runtime.root, CGPoint(x: 30, y: 180)) { $0.style.id == "chip" }
        XCTAssertNotNil(target)
    }

    func testNativesAddedLaterStayBelow() throws {
        let view = try makeView(Self.panel)
        let raised = try XCTUnwrap(view.raisedView)
        let extra = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.addSubview(extra)
        XCTAssertTrue(view.subviews.last === raised)
        XCTAssertTrue(hit(view, CGPoint(x: 30, y: 180)) === view)
        XCTAssertTrue(hit(view, CGPoint(x: 200, y: 180)) === extra)
    }

    func testAncestorMovesCarryTheRaisedLayers() throws {
        let view = try makeView("""
        state top = 0
        ZStack(alignment: .topLeading) {
            Media("video").fillWidth().fillHeight()
            VStack(spacing: 0) {
                Spacer().frame(height: top)
                VStack {
                    Rect().frame(width: 50, height: 30).background(.accent).id("chip")
                }.background(.card).id("card")
            }
            .aboveNatives()
        }
        """)
        let chip = try XCTUnwrap(view.element(id: "chip"))
        XCTAssertEqual(view.rect(of: chip).minY, 0)
        view.runtime.set("top", .int(70))
        view.updateNow()
        XCTAssertEqual(view.rect(of: chip), view.frameInRoot(chip))
        XCTAssertEqual(view.rect(of: chip).minY, 70)
    }

    func testRemovingTheSubtreeRemovesTheView() throws {
        let view = try makeView(Self.panel)
        XCTAssertNotNil(view.raisedView)
        view.runtime.set("panel", .bool(false))
        view.updateNow()
        XCTAssertNil(view.raisedView)
        XCTAssertFalse(view.subviews.contains { $0 is LoomRaisedView })
        XCTAssertTrue(view.renderer.raised.isEmpty)
        XCTAssertTrue(hit(view, CGPoint(x: 30, y: 180)) === boxes["video"]?.view)
        view.runtime.set("panel", .bool(true))
        view.updateNow()
        XCTAssertNotNil(view.raisedView)
        XCTAssertTrue(view.subviews.last === view.raisedView)
    }

    func testAnAnimatedRemovalFadesThenRemovesTheView() throws {
        let view = try makeView(Self.panel)
        XCTAssertTrue(view.runtime.handle("hide"))
        view.updateNow()
        XCTAssertTrue(view.renderer.raised.isEmpty)
        XCTAssertTrue(hit(view, CGPoint(x: 30, y: 180)) === boxes["video"]?.view, "a fading panel no longer takes clicks")
        let gone = expectation(description: "the raised view is removed after the fade")
        func poll() {
            if view.raisedView == nil { gone.fulfill(); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: poll)
        }
        poll()
        wait(for: [gone], timeout: 3)
        XCTAssertFalse(view.subviews.contains { $0 is LoomRaisedView })
    }

    func testAnOwnFadeIsNotCutShort() throws {
        let view = try makeView("""
        state up = true
        ZStack(alignment: .bottom) {
            Media("video").fillWidth().fillHeight()
            if up { Rect().frame(height: 40).fillWidth().background(.accent).id("chip").transition(.fade).animation(duration: 0.3, curve: "easeOut").aboveNatives() }
        }
        """)
        let raised = try XCTUnwrap(view.raisedView)
        let chip = try layer(view, "chip")
        view.runtime.set("up", .bool(false))
        view.updateNow()
        XCTAssertTrue(view.renderer.raised.isEmpty)
        XCTAssertTrue(isDescendant(chip, of: raised.content), "the fading layer stays in the raised view")
        XCTAssertTrue(hit(view, CGPoint(x: 30, y: 180)) === boxes["video"]?.view)
        let gone = expectation(description: "removed after the fade")
        func poll() {
            if view.raisedView == nil { gone.fulfill(); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: poll)
        }
        poll()
        wait(for: [gone], timeout: 4)
        XCTAssertNil(chip.superlayer?.superlayer)
    }

    func testTurningTheModifierOffMovesTheLayersBack() throws {
        let view = try makeView("""
        state up = true
        ZStack {
            Media("video").fillWidth().fillHeight()
            Rect().frame(width: 40, height: 40).background(.accent).id("chip").aboveNatives(up)
        }
        """)
        XCTAssertTrue(isDescendant(try layer(view, "chip"), of: try XCTUnwrap(view.raisedView).content))
        view.runtime.set("up", .bool(false))
        view.updateNow()
        XCTAssertTrue(isDescendant(try layer(view, "chip"), of: view.content))
        XCTAssertNil(view.raisedView)
        view.runtime.set("up", .bool(true))
        view.updateNow()
        XCTAssertTrue(isDescendant(try layer(view, "chip"), of: try XCTUnwrap(view.raisedView).content))
    }

    func testNativesInsideTheSubtreeMoveIntoTheRaisedView() throws {
        let view = try makeView("""
        ZStack(alignment: .bottom) {
            Media("video").fillWidth().fillHeight()
            HStack { Media("badge").frame(width: 20, height: 20); Spacer() }.frame(height: 40).fillWidth().background(.card).aboveNatives()
        }
        """)
        let raised = try XCTUnwrap(view.raisedView)
        let badge = try XCTUnwrap(boxes["badge"]?.view)
        XCTAssertTrue(badge.superview === raised)
        XCTAssertTrue(boxes["video"]?.view.superview === view)
        XCTAssertTrue(hit(view, badge.frame.offsetBy(dx: 1, dy: 1).origin) === badge)
        XCTAssertTrue(hit(view, CGPoint(x: 250, y: 180)) === view)
    }

    func testAClippingAncestorClipsTheRaisedLayers() throws {
        let view = try makeView("""
        ZStack {
            Media("video").fillWidth().fillHeight()
            ZStack(alignment: .topLeading) {
                Rect().frame(width: 200, height: 200).background(.accent).id("chip").aboveNatives()
            }.frame(width: 100, height: 80).background(.card).clip().cornerRadius(10).id("clip")
        }
        """)
        let anchor = try XCTUnwrap(view.renderer.raised.values.first)
        XCTAssertEqual(anchor.clip, view.rect(of: try XCTUnwrap(view.element(id: "clip"))))
        XCTAssertTrue(anchor.layer.masksToBounds)
        XCTAssertEqual(anchor.layer.cornerRadius, 10)
        let clip = anchor.clip
        XCTAssertTrue(hit(view, CGPoint(x: clip.minX + 5, y: clip.minY + 5)) === view)
        XCTAssertTrue(hit(view, CGPoint(x: clip.maxX + 5, y: clip.maxY + 5)) === boxes["video"]?.view)
    }

    func testInsideAScrollWithoutAMediaContainerTheModifierIsIgnored() throws {
        let view = try makeView("""
        ScrollView {
            VStack {
                Media("video").frame(height: 100).fillWidth()
                Rect().frame(width: 40, height: 40).background(.accent).id("chip").aboveNatives()
            }
        }
        """)
        XCTAssertNil(view.raisedView)
        XCTAssertTrue(view.renderer.raised.isEmpty)
        XCTAssertTrue(view.renderer.scrollRaised.isEmpty)
        XCTAssertTrue(isDescendant(try layer(view, "chip"), of: view.content))
    }

    func testInsideAScrollWithAMediaContainerTheSubtreeRidesAboveTheScrollMedia() throws {
        let doc = try LoomCompiler.compile("""
        ScrollView {
            VStack {
                Media("video").frame(height: 100).fillWidth()
                Rect().frame(width: 40, height: 40).background(.accent).id("chip").aboveNatives()
            }
        }
        """, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.mediaFollowsScroll = true
        view.aboveNativesInScrolls = true
        view.media = { [weak self] e, _ in
            let box = NativeBox()
            self?.boxes[e.style.image] = box
            return box
        }
        view.updateNow()
        XCTAssertNil(view.raisedView)
        let scroll = try XCTUnwrap(view.firstScroll())
        let document = try XCTUnwrap(view.mediaContainers[ObjectIdentifier(scroll)]?.document)
        let raised = try XCTUnwrap(view.scrollRaisedViews[ObjectIdentifier(scroll)])
        XCTAssertTrue(raised.superview === document)
        XCTAssertTrue(isDescendant(try layer(view, "chip"), of: raised.content))
        XCTAssertTrue(boxes["video"]?.view.superview === document)
    }

    func testScreensWithoutTheModifierGetNoView() throws {
        let view = try makeView("""
        ZStack(alignment: .bottom) {
            Media("video").fillWidth().fillHeight()
            Rect().frame(height: 40).fillWidth().background(.accent).id("chip")
        }
        """)
        XCTAssertNil(view.raisedView)
        XCTAssertTrue(view.renderer.raised.isEmpty)
        XCTAssertFalse(view.subviews.contains { $0 is LoomRaisedView })
        XCTAssertTrue(hit(view, CGPoint(x: 30, y: 180)) === boxes["video"]?.view)
    }

    func testTheSnapshotIncludesTheRaisedLayers() throws {
        let view = try makeView("""
        ZStack {
            Rect().fillWidth().fillHeight().background(.background)
            Rect().frame(width: 300, height: 200).background("#ff0000").aboveNatives()
        }
        """)
        let png = try XCTUnwrap(view.snapshotPNG(scale: 1))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: png))
        let c = try XCTUnwrap(rep.colorAt(x: 150, y: 100)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(c.redComponent, 0.9)
        XCTAssertLessThan(c.greenComponent, 0.3)
        XCTAssertLessThan(c.blueComponent, 0.3)
    }

    func testTheViewIsReleasedWithTheLoomView() throws {
        weak var raised: LoomRaisedView?
        weak var loom: LoomView?
        try autoreleasepool {
            let view = try makeView(Self.panel)
            raised = view.raisedView
            loom = view
            XCTAssertNotNil(raised)
            windows.forEach { $0.contentView = nil; $0.close() }
            windows = []
        }
        XCTAssertNil(loom)
        XCTAssertNil(raised)
    }
}
