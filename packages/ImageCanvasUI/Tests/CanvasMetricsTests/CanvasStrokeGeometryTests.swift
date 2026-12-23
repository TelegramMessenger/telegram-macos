import CanvasMetrics
import XCTest

final class CanvasStrokeGeometryTests: XCTestCase {
    private let tolerance = 1e-9

    func testDensePointsShortInputsReturnUnchanged() {
        XCTAssertEqual(CanvasStrokeGeometry.densePoints([]), [])
        let one = [CanvasPoint(x: 3, y: 4)]
        XCTAssertEqual(CanvasStrokeGeometry.densePoints(one), one)
        let two = [CanvasPoint(x: 0, y: 0), CanvasPoint(x: 10, y: 20)]
        XCTAssertEqual(CanvasStrokeGeometry.densePoints(two), two)
    }

    func testDensePointsSubdividesQuadraticCurvesAndClampsSteps() {
        let shortCurve = [
            CanvasPoint(x: 0, y: 0),
            CanvasPoint(x: 0.5, y: 0),
            CanvasPoint(x: 1, y: 0),
        ]
        let shortDense = CanvasStrokeGeometry.densePoints(shortCurve)
        XCTAssertEqual(shortDense.count, 4)
        XCTAssertEqual(shortDense.first, shortCurve.first)
        XCTAssertEqual(shortDense.last, shortCurve.last)

        let curved = [
            CanvasPoint(x: 0, y: 0),
            CanvasPoint(x: 10, y: 20),
            CanvasPoint(x: 30, y: 0),
        ]
        let curvedDense = CanvasStrokeGeometry.densePoints(curved)
        XCTAssertGreaterThan(curvedDense.count, 4)
        XCTAssertEqual(curvedDense.first, curved.first)
        XCTAssertEqual(curvedDense.last, curved.last)
        let midY = curvedDense.map(\.y).max() ?? 0
        XCTAssertGreaterThan(midY, 10)

        let hugeCurve = [
            CanvasPoint(x: 0, y: 0),
            CanvasPoint(x: 1000, y: 1000),
            CanvasPoint(x: 2000, y: 0),
        ]
        let hugeDense = CanvasStrokeGeometry.densePoints(hugeCurve)
        XCTAssertEqual(hugeDense.count, 50)
    }

    func testArrowHeadRejectsShortPathsAndComputesSymmetricArms() throws {
        let tooFew = [CanvasPoint(x: 0, y: 0), CanvasPoint(x: 100, y: 0)]
        XCTAssertNil(CanvasStrokeGeometry.arrowHead(points: tooFew, lineWidth: 4, width: 500, height: 500))

        let tooShort = [
            CanvasPoint(x: 0, y: 0),
            CanvasPoint(x: 1, y: 0),
            CanvasPoint(x: 2, y: 0),
        ]
        XCTAssertNil(CanvasStrokeGeometry.arrowHead(points: tooShort, lineWidth: 4, width: 500, height: 500))

        let horizontal = [
            CanvasPoint(x: 0, y: 0),
            CanvasPoint(x: 100, y: 0),
            CanvasPoint(x: 200, y: 0),
        ]
        let head = try XCTUnwrap(CanvasStrokeGeometry.arrowHead(points: horizontal, lineWidth: 4, width: 500, height: 300))
        XCTAssertEqual(head.tip, CanvasPoint(x: 200, y: 0))
        let expectedLength = max(max(10.0, 500.0 * 0.02), 4.0 * 3.0)
        XCTAssertEqual(hypot(head.start.x - head.tip.x, head.start.y - head.tip.y), expectedLength, accuracy: tolerance)
        XCTAssertEqual(hypot(head.end.x - head.tip.x, head.end.y - head.tip.y), expectedLength, accuracy: tolerance)
        XCTAssertEqual(head.start.x, 200 - expectedLength * cos(0.45), accuracy: tolerance)
        XCTAssertEqual(head.end.x, 200 - expectedLength * cos(0.45), accuracy: tolerance)
        XCTAssertEqual(head.start.y, -head.end.y, accuracy: tolerance)
        XCTAssertEqual(abs(head.start.y), expectedLength * sin(0.45), accuracy: tolerance)
    }

