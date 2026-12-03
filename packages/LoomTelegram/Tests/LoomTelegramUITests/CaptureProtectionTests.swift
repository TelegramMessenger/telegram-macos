import AppKit
import AVFoundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomTelegram
@testable import LoomUI

final class CaptureProtectionTests: XCTestCase {
    var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        super.tearDown()
    }

    func makeView(_ source: String) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    func layer(_ view: LoomView, _ id: String) throws -> LoomLayer {
        try XCTUnwrap(view.element(id: id)?.renderObject as? LoomLayer)
    }

    func waitForMask(_ l: CALayer) throws -> LoomCaptureMask {
        let deadline = Date().addingTimeInterval(2)
        while !(l.mask is LoomCaptureMask) && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        return try XCTUnwrap(l.mask as? LoomCaptureMask)
    }

    func testRemovedMaskIsReusedAtOnce() throws {
        let view = try makeView("""
        state p = true
        VStack { Rect().background("accent").frame(width: 40, height: 40).preventsCapture(p).id("r") }
        """)
        let mask = try waitForMask(try layer(view, "r"))
        view.runtime.set("p", .bool(false))
        view.updateNow()
        XCTAssertNil(try layer(view, "r").mask)
        view.runtime.set("p", .bool(true))
        view.updateNow()
        XCTAssertTrue(try layer(view, "r").mask === mask)
    }

    func testCancelledRequestNeverAttaches() throws {
        let view = try makeView("""
        state p = true
        VStack { Rect().background("accent").frame(width: 40, height: 40).preventsCapture(p).id("r") }
        """)
        view.runtime.set("p", .bool(false))
        view.updateNow()
        LoomCaptureMask.drainForTesting()
        let drained = expectation(description: "capture mask delivery drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
        XCTAssertNil(try layer(view, "r").mask)
    }

    func testProtectedElementIsMaskedByACaptureProtectedLayer() throws {
        let view = try makeView("Rect().background(\"accent\").frame(width: 120, height: 80).cornerRadius(8).preventsCapture().id(\"r\")")
        let l = try layer(view, "r")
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
        XCTAssertNil(try layer(view, "r").mask)
        autoreleasepool { CATransaction.flush() }
        view.runtime.set("p", .bool(true))
        view.updateNow()
        let mask = try waitForMask(try layer(view, "r"))
        view.runtime.set("w", .int(160))
        view.updateNow()
        XCTAssertTrue(try layer(view, "r").mask === mask)
        XCTAssertEqual(mask.frame.size, CGSize(width: 160, height: 80))
        view.runtime.set("p", .bool(false))
        view.updateNow()
        XCTAssertNil(try layer(view, "r").mask)
    }

    func testShapeMaskMovesOntoTheCaptureMask() throws {
        let view = try makeView("VStack { Rect().background(\"accent\").frame(width: 80, height: 80).mask(\"circle\").preventsCapture().id(\"r\") }")
        let mask = try waitForMask(try layer(view, "r"))
        let shape = try XCTUnwrap(mask.mask as? LoomPathLayer)
        XCTAssertEqual(shape.frame, CGRect(x: 0, y: 0, width: 80, height: 80))
        XCTAssertEqual(shape.path?.boundingBox, CGRect(x: 0, y: 0, width: 80, height: 80))
    }

    func testProtectedElementIsNeverFlattened() throws {
        let doc = try LoomCompiler.compile("VStack { Text(\"a\"); Rect().frame(width: 10, height: 10).preventsCapture() }", prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.updateNow()
        func find(_ l: CALayer) -> Bool { l.mask is LoomCaptureMask.Placeholder || l.mask is LoomCaptureMask || (l.sublayers ?? []).contains(where: find) }
        XCTAssertTrue(find(try XCTUnwrap(view.layer)))
    }
}
