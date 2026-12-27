import XCTest
@testable import NewsUI

final class NewsReactionGeometryTests: XCTestCase {
    let source = CGRect(x: 10, y: 30, width: 20, height: 12)
    let icon = CGRect(x: 100, y: 60, width: 16, height: 20)

    func testFlightConvertsOnlyAcrossWindows() throws {
        let local = try XCTUnwrap(NewsReactionGeometry.flight(from: source, to: icon, reduced: false, sameWindow: true) { _ in
            XCTFail("Unexpected screen conversion")
            return .zero
        })
        XCTAssertEqual(local.start, CGPoint(x: 20, y: 36))
        let remote = try XCTUnwrap(NewsReactionGeometry.flight(from: source, to: icon, reduced: false, sameWindow: false) {
            $0.offsetBy(dx: -200, dy: 90)
        })
        XCTAssertEqual(remote.start, CGPoint(x: -180, y: 126))
        XCTAssertEqual(remote.end, CGPoint(x: 108, y: 70))
        XCTAssertEqual(local.end, remote.end)
    }

    func testSkippedFlightsAndOverlayInBothDirections() {
        XCTAssertNil(NewsReactionGeometry.flight(from: source, to: icon, reduced: true, sameWindow: false) { $0 })
        XCTAssertNil(NewsReactionGeometry.flight(from: nil, to: icon, reduced: false, sameWindow: true) { $0 })
        let size = CGSize(width: 80, height: 80)
        XCTAssertEqual(NewsReactionGeometry.origin(icon: icon, animation: size) { CGPoint(x: $0.x - 10, y: 300 - $0.y) }, CGPoint(x: 58, y: 190))
        XCTAssertEqual(NewsReactionGeometry.origin(icon: icon, animation: size) { CGPoint(x: $0.x - 10, y: $0.y) }, CGPoint(x: 58, y: 30))
    }
}
