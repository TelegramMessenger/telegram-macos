import XCTest
@testable import ChatHistoryPosition

final class UnitsTests: XCTestCase {
    private let lines = Lines(viewportPx: 2_000, topPx: 200, bottomPx: 1_800, restGapPx: 40, topClearancePx: 80, scale: .two)

    private func assertConversion(_ convert: (Double) -> Px, _ cases: [(Double, Px)], file: StaticString = #filePath, line: UInt = #line) {
        for (input, expected) in cases { XCTAssertEqual(convert(input), expected, "input \(input)", file: file, line: line) }
    }

    func testLinesEpsilon() {
        XCTAssertEqual(lines.epsilonPx, 1)
        XCTAssertEqual(Lines(viewportPx: 100, topPx: 0, bottomPx: 100, scale: PixelScale(factor: 1)).epsilonPx, 0)
    }

    func testMotionCurveNavigationControlPointsAndSpringDuration() {
        let overshoot: Float = 1.0 + 0.4 / 3.0
        XCTAssertEqual(MotionCurve.navigation, .bezier(x1: 0.5, y1: Double(overshoot), x2: 1, y2: 1, duration: 0.35))
        let omega = 9.23 / 0.35
        XCTAssertEqual(MotionCurve.spring(mass: 1, stiffness: omega * omega, damping: 2 * omega, duration: 0.35, delay: 0.1).duration, 0.45, accuracy: 1e-12)
    }

    func testPixelScaleConversionsBoundsAndClamping() {
        let maxHeight = Px(Int32.max), limit = PixelScale.limitPx
        XCTAssertEqual(RowSpec.maxHeightPx, maxHeight)
        XCTAssertEqual(limit, 1 << 53)
        XCTAssertEqual(PixelScale.factorRange, 1...64)
        assertConversion(PixelScale.two.heightPx, [
            (10.25, 21), (10, 20), (10.5, 21), (0.0001, 1), (0, 0), (-3, 0),
            (.nan, 2), (.infinity, 2), (-.infinity, 2), (.greatestFiniteMagnitude, maxHeight), (1e10, maxHeight), (1e300, maxHeight), (-.greatestFiniteMagnitude, 0),
        ])
        assertConversion(PixelScale(factor: 1).heightPx, [(10.25, 11), (2_147_483_647, maxHeight), (2_147_483_648, maxHeight)])
        XCTAssertEqual(PixelScale(factor: 3).heightPx(1.0 / 3.0), 1)
        XCTAssertEqual(PixelScale(factor: 3).heightPx(.nan), 3)
        assertConversion(PixelScale.two.px, [
            (-0.25, -1), (0.25, 1), (0.24, 0), (-0.24, 0), (10.75, 22), (-10.75, -22), (.nan, 0), (.infinity, 0), (-.infinity, 0),
            (1e19, limit), (-1e19, -limit), (.greatestFiniteMagnitude, limit), (-.greatestFiniteMagnitude, -limit),
        ])
        assertConversion(PixelScale(factor: 1).px, [(2.5, 3), (-2.5, -3), (Double(1 << 52), 1 << 52)])
        XCTAssertEqual([PixelScale.two.points(21), PixelScale.two.points(-3), PixelScale(factor: 1).points(7)], [10.5, -1.5, 7])
        for value: Px in [0, 1, 7, 255, 1_000_001] {
            XCTAssertEqual(PixelScale.two.px(PixelScale.two.points(value)), value)
            XCTAssertEqual(PixelScale.two.heightPx(PixelScale.two.points(value)), value)
        }
        assertConversion({ PixelScale(backingScale: $0).factor }, [(0, 1), (1, 1), (1.5, 2), (2, 2), (3, 3), (-2, 1), (.nan, 1), (.infinity, 1), (1e9, 64)])
        for (input, expected): (Int64, Int64) in [(0, 1), (-5, 1), (64, 64), (1_000, 64), (.max, 64)] {
            XCTAssertEqual(PixelScale(factor: input).factor, expected)
        }
    }

    func testRowSpecHeightClampingAndMutation() {
        let maxHeight = Px(Int32.max)
        XCTAssertEqual(RowSpec(key: RowKey(1), heightPx: -4, order: HistoryOrder(major: 1)).heightPx, 0)
        XCTAssertEqual(RowSpec(key: RowKey(1), heightPx: maxHeight + 10, order: HistoryOrder(major: 1)).heightPx, maxHeight)
        var spec = RowSpec(key: RowKey(1), heightPx: 77, order: HistoryOrder(major: 1))
        for (height, expected): (Px, Px) in [(maxHeight + 10, maxHeight), (Px(UInt32.max) + 1, maxHeight), (-4, 0), (maxHeight, maxHeight), (0, 0), (120, 120)] {
            spec.heightPx = height
            XCTAssertEqual(spec.heightPx, expected)
        }
        spec.heightPx = maxHeight; spec.heightPx += 1
        XCTAssertEqual(spec.heightPx, maxHeight)
        var rows = [RowSpec(key: RowKey(1), heightPx: 10, order: HistoryOrder(major: 1)), RowSpec(key: RowKey(2), heightPx: 20, order: HistoryOrder(major: 2))]
        rows[0].heightPx = Px(UInt32.max) + 1; rows[1].heightPx = -1
        let engine = PositionEngine(lines: lines)
        _ = engine.openFixture(rows, initialLines: lines)
        XCTAssertEqual(engine.rows.last?.bottomPx, rows[0].heightPx + rows[1].heightPx)
    }
}
