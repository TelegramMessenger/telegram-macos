import AppKit
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
@testable import LoomUI

private final class TestHost: LoomHostedLayer {
    let layer = CALayer()
    var updates: [CGSize] = []
    var space: CGColorSpace?
    weak var view: NSView?
    static var live = 0

    init() { TestHost.live += 1 }
    deinit { TestHost.live -= 1 }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        updates.append(size)
        self.space = space
    }

    func hosted(in view: NSView?) {
        self.view = view
    }
}

final class HostedLayerTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    private func view(_ source: String, state: [String: Value] = [:], layers: @escaping LoomHostedLayerFactory) throws -> (NSWindow, LoomView) {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), initialState: state, frame: NSRect(x: 0, y: 0, width: 300, height: 300), layers: layers)
        window.contentView = view
        view.updateNow()
        return (window, view)
    }

    func testHostedLayerSitsInsideTheElementLayerBelowLaterSiblings() throws {
        var made: [String: TestHost] = [:]
        let (window, view) = try view("""
        ZStack(alignment: .topLeading) {
            Media("host:a").frame(width: 80, height: 60).id("a")
            Rect().background("red").frame(width: 20, height: 20).id("over")
        }
        """) { element in
            let host = TestHost()
            made[element.style.image] = host
            return host
        }
        defer { window.contentView = nil; window.close() }
        let host = try XCTUnwrap(made["host:a"])
        let mediaLayer = try XCTUnwrap(view.element(id: "a")?.renderObject as? CALayer)
        let overLayer = try XCTUnwrap(view.element(id: "over")?.renderObject as? CALayer)
        XCTAssertTrue(host.layer.superlayer === mediaLayer)
        XCTAssertEqual(host.layer.frame, CGRect(x: 0, y: 0, width: 80, height: 60))
        XCTAssertEqual(host.updates.last, CGSize(width: 80, height: 60))
        XCTAssertNotNil(host.space)
        XCTAssertTrue(host.view === view)
        let parent = try XCTUnwrap(mediaLayer.superlayer)
        let order = parent.sublayers ?? []
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex { $0 === mediaLayer }), try XCTUnwrap(order.firstIndex { $0 === overLayer }))
    }

    func testUnhandledMediaFallsBackAndSourceChangeReplacesTheHost() throws {
        var made: [TestHost] = []
        let (window, view) = try view("""
        state source = "host:a"
        Media(source).frame(width: 40, height: 40).id("m")
        """) { element in
            guard element.style.image.hasPrefix("host:") else { return nil }
            let host = TestHost()
            made.append(host)
            return host
        }
        defer { window.contentView = nil; window.close() }
        XCTAssertEqual(made.count, 1)
        view.runtime.set("source", .string("host:b"))
        view.updateNow()
        XCTAssertEqual(made.count, 2)
        XCTAssertNil(made[0].layer.superlayer)
        XCTAssertNotNil(made[1].layer.superlayer)
        view.runtime.set("source", .string("other:c"))
        view.updateNow()
        XCTAssertEqual(made.count, 2)
        XCTAssertNil(made[1].layer.superlayer)
    }

    func testHostedLayersAreFreedWithTheViewAndWhenRemoved() throws {
        TestHost.live = 0
        weak var weakView: LoomView?
        try autoreleasepool {
            let (window, view) = try view("""
            state on = true
            VStack(spacing: 0) { if on { Media("host:a").frame(width: 40, height: 40) }; Media("host:b").frame(width: 40, height: 40) }
            """) { _ in TestHost() }
            XCTAssertEqual(TestHost.live, 2)
            view.runtime.set("on", .bool(false))
            view.updateNow()
            drain { TestHost.live == 1 }
            XCTAssertEqual(TestHost.live, 1)
            weakView = view
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && TestHost.live == 0 }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertEqual(TestHost.live, 0, "hosted layer leaked")
    }

    func testHeldInteractionProxyHidesItsElement() throws {
        let (window, view) = try view("""
        Rect().background("red").frame(width: 50, height: 50).id("card")
        """) { _ in nil }
        defer { window.contentView = nil; window.close() }
        let layer = try XCTUnwrap(view.element(id: "card")?.renderObject as? CALayer)
        let proxy = try XCTUnwrap(view.interactionView(id: "card"))
        XCTAssertFalse(layer.isHidden)
        proxy.layer?.opacity = 0
        XCTAssertTrue(layer.isHidden)
        view.updateNow()
        XCTAssertTrue(layer.isHidden)
        proxy.layer?.opacity = 1
        XCTAssertFalse(layer.isHidden)
        proxy.isHidden = true
        XCTAssertTrue(layer.isHidden)
        proxy.isHidden = false
        XCTAssertFalse(layer.isHidden)
        XCTAssertTrue(proxy.superview === view)
    }

    private func drain(until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !done() && Date() < deadline {
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        }
    }
}
