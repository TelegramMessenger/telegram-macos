import AppKit
import XCTest
@testable import PlatformMac

final class MacGlassLensTests: XCTestCase {
    func testTheLensPlacesItsMapAndMaskAndScalesTheBackdrop() throws {
        let map = CALayer(), mask = CALayer()
        let lens = try XCTUnwrap(MacGlassFactory().makeLens(map: map, mask: mask, blur: 0.5))
        let plane = try XCTUnwrap(lens.layer as? CALayer)
        XCTAssertTrue(plane.mask === mask)
        let capture = try XCTUnwrap(plane.sublayers?.first)
        XCTAssertEqual(capture.sublayers?.count, 2)
        XCTAssertTrue(capture.sublayers?.last === map)
        let backdrop = try XCTUnwrap(capture.sublayers?.first)

        lens.update(frame: CGRect(x: -44, y: -44, width: 128, height: 128), amount: 38, scale: 2)
        XCTAssertEqual(plane.frame, CGRect(x: -44, y: -44, width: 128, height: 128))
        XCTAssertEqual(capture.frame, CGRect(x: 0, y: 0, width: 128, height: 128))
        XCTAssertEqual(backdrop.frame, capture.frame)
        XCTAssertEqual(backdrop.rasterizationScale, 2)
        XCTAssertEqual(backdrop.value(forKey: "scale") as? CGFloat, 2)
        let filter = try XCTUnwrap(capture.filters?.first as? NSObject)
        XCTAssertEqual(filter.value(forKey: "inputAmount") as? CGFloat, -38)
        XCTAssertEqual(filter.value(forKey: "inputSourceSublayerName") as? String, map.name)
        let blur = try XCTUnwrap(backdrop.filters?.first as? NSObject)
        XCTAssertEqual(blur.value(forKey: "inputRadius") as? CGFloat, 0.5)

        lens.update(frame: CGRect(x: 0, y: 0, width: 160, height: 160), amount: 46, scale: 1)
        XCTAssertEqual((capture.filters?.first as? NSObject)?.value(forKey: "inputAmount") as? CGFloat, -46)
        XCTAssertEqual(backdrop.rasterizationScale, 1)
    }

    func testALensNeedsLayers() {
        XCTAssertNil(MacGlassFactory().makeLens(map: NSObject(), mask: CALayer(), blur: 1))
    }
}
