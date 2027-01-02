import XCTest
@testable import LoomCore
@testable import LoomTelegram
@testable import LoomUI

final class Transitions3DTests: WindowTestCase {
    override func tearDown() {
        closeTestWindows(detach: true)
        super.tearDown()
    }

    private func makeView(_ source: String) throws -> any LoomPageView {
        try mountTestView(testView(source, 300, 200, context: plainContext()), windows: &windows)
    }

    func testBackfaceTurnsDoubleSidedOff() throws {
        let view = try makeView("state b = false\nVStack { Rect().frame(width: 20, height: 20).backface(b).id(\"r\") }")
        let l = try XCTUnwrap(view.attachmentLayer(id: "r"))
        XCTAssertFalse(l.isDoubleSided)
        view.setAndUpdate("b", .bool(true))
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
        let c = try XCTUnwrap(view.element(withId: "c")?.renderObject as? LoomLayer)
        let a = try XCTUnwrap(view.element(withId: "a")?.renderObject as? LoomLayer)
        let b = try XCTUnwrap(view.element(withId: "b")?.renderObject as? LoomLayer)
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
        let c = try XCTUnwrap(view.element(withId: "c")?.renderObject as? LoomLayer)
        let a = try XCTUnwrap(view.element(withId: "a")?.renderObject as? LoomLayer)
        XCTAssertNil(c.animation(forKey: "cube"))
        view.setAndUpdate("p", .double(1))
        let settle = try XCTUnwrap(c.animation(forKey: "cube") as? CABasicAnimation)
        XCTAssertEqual(settle.duration, 0.25)
        XCTAssertEqual(a.opacity, 0)
        XCTAssertNotNil(a.animation(forKey: "cubeFade"))
        view.setAndUpdate("p", .double(0.3))
        XCTAssertEqual(a.opacity, 0.7, accuracy: 1e-6)
    }
}
