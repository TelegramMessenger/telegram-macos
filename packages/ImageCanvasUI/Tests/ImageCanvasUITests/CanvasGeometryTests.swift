import XCTest
@testable import ImageCanvasUI

final class CanvasGeometryTests: XCTestCase {
    private let tolerance: CGFloat = 1e-9

    func testRotationAndFlipCanvasTransform() {
        let identity = EditImageCanvasTransform(size: CGSize(width: 200, height: 100), angle: 0, flipped: false)
        XCTAssertEqual(identity.size.width, 200, accuracy: tolerance)
        XCTAssertEqual(identity.size.height, 100, accuracy: tolerance)
        XCTAssertEqual(identity.radians, 0, accuracy: tolerance)
        let unchanged = identity.apply(CGPoint(x: 40, y: 25))
        XCTAssertEqual(unchanged.x, 40, accuracy: tolerance)
        XCTAssertEqual(unchanged.y, 25, accuracy: tolerance)

        let rotated = EditImageCanvasTransform(size: CGSize(width: 200, height: 100), angle: 90, flipped: false)
        XCTAssertEqual(rotated.size.width, 100, accuracy: tolerance)
        XCTAssertEqual(rotated.size.height, 200, accuracy: tolerance)
        let mapped = rotated.apply(CGPoint(x: 0, y: 0))
        XCTAssertEqual(mapped.x, 100, accuracy: tolerance)
        XCTAssertEqual(mapped.y, 0, accuracy: tolerance)

        let flipped = EditImageCanvasTransform(size: CGSize(width: 200, height: 100), angle: 0, flipped: true)
        let mirrored = flipped.apply(CGPoint(x: 40, y: 25))
        XCTAssertEqual(mirrored.x, 160, accuracy: tolerance)
        XCTAssertEqual(mirrored.y, 25, accuracy: tolerance)
    }

    func testArrowHeadGeometryAndEdgeCases() throws {
        XCTAssertNil(CanvasVectorGeometry.arrowHead(points: [], lineWidth: 2, canvasSize: CGSize(width: 100, height: 100)))
        XCTAssertNil(CanvasVectorGeometry.arrowHead(points: [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 0)], lineWidth: 2, canvasSize: CGSize(width: 100, height: 100)))

        let basic = try XCTUnwrap(CanvasVectorGeometry.arrowHead(points: [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 0), CGPoint(x: 100, y: 0)], lineWidth: 2, canvasSize: CGSize(width: 200, height: 100)))
        XCTAssertEqual(basic.count, 3)
        XCTAssertEqual(basic[1].x, 100, accuracy: tolerance)
        XCTAssertEqual(basic[1].y, 0, accuracy: tolerance)
        XCTAssertEqual(basic[0].x, 100 + 10 * cos(.pi - 0.45), accuracy: tolerance)
        XCTAssertEqual(basic[0].y, 10 * sin(.pi - 0.45), accuracy: tolerance)
        XCTAssertEqual(basic[2].x, 100 + 10 * cos(.pi + 0.45), accuracy: tolerance)
        XCTAssertEqual(basic[2].y, 10 * sin(.pi + 0.45), accuracy: tolerance)
    }

    func testMarkerStampsSpacingAndBrushAlphaClamping() {
        XCTAssertTrue(CanvasVectorGeometry.markerStamps(points: [], weight: 16).isEmpty)

        let line = [CGPoint(x: 0.0, y: 0.0), CGPoint(x: 10.0, y: 0.0), CGPoint(x: 20.0, y: 0.0)]
        let fine = CanvasVectorGeometry.markerStamps(points: line, weight: 8)
        let coarse = CanvasVectorGeometry.markerStamps(points: line, weight: 160)
        XCTAssertGreaterThan(fine.count, coarse.count)
        XCTAssertEqual(coarse.first!.x, 0, accuracy: tolerance)

        XCTAssertEqual(CanvasVectorGeometry.markerBrushAlpha(alpha: 0.5, weight: 1), 1.0, accuracy: tolerance)
        XCTAssertEqual(CanvasVectorGeometry.markerBrushAlpha(alpha: 0.1, weight: 16), 0.1 / 16.0 * 5.5, accuracy: tolerance)
        XCTAssertEqual(CanvasVectorGeometry.markerBrushAlpha(alpha: 0.8, weight: 320), 0.275, accuracy: tolerance)
        XCTAssertEqual(CanvasVectorGeometry.markerBrushAlpha(alpha: 0.1, weight: 4), 0.1375, accuracy: tolerance)
    }
}