    func testMarkerStampsSpacingAndAlphaScaling() {
        let points = [
            CanvasPoint(x: 0, y: 0),
            CanvasPoint(x: 10, y: 0),
            CanvasPoint(x: 20, y: 0),
        ]
        let stamps = CanvasStrokeGeometry.markerStamps(points: points, lineWidth: 32, alpha: 0.5)
        XCTAssertEqual(stamps.step, 2, accuracy: tolerance)
        XCTAssertEqual(stamps.stampAlpha, min(1.0, 0.5 / 16.0 * 5.5), accuracy: tolerance)
        XCTAssertEqual(stamps.positions.first, CanvasPoint(x: 0, y: 0))
        for index in 1 ..< stamps.positions.count {
            let previous = stamps.positions[index - 1]
            let current = stamps.positions[index]
            XCTAssertGreaterThanOrEqual(hypot(current.x - previous.x, current.y - previous.y), stamps.step - tolerance)
        }

        let thin = CanvasStrokeGeometry.markerStamps(points: points, lineWidth: 8, alpha: 1.0)
        XCTAssertEqual(thin.step, 1.0, accuracy: tolerance)
        XCTAssertEqual(thin.stampAlpha, min(1.0, 1.0 / 8.0 * 5.5), accuracy: tolerance)

        let opaque = CanvasStrokeGeometry.markerStamps(points: points, lineWidth: 4, alpha: 1.0)
        XCTAssertEqual(opaque.stampAlpha, 1.0, accuracy: tolerance)
    }

    func testNeonParametersThresholdAndDimensions() {
        let bright = CanvasStrokeGeometry.neonParameters(width: 1000, height: 500, lightness: 0.5)
        XCTAssertEqual(bright.strokeWidth, 4.0, accuracy: tolerance)
        XCTAssertEqual(bright.shadowRadius, 10.0, accuracy: tolerance)
        XCTAssertEqual(bright.shift, 3000.0, accuracy: tolerance)
        XCTAssertFalse(bright.usesDarkFallback)

        let boundary = CanvasStrokeGeometry.neonParameters(width: 400, height: 800, lightness: 0.01)
        XCTAssertEqual(boundary.strokeWidth, 3.2, accuracy: tolerance)
        XCTAssertEqual(boundary.shadowRadius, 8.0, accuracy: tolerance)
        XCTAssertEqual(boundary.shift, 2600.0, accuracy: tolerance)
        XCTAssertFalse(boundary.usesDarkFallback)

        let dark = CanvasStrokeGeometry.neonParameters(width: 400, height: 800, lightness: 0.009)
        XCTAssertTrue(dark.usesDarkFallback)
    }

