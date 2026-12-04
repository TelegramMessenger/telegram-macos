import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomTelegram
@testable import LoomUI

final class Transitions3DTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private let card = """
    state side = true
    VStack {
        ZStack {
            if side { Rect().fill("#4078D9").frame(width: 120, height: 80) } else { Rect().fill("#4DB366").frame(width: 120, height: 80) }
        }.frame(width: 120, height: 80).cornerRadius(12).clip().contentTransition("flip").id("card")
    }
    """

    func testFlipRunsOnAnOverlayAndRestoresTheHost() throws {
        let view = try makeView(card)
        let host = try XCTUnwrap(view.element(id: "card")?.renderObject as? LoomLayer)
        let superlayer = try XCTUnwrap(host.superlayer)
        let frame = host.frame
        view.runtime.set("side", .bool(false))
        view.updateNow()
        let flip = try XCTUnwrap(LoomCardFlip.running(on: host))
        XCTAssertFalse(host.superlayer === superlayer)
        let container = try XCTUnwrap(host.superlayer?.superlayer)
        XCTAssertEqual(container.sublayerTransform.m34, -1.0 / 650.0, accuracy: 1e-12)
        XCTAssertNotNil(container.animation(forKey: "flipScale"))
        let faces = container.sublayers ?? []
        XCTAssertEqual(faces.count, 2)
        XCTAssertTrue(faces.allSatisfy { !$0.isDoubleSided && $0.animation(forKey: "flipRotation") != nil })
        XCTAssertEqual(faces[0].cornerRadius, 12)
        flip.finish()
        XCTAssertTrue(host.superlayer === superlayer)
        XCTAssertEqual(host.frame, frame)
        XCTAssertNil(LoomCardFlip.running(on: host))
        XCTAssertNil(container.superlayer)
    }

    func testFlipEndsByItself() throws {
        let view = try makeView(card)
        let host = try XCTUnwrap(view.element(id: "card")?.renderObject as? LoomLayer)
        view.runtime.set("side", .bool(false))
        view.updateNow()
        XCTAssertNotNil(LoomCardFlip.running(on: host))
        let deadline = Date().addingTimeInterval(3)
        while LoomCardFlip.running(on: host) != nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertNil(LoomCardFlip.running(on: host))
    }

    func testFlipOrFadeKeepsTheRotationWhenContentChangesAgain() throws {
        let view = try makeView(card.replacingOccurrences(of: #".contentTransition("flip")"#, with: #".contentTransition("flipOrFade")"#))
        let host = try XCTUnwrap(view.element(id: "card")?.renderObject as? LoomLayer)
        let parent = try XCTUnwrap(host.superlayer)
        view.runtime.set("side", .bool(false))
        view.updateNow()
        let flip = try XCTUnwrap(LoomCardFlip.running(on: host))
        let incoming = try XCTUnwrap(host.superlayer)

        view.runtime.set("side", .bool(true))
        view.updateNow()
        XCTAssertTrue(LoomCardFlip.running(on: host) === flip)
        XCTAssertTrue(host.superlayer === incoming)
        XCTAssertNotNil(incoming.animation(forKey: "flipRotation"))
        let fade = try XCTUnwrap(host.animation(forKey: kCATransition) as? CATransition)
        XCTAssertEqual(fade.type, .fade)
        XCTAssertEqual(fade.duration, 0.2)

        flip.finish()
        XCTAssertTrue(host.superlayer === parent)
    }

    func testBackfaceTurnsDoubleSidedOff() throws {
        let view = try makeView("state b = false\nVStack { Rect().frame(width: 20, height: 20).backface(b).id(\"r\") }")
        let l = try XCTUnwrap(view.element(id: "r")?.renderObject as? LoomLayer)
        XCTAssertFalse(l.isDoubleSided)
        view.runtime.set("b", .bool(true))
        view.updateNow()
        XCTAssertTrue(l.isDoubleSided)
    }

    func testCubeSetsTheContainersSublayerTransformAndFaces() throws {
        let view = try makeView("""
        state p = 0.5
        VStack {
            ZStack(alignment: .topLeading) {
                Rect().fill("#4078D9").frame(width: 240, height: 150).backface(false).id("a")
                Rect().fill("#4DB366").frame(width: 240, height: 150).backface(false).id("b")
            }.frame(width: 240, height: 150).cube(progress: p, direction: "right").id("c")
        }
        """)
        let c = try XCTUnwrap(view.element(id: "c")?.renderObject as? LoomLayer)
        let a = try XCTUnwrap(view.element(id: "a")?.renderObject as? LoomLayer)
        let b = try XCTUnwrap(view.element(id: "b")?.renderObject as? LoomLayer)
        XCTAssertFalse(CATransform3DIsIdentity(c.sublayerTransform))
        XCTAssertEqual(a.opacity, 0.5, accuracy: 1e-6)
        XCTAssertFalse(CATransform3DIsIdentity(b.transform))
    }

    func testCubeSettleAnimatesTheSublayerTransformAndFaces() throws {
        let view = try makeView("""
        state p = 0.4
        VStack {
            ZStack(alignment: .topLeading) {
                Rect().fill("#4078D9").frame(width: 240, height: 150).backface(false).id("a")
                Rect().fill("#4DB366").frame(width: 240, height: 150).backface(false).id("b")
            }.frame(width: 240, height: 150).cube(progress: p, direction: "left", settle: true).id("c")
        }
        """)
        let c = try XCTUnwrap(view.element(id: "c")?.renderObject as? LoomLayer)
        let a = try XCTUnwrap(view.element(id: "a")?.renderObject as? LoomLayer)
        XCTAssertNil(c.animation(forKey: "cube"))
        view.runtime.set("p", .double(1))
        view.updateNow()
        let settle = try XCTUnwrap(c.animation(forKey: "cube") as? CABasicAnimation)
        XCTAssertEqual(settle.duration, 0.25)
        XCTAssertEqual(a.opacity, 0)
        XCTAssertNotNil(a.animation(forKey: "cubeFade"))
        view.runtime.set("p", .double(0.3))
        view.updateNow()
        XCTAssertEqual(a.opacity, 0.7, accuracy: 1e-6)
    }
}
