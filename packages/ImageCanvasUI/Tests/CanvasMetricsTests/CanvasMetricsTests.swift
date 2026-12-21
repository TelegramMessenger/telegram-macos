import CanvasMetrics
import XCTest

final class CanvasMetricsTests: XCTestCase {
    func testMarkerAndPenWidthsAcrossNormalizedRange() {
        let expected: [(CanvasMetrics.Brush, Double, Double)] = [
            (.marker, 0, 19.2), (.marker, 0.5, 96), (.marker, 1, 172.8),
            (.pen, 0, 3.84), (.pen, 0.5, 69.12), (.pen, 1, 134.4),
        ]
        for (brush, normalized, width) in expected {
            XCTAssertEqual(CanvasMetrics.strokeWidth(brush, normalized: normalized, width: 1920, height: 1080), width, accuracy: 1e-9, "\(brush) at \(normalized)")
        }
    }

    func testTinyCanvasKeepsMinimumWidths() {
        XCTAssertEqual(CanvasMetrics.strokeWidth(.marker, normalized: 0, width: 100, height: 50), 10)
        XCTAssertEqual(CanvasMetrics.strokeWidth(.marker, normalized: 0.5, width: 100, height: 50), 15)
        XCTAssertEqual(CanvasMetrics.strokeWidth(.marker, normalized: 1, width: 100, height: 50), 20)
        XCTAssertEqual(CanvasMetrics.strokeWidth(.pen, normalized: 0, width: 100, height: 50), 1)
        XCTAssertEqual(CanvasMetrics.strokeWidth(.pen, normalized: 0.5, width: 100, height: 50), 5.5)
        XCTAssertEqual(CanvasMetrics.strokeWidth(.pen, normalized: 1, width: 100, height: 50), 10)
        XCTAssertEqual(CanvasMetrics.strokeWidth(.pen, normalized: 0, width: 0, height: 0), 1)
        XCTAssertEqual(CanvasMetrics.entityLineWidth(normalized: 0.5, width: 100, height: 50), 10)
        XCTAssertEqual(CanvasMetrics.unit(width: 0, height: 0), 0)
    }

    func testEntityLineWidthAndUnitAt1920() {
        XCTAssertEqual(CanvasMetrics.unit(width: 1920, height: 1080), 1)
        XCTAssertEqual(CanvasMetrics.unit(width: 960, height: 540), 0.5)
        XCTAssertEqual(CanvasMetrics.entityLineWidth(normalized: 0, width: 1920, height: 1080), 19.2, accuracy: 1e-9)
        XCTAssertEqual(CanvasMetrics.entityLineWidth(normalized: 0.5, width: 1920, height: 1080), 57.6, accuracy: 1e-9)
        XCTAssertEqual(CanvasMetrics.entityLineWidth(normalized: 1, width: 1920, height: 1080), 96, accuracy: 1e-9)
    }

    func testSwappedAxesUseTheLongerSide() {
        for brush in [CanvasMetrics.Brush.marker, .pen] {
            for normalized in [0, 0.25, 0.5, 1.0] {
                XCTAssertEqual(
                    CanvasMetrics.strokeWidth(brush, normalized: normalized, width: 1080, height: 1920),
                    CanvasMetrics.strokeWidth(brush, normalized: normalized, width: 1920, height: 1080)
                )
            }
        }
        XCTAssertEqual(CanvasMetrics.entityLineWidth(normalized: 0.3, width: 50, height: 3000), CanvasMetrics.entityLineWidth(normalized: 0.3, width: 3000, height: 50))
        XCTAssertEqual(CanvasMetrics.unit(width: 1080, height: 1920), 1)
    }
}