    func testVectorCurvePlanLineArrowAndTwoSided() throws {
        let start = CanvasPoint(x: 0, y: 0)
        let end = CanvasPoint(x: 100, y: 0)
        let mid = CanvasPoint(x: 0.5, y: 0.0)

        let line = CanvasVectorGeometry.curvePlan(start: start, end: end, mid: mid, lineWidth: 10, hasArrow: false, twoSided: false)
        XCTAssertEqual(line.lineStart, start)
        XCTAssertEqual(line.lineEnd, end)
        XCTAssertEqual(line.midPoint.x, 50, accuracy: tolerance)
        XCTAssertEqual(line.midPoint.y, 0, accuracy: tolerance)
        XCTAssertEqual(line.incoming.x + line.outgoing.x, 2 * line.midPoint.x, accuracy: tolerance)
        XCTAssertEqual(line.incoming.y + line.outgoing.y, 2 * line.midPoint.y, accuracy: tolerance)
        XCTAssertNil(line.endArrow)
        XCTAssertNil(line.startArrow)

        let ignoredTwoSided = CanvasVectorGeometry.curvePlan(start: start, end: end, mid: mid, lineWidth: 10, hasArrow: false, twoSided: true)
        XCTAssertEqual(ignoredTwoSided, line)

        let arrow = CanvasVectorGeometry.curvePlan(start: start, end: end, mid: mid, lineWidth: 10, hasArrow: true, twoSided: false)
        XCTAssertEqual(arrow.lineStart, start)
        XCTAssertEqual(arrow.lineEnd.x, 85, accuracy: tolerance)
        XCTAssertEqual(arrow.lineEnd.y, 0, accuracy: tolerance)
        let endArrow = try XCTUnwrap(arrow.endArrow)
        XCTAssertEqual(endArrow.0, end)
        XCTAssertEqual(endArrow.1.x, 70, accuracy: tolerance)
        XCTAssertEqual(endArrow.2.x, 70, accuracy: tolerance)
        XCTAssertEqual(endArrow.1.y, -15, accuracy: tolerance)
        XCTAssertEqual(endArrow.2.y, 15, accuracy: tolerance)
        XCTAssertNil(arrow.startArrow)

        let twoSided = CanvasVectorGeometry.curvePlan(start: start, end: end, mid: mid, lineWidth: 10, hasArrow: true, twoSided: true)
        XCTAssertEqual(twoSided.lineStart.x, 15, accuracy: tolerance)
        XCTAssertEqual(twoSided.lineStart.y, 0, accuracy: tolerance)
        XCTAssertEqual(twoSided.lineEnd.x, 85, accuracy: tolerance)
        XCTAssertEqual(twoSided.lineEnd.y, 0, accuracy: tolerance)
        let startArrow = try XCTUnwrap(twoSided.startArrow)
        XCTAssertEqual(startArrow.0, start)
        XCTAssertEqual(startArrow.1.x, 30, accuracy: tolerance)
        XCTAssertEqual(startArrow.2.x, 30, accuracy: tolerance)
        XCTAssertEqual(startArrow.1.y, 15, accuracy: tolerance)
        XCTAssertEqual(startArrow.2.y, -15, accuracy: tolerance)
    }

    func testFloatRGBAPackAndUnpackRoundTripAndPadding() throws {
        let pixels: [Float] = [
            0.0, 0.25, 0.5, 1.0,
            1.5, -0.5, 0.125, 0.75,
            0.2, 0.4, 0.6, 0.8,
            1.0, 0.0, 0.0, 1.0,
        ]
        let packed = GaussianBlur.packFloatRGBA(pixels)
        XCTAssertEqual(packed.count, 64)
        XCTAssertEqual(GaussianBlur.unpackFloatRGBA(packed, width: 2, height: 2, bytesPerRow: 32), pixels)

        var padded = [UInt8]()
        padded.append(contentsOf: packed[0 ..< 32])
        padded.append(contentsOf: [0xAA, 0xBB, 0xCC, 0xDD])
        padded.append(contentsOf: packed[32 ..< 64])
        XCTAssertEqual(GaussianBlur.unpackFloatRGBA(padded, width: 2, height: 2, bytesPerRow: 36), pixels)

        XCTAssertNil(GaussianBlur.unpackFloatRGBA(packed, width: 0, height: 2, bytesPerRow: 32))
        XCTAssertNil(GaussianBlur.unpackFloatRGBA(packed, width: 2, height: 0, bytesPerRow: 32))
        XCTAssertNil(GaussianBlur.unpackFloatRGBA(packed, width: 2, height: 2, bytesPerRow: 28))
        XCTAssertNil(GaussianBlur.unpackFloatRGBA(Array(packed.dropLast()), width: 2, height: 2, bytesPerRow: 32))
        XCTAssertNil(GaussianBlur.unpackFloatRGBA(packed, width: .max, height: 2, bytesPerRow: 32))
        XCTAssertNil(GaussianBlur.unpackFloatRGBA(packed, width: 1, height: .max, bytesPerRow: 32))
    }
}
