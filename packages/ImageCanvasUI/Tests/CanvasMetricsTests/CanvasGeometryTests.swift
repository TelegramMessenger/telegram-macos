import CanvasMetrics
import XCTest

final class CanvasGeometryTests: XCTestCase {
    private let tolerance = 1e-9

    func testRotationAndFlipCanvasTransform() {
        let identity = CanvasTransform(width: 200, height: 100, angle: 0, flipped: false)
        XCTAssertEqual(identity.width, 200, accuracy: tolerance)
        XCTAssertEqual(identity.height, 100, accuracy: tolerance)
        XCTAssertEqual(identity.radians, 0, accuracy: tolerance)
        let unchanged = identity.apply(x: 40, y: 25)
        XCTAssertEqual(unchanged.x, 40, accuracy: tolerance)
        XCTAssertEqual(unchanged.y, 25, accuracy: tolerance)

        let rotated = CanvasTransform(width: 200, height: 100, angle: 90, flipped: false)
        XCTAssertEqual(rotated.width, 100, accuracy: tolerance)
        XCTAssertEqual(rotated.height, 200, accuracy: tolerance)
        let mapped = rotated.apply(x: 0, y: 0)
        XCTAssertEqual(mapped.x, 100, accuracy: tolerance)
        XCTAssertEqual(mapped.y, 0, accuracy: tolerance)

        let flipped = CanvasTransform(width: 200, height: 100, angle: 0, flipped: true)
        let mirrored = flipped.apply(x: 40, y: 25)
        XCTAssertEqual(mirrored.x, 160, accuracy: tolerance)
        XCTAssertEqual(mirrored.y, 25, accuracy: tolerance)
    }

    func testVectorMidPointRoundTripBothSides() {
        let start = (x: 10.0, y: 20.0)
        let end = (x: 110.0, y: 20.0)

        let positiveMid = CanvasVectorGeometry.midPoint(start: start, end: end, mid: (x: 0.5, y: 0.25))
        XCTAssertEqual(positiveMid.x, 60, accuracy: tolerance)
        XCTAssertEqual(positiveMid.y, 45, accuracy: tolerance)
        let positiveBack = CanvasVectorGeometry.normalizedMid(start: start, end: end, midPoint: positiveMid)
        XCTAssertEqual(positiveBack.x, 0.5, accuracy: tolerance)
        XCTAssertEqual(positiveBack.y, 0.25, accuracy: tolerance)

        let negativeMid = CanvasVectorGeometry.midPoint(start: start, end: end, mid: (x: 0.3, y: -0.2))
        XCTAssertEqual(negativeMid.x, 40, accuracy: tolerance)
        XCTAssertEqual(negativeMid.y, 0, accuracy: tolerance)
        let negativeBack = CanvasVectorGeometry.normalizedMid(start: start, end: end, midPoint: negativeMid)
        XCTAssertEqual(negativeBack.x, 0.3, accuracy: tolerance)
        XCTAssertEqual(negativeBack.y, -0.2, accuracy: tolerance)
    }

    func testDegenerateVectorUsesSafeMinimumDistance() {
        let result = CanvasVectorGeometry.normalizedMid(start: (x: 5, y: 5), end: (x: 5, y: 5), midPoint: (x: 5, y: 5))
        XCTAssertEqual(result.x, 0, accuracy: tolerance)
        XCTAssertEqual(result.y, 0, accuracy: tolerance)
    }
}
