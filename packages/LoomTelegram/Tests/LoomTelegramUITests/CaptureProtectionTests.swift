import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomTelegram
@testable import LoomUI

final class CaptureProtectionTests: WindowTestCase {
    override func tearDown() {
        closeTestWindows(detach: true)
        super.tearDown()
    }

    func makeView(_ source: String) throws -> LoomView { try mountTestView(testView(source, 300, 200, context: plainContext()), windows: &windows) }

    private let toggle = #"state p = true; VStack { Rect().background("accent").frame(width: 40, height: 40).preventsCapture(p).id("r") }"#

    private func captureLayer(_ view: LoomView) throws -> CALayer {
        let layers = paintLayers(view, "r")
        return try XCTUnwrap(layers.first(where: LoomCaptureMask.blocks) ?? layers.first)
    }

    func waitForMask(_ l: CALayer) throws -> LoomCaptureMask {
        let deadline = Date().addingTimeInterval(2)
        while !(l.mask is LoomCaptureMask) && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        return try XCTUnwrap(l.mask as? LoomCaptureMask)
    }

    func testRemovedMaskIsReusedAtOnce() throws {
        let view = try makeView(toggle)
        let mask = try waitForMask(try captureLayer(view))
        view.setAndUpdate("p", .bool(false))
        XCTAssertNil(try captureLayer(view).mask)
        view.setAndUpdate("p", .bool(true))
        XCTAssertTrue(try captureLayer(view).mask === mask)
    }

    func testCancelledRequestNeverAttaches() throws {
        let view = try makeView(toggle)
        view.setAndUpdate("p", .bool(false))
        LoomCaptureMask.drainForTesting()
        let drained = expectation(description: "capture mask delivery drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
        XCTAssertNil(try captureLayer(view).mask)
    }

    func testProtectedElementIsMaskedByACaptureProtectedLayer() throws {
        let view = try makeView("Rect().background(\"accent\").frame(width: 120, height: 80).cornerRadius(8).preventsCapture().id(\"r\")")
        let l = try captureLayer(view)
        XCTAssertTrue(l.mask is LoomCaptureMask.Placeholder)
        let mask = try waitForMask(l)
        XCTAssertTrue(mask.preventsCapture)
        XCTAssertEqual(mask.frame, l.bounds)
        XCTAssertEqual(mask.videoGravity, .resize)
    }

    func testProtectionFollowsStateAndSize() throws {
        let view = try makeView("""
        state p = false
        state w = 120
        VStack { Rect().background("accent").frame(width: w, height: 80).preventsCapture(p).id("r") }
        """)
        XCTAssertNil(try captureLayer(view).mask)
        autoreleasepool { CATransaction.flush() }
        view.setAndUpdate("p", .bool(true))
        let mask = try waitForMask(try captureLayer(view))
        view.setAndUpdate("w", .int(160))
        XCTAssertTrue(try captureLayer(view).mask === mask)
        XCTAssertEqual(mask.frame.size, CGSize(width: 160, height: 80))
        view.setAndUpdate("p", .bool(false))
        XCTAssertNil(try captureLayer(view).mask)
    }

    func testShapeMaskMovesOntoTheCaptureMask() throws {
        let view = try makeView("VStack { Rect().background(\"accent\").frame(width: 80, height: 80).mask(\"circle\").preventsCapture().id(\"r\") }")
        let mask = try waitForMask(try captureLayer(view))
        let shape = try XCTUnwrap(mask.mask as? CAShapeLayer)
        XCTAssertEqual(shape.frame, CGRect(x: 0, y: 0, width: 80, height: 80))
        XCTAssertEqual(shape.path?.boundingBox, CGRect(x: 0, y: 0, width: 80, height: 80))
    }

    func testProtectedElementIsNeverFlattened() throws {
        let view = try drawnTestView("VStack { Text(\"a\"); Rect().frame(width: 10, height: 10).preventsCapture() }", 300, 200, context: plainContext())
        func find(_ l: CALayer) -> Bool { l.mask is LoomCaptureMask.Placeholder || l.mask is LoomCaptureMask || (l.sublayers ?? []).contains(where: find) }
        XCTAssertTrue(find(try XCTUnwrap(view.layer)))
    }
}
