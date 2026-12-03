import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class KeyframesSinceTests: XCTestCase {
    private func spin(_ view: LoomView) throws -> CALayer {
        var found: Element?
        view.runtime.root.forEachDescendant { e in if e.style.id == "spin" { found = e } }
        return try XCTUnwrap(try XCTUnwrap(found).renderObject as? CALayer)
    }

    func testSinceAnchorsTheTimelineAtAHostMediaTimeAndARealisedViewJoinsIt() throws {
        let doc = try LoomCompiler.compile("""
        state t0 = 0
        state on = true
        ZStack {
            if on { Rect().background(.accent).frame(width: 10, height: 2).keyframes(rotation: [0, 360], duration: 1.5, repeat: true, since: t0).id("spin") }
        }
        """, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 40, height: 40))
        let start = CACurrentMediaTime() - 0.6
        view.runtime.set("t0", .double(start))
        view.updateNow()
        let first = try spin(view)
        let a = try XCTUnwrap(first.animation(forKey: "loom.kf.rotation"))
        XCTAssertEqual(a.beginTime, first.convertTime(start, from: nil), accuracy: 1e-9)
        XCTAssertEqual(a.fillMode, .backwards)
        view.runtime.set("on", .bool(false))
        view.updateNow()
        view.runtime.set("on", .bool(true))
        view.updateNow()
        let again = try spin(view)
        XCTAssertEqual(try XCTUnwrap(again.animation(forKey: "loom.kf.rotation")).beginTime, again.convertTime(start, from: nil), accuracy: 1e-9)
    }

    func testWithoutSinceTheTimelineStillStartsAtTheCommit() throws {
        let doc = try LoomCompiler.compile("ZStack { Rect().frame(width: 10, height: 2).keyframes(opacity: [0, 1], duration: 1).id(\"spin\") }", prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 40, height: 40))
        view.updateNow()
        let a = try XCTUnwrap(try spin(view).animation(forKey: "loom.kf.opacity"))
        XCTAssertEqual(a.beginTime, 0)
        XCTAssertNil(LoomKeyframes.parse(Value.record(["opacity": Value.list([.int(0), .int(1)]), "since": Value.int(0)] as [String: Value]))?.since)
    }
}
