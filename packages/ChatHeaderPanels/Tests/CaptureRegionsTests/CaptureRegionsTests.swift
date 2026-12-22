import XCTest
@testable import CaptureRegions

final class CaptureRegionsTests: XCTestCase {
    private let left = CaptureRect(x: 10, y: 20, width: 100, height: 50)
    private let overlapping = CaptureRect(x: 60, y: 40, width: 100, height: 50)
    private let distant = CaptureRect(x: 300, y: 200, width: 40, height: 30)

    private func regions(_ registrations: [String: [Int]]) -> CaptureRegions<String, Int> {
        var regions = CaptureRegions<String, Int>()
        for (window, ids) in registrations {
            ids.forEach { regions.add($0, to: window) }
        }
        return regions
    }

    func testOverlappingRegionsAreCombined() {
        let regions = regions(["a": [1, 2]])
        XCTAssertEqual(regions.update(for: "a", bounds: [1: left, 2: overlapping]), .apply(CaptureRect(x: 10, y: 20, width: 150, height: 70)))
    }

    func testDisjointRegionsAreCoveredByOneRectangle() {
        let regions = regions(["a": [1, 2]])
        XCTAssertEqual(regions.update(for: "a", bounds: [1: left, 2: distant]), .apply(CaptureRect(x: 10, y: 20, width: 330, height: 210)))
    }

    func testDisappearingViewLeavesTheRemainingRegion() {
        let regions = regions(["a": [1, 2]])
        XCTAssertEqual(regions.update(for: "a", bounds: [2: distant]), .apply(distant))
        XCTAssertEqual(regions.update(for: "a", bounds: [1: CaptureRect(x: 0, y: 0, width: 0, height: 0), 2: distant]), .apply(distant))
    }

    func testExclusionStaysWhileRegisteredViewsHaveNoBounds() {
        var regions = regions(["a": [1, 2]])
        XCTAssertEqual(regions.update(for: "a", bounds: [:]), .unchanged)
        XCTAssertEqual(regions.remove(1, from: "a", bounds: [1: left]), .unchanged)
        XCTAssertEqual(regions.update(for: "a", bounds: [2: distant]), .apply(distant))
    }

    func testRemovingTheFinalRegistrationClearsTheExclusion() {
        var regions = regions(["a": [1, 2]])
        XCTAssertEqual(regions.remove(1, from: "a", bounds: [1: left, 2: distant]), .apply(distant))
        XCTAssertEqual(regions.remove(2, from: "a", bounds: [2: distant]), .clear)
        XCTAssertNil(regions.remove(2, from: "a", bounds: [2: distant]))
        XCTAssertEqual(regions.update(for: "a", bounds: [2: distant]), .unchanged)
    }

    func testWindowsAreIsolated() {
        var regions = regions(["a": [1], "b": [2]])
        let bounds = [1: left, 2: distant]
        XCTAssertEqual(regions.update(for: "a", bounds: bounds), .apply(left))
        XCTAssertEqual(regions.update(for: "b", bounds: bounds), .apply(distant))
        XCTAssertNil(regions.remove(1, from: "b", bounds: bounds))
        XCTAssertEqual(regions.remove(1, from: "a", bounds: bounds), .clear)
        XCTAssertEqual(regions.update(for: "b", bounds: bounds), .apply(distant))
    }

    func testRemovingAllReturnsEachWindowOnce() {
        var regions = regions(["a": [1, 2], "b": [3]])
        XCTAssertEqual(regions.removeAll().sorted(), ["a", "b"])
        XCTAssertEqual(regions.removeAll(), [])
        XCTAssertEqual(regions.update(for: "a", bounds: [1: left]), .unchanged)
    }
}
