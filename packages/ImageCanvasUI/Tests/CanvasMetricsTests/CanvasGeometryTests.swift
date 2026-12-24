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

    func testDensePointsHandlesShortCurvesAndClampsSteps() {
        XCTAssertTrue(CanvasVectorGeometry.densePoints([]).isEmpty)
        let single = CanvasVectorGeometry.densePoints([(x: 3, y: 4)])
        XCTAssertEqual(single.count, 1)
        XCTAssertEqual(single[0].x, 3, accuracy: tolerance)
        XCTAssertEqual(single[0].y, 4, accuracy: tolerance)
        let pair = CanvasVectorGeometry.densePoints([(x: 0, y: 0), (x: 10, y: 0)])
        XCTAssertEqual(pair.count, 2)

        let shortCurve = CanvasVectorGeometry.densePoints([(x: 0, y: 0), (x: 1, y: 0), (x: 2, y: 0)])
        XCTAssertEqual(shortCurve.count, 4)
        XCTAssertEqual(shortCurve.first!.x, 0, accuracy: tolerance)
        XCTAssertEqual(shortCurve.last!.x, 2, accuracy: tolerance)

        let curved = CanvasVectorGeometry.densePoints([(x: 0, y: 0), (x: 10, y: 10), (x: 20, y: 0)])
        XCTAssertGreaterThan(curved.count, 4)
        XCTAssertEqual(curved.first!.x, 0, accuracy: tolerance)
        XCTAssertEqual(curved.first!.y, 0, accuracy: tolerance)
        XCTAssertEqual(curved.last!.x, 20, accuracy: tolerance)
        XCTAssertEqual(curved.last!.y, 0, accuracy: tolerance)
        XCTAssertTrue(curved.contains { $0.y > 4 })

        let longSegment = CanvasVectorGeometry.densePoints([(x: 0, y: 0), (x: 500, y: 0), (x: 1000, y: 0)])
        XCTAssertEqual(longSegment.count, 50)
    }

    func testArrowHeadGeometryAndEdgeCases() throws {
        XCTAssertNil(CanvasVectorGeometry.arrowHead(points: [], lineWidth: 2, canvasWidth: 100, canvasHeight: 100))
        XCTAssertNil(CanvasVectorGeometry.arrowHead(points: [(x: 0, y: 0), (x: 50, y: 0)], lineWidth: 2, canvasWidth: 100, canvasHeight: 100))
        XCTAssertNil(CanvasVectorGeometry.arrowHead(points: [(x: 5, y: 5), (x: 5, y: 5), (x: 5, y: 5)], lineWidth: 2, canvasWidth: 100, canvasHeight: 100))
        XCTAssertNil(CanvasVectorGeometry.arrowHead(points: [(x: 0, y: 0), (x: 2, y: 0), (x: 4, y: 0)], lineWidth: 2, canvasWidth: 100, canvasHeight: 100))

        let basic = try XCTUnwrap(CanvasVectorGeometry.arrowHead(points: [(x: 0, y: 0), (x: 50, y: 0), (x: 100, y: 0)], lineWidth: 2, canvasWidth: 200, canvasHeight: 100))
        XCTAssertEqual(basic.count, 3)
        XCTAssertEqual(basic[1].x, 100, accuracy: tolerance)
        XCTAssertEqual(basic[1].y, 0, accuracy: tolerance)
        XCTAssertEqual(hypot(basic[0].x - basic[1].x, basic[0].y - basic[1].y), 10, accuracy: tolerance)
        XCTAssertEqual(hypot(basic[2].x - basic[1].x, basic[2].y - basic[1].y), 10, accuracy: tolerance)
        XCTAssertEqual(basic[0].x, 100 + 10 * cos(.pi - 0.45), accuracy: tolerance)
        XCTAssertEqual(basic[0].y, 10 * sin(.pi - 0.45), accuracy: tolerance)
        XCTAssertEqual(basic[2].x, 100 + 10 * cos(.pi + 0.45), accuracy: tolerance)
        XCTAssertEqual(basic[2].y, 10 * sin(.pi + 0.45), accuracy: tolerance)

        let scaled = try XCTUnwrap(CanvasVectorGeometry.arrowHead(points: [(x: 0, y: 0), (x: 100, y: 0), (x: 200, y: 0)], lineWidth: 2, canvasWidth: 1000, canvasHeight: 500))
        XCTAssertEqual(hypot(scaled[0].x - scaled[1].x, scaled[0].y - scaled[1].y), 20, accuracy: tolerance)

        let thick = try XCTUnwrap(CanvasVectorGeometry.arrowHead(points: [(x: 0, y: 0), (x: 100, y: 0), (x: 200, y: 0)], lineWidth: 12, canvasWidth: 500, canvasHeight: 500))
        XCTAssertEqual(hypot(thick[0].x - thick[1].x, thick[0].y - thick[1].y), 36, accuracy: tolerance)
    }

    func testAThickArrowOnALargePhotoKeepsItsHead() throws {
        let stroke = (0 ... 100).map { (x: 22.0 * Double($0), y: 0.0) }
        let head = try XCTUnwrap(CanvasVectorGeometry.arrowHead(points: stroke, lineWidth: 320, canvasWidth: 4032, canvasHeight: 3024))
        XCTAssertEqual(hypot(head[0].x - head[1].x, head[0].y - head[1].y), 960, accuracy: tolerance)
        XCTAssertEqual(head[0].x, 2200 - 960 * cos(0.45), accuracy: tolerance)
    }

    func testMarkerStampsSpacingAndBrushAlphaClamping() {
        XCTAssertTrue(CanvasVectorGeometry.markerStamps(points: [], weight: 16).isEmpty)

        let line = [(x: 0.0, y: 0.0), (x: 10.0, y: 0.0), (x: 20.0, y: 0.0)]
        let fine = CanvasVectorGeometry.markerStamps(points: line, weight: 8)
        let coarse = CanvasVectorGeometry.markerStamps(points: line, weight: 160)
        XCTAssertGreaterThan(fine.count, coarse.count)
        XCTAssertEqual(coarse.first!.x, 0, accuracy: tolerance)
        for pair in zip(coarse, coarse.dropFirst()) {
            XCTAssertGreaterThanOrEqual(hypot(pair.1.x - pair.0.x, pair.1.y - pair.0.y), 10 - tolerance)
        }
        for pair in zip(fine, fine.dropFirst()) {
            XCTAssertGreaterThanOrEqual(hypot(pair.1.x - pair.0.x, pair.1.y - pair.0.y), 1 - tolerance)
        }

        XCTAssertEqual(CanvasVectorGeometry.markerBrushAlpha(alpha: 0.5, weight: 1), 1.0, accuracy: tolerance)
        XCTAssertEqual(CanvasVectorGeometry.markerBrushAlpha(alpha: 0.1, weight: 16), 0.1 / 16.0 * 5.5, accuracy: tolerance)
        XCTAssertEqual(CanvasVectorGeometry.markerBrushAlpha(alpha: 0.8, weight: 320), 0.275, accuracy: tolerance)
        XCTAssertEqual(CanvasVectorGeometry.markerBrushAlpha(alpha: 0.1, weight: 4), 0.1375, accuracy: tolerance)
    }
}
