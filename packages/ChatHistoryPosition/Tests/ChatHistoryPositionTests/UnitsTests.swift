import XCTest
#if canImport(QuartzCore)
import QuartzCore
#endif
@testable import ChatHistoryPosition

final class UnitsTests: XCTestCase {
    private let lines = Lines(viewportPx: 2_000, topPx: 200, bottomPx: 1_800, restGapPx: 40, topClearancePx: 80, scale: .two)

    private func assertConversion(_ convert: (Double) -> Px, _ cases: [(Double, Px)], file: StaticString = #filePath, line: UInt = #line) {
        for (input, expected) in cases { XCTAssertEqual(convert(input), expected, "input \(input)", file: file, line: line) }
    }

    func testLinesVisibilityMidAndMetrics() {
        for (top, bottom, visible): (Px, Px, Px) in [
            (100, 200, 0), (100, 201, 1), (1_800, 1_900, 0), (1_799, 1_900, 1),
            (0, 2_000, 1_600), (500, 700, 200), (0, 150, 0), (1_900, 2_000, 0), (600, 600, 0),
        ] {
            XCTAssertEqual(lines.visiblePx(screenTop: top, screenBottom: bottom), visible)
            XCTAssertEqual(lines.isVisible(screenTop: top, screenBottom: bottom), visible > 0)
        }
        for (top, bottom, full): (Px, Px, Bool) in [
            (200, 1_800, true), (200, 201, true), (1_799, 1_800, true),
            (199, 1_800, false), (200, 1_801, false), (199, 300, false), (1_700, 1_801, false),
        ] {
            XCTAssertEqual(lines.isFullyVisible(screenTop: top, screenBottom: bottom), full)
        }
        for (top, bottom, expected): (Px, Px, Px) in [(200, 1_800, 1_000), (1, 4, 2), (-3, 0, -2), (-3, -2, -3), (-4, 0, -2), (0, 1, 0)] {
            XCTAssertEqual(Lines(viewportPx: 100, topPx: top, bottomPx: bottom, scale: .two).midPx, expected)
        }
        XCTAssertEqual([lines.readablePx, lines.pinLinePx, lines.y(.top), lines.y(.mid), lines.y(.bottom), lines.epsilonPx], [1_600, 1_760, 200, 1_000, 1_800, 1])
        XCTAssertEqual(Lines(viewportPx: 100, topPx: 0, bottomPx: 100, scale: PixelScale(factor: 1)).epsilonPx, 0)
    }

    func testMotionCurveNavigationControlPointsAndSpringDuration() {
#if canImport(QuartzCore)
        let fn = CAMediaTimingFunction(controlPoints: 0.5, 1.0 + 0.4 / 3.0, 1.0, 1.0)
        var first: [Float] = [0, 0], second: [Float] = [0, 0]
        fn.getControlPoint(at: 1, values: &first)
        fn.getControlPoint(at: 2, values: &second)
        XCTAssertEqual(MotionCurve.navigation, .bezier(x1: Double(first[0]), y1: Double(first[1]), x2: Double(second[0]), y2: Double(second[1]), duration: 0.35))
#else
        guard case let .bezier(x1, y1, x2, y2, duration) = MotionCurve.navigation else {
            return XCTFail("navigation must be a bezier curve")
        }
        XCTAssertEqual(x1, 0.5, accuracy: 1e-6)
        XCTAssertEqual(y1, Double(Float(1.0 + 0.4 / 3.0)), accuracy: 1e-6)
        XCTAssertEqual(x2, 1.0, accuracy: 1e-6)
        XCTAssertEqual(y2, 1.0, accuracy: 1e-6)
        XCTAssertEqual(duration, 0.35, accuracy: 1e-12)
#endif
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
        var geometry = RowGeometry()
        geometry.insert(rows, at: 0)
        XCTAssertEqual(geometry.totalPx, rows[0].heightPx + rows[1].heightPx)
    }

    func testDecodingValidatesPixelScaleAndRowSpecBounds() throws {
        let decoder = JSONDecoder(), encoder = JSONEncoder()
        XCTAssertEqual(try decoder.decode(PixelScale.self, from: Data(#"{"factor":2}"#.utf8)), .two)
        XCTAssertEqual(try decoder.decode(PixelScale.self, from: Data(#"{"factor":64}"#.utf8)).factor, 64)
        for corrupt in [#"{"factor":0}"#, #"{"factor":-1}"#, #"{"factor":65}"#, #"{"factor":9223372036854775807}"#] {
            XCTAssertThrowsError(try decoder.decode(PixelScale.self, from: Data(corrupt.utf8))) {
                if case DecodingError.dataCorrupted = $0 {} else { XCTFail("\(corrupt): \($0)") }
            }
        }
        XCTAssertThrowsError(try decoder.decode(Lines.self, from: Data(#"{"viewportPx":10,"topPx":0,"bottomPx":10,"restGapPx":0,"topClearancePx":0,"scale":{"factor":0}}"#.utf8)))
        XCTAssertEqual(try decoder.decode(Lines.self, from: encoder.encode(lines)), lines)
        XCTAssertEqual(try decoder.decode(PixelScale.self, from: encoder.encode(PixelScale(factor: 3))).factor, 3)

        let spec = RowSpec(key: RowKey(7), heightPx: 77, flags: [.dateHeader], order: HistoryOrder(major: 9, minor: -1), isArrival: true)
        XCTAssertEqual(try decoder.decode(RowSpec.self, from: encoder.encode(spec)), spec)
        func encoded(heightPx: Px) throws -> Data {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(spec)) as? [String: Any])
            object["heightPx"] = NSNumber(value: heightPx)
            return try JSONSerialization.data(withJSONObject: object)
        }
        for corrupt in [Px(Int32.max) + 1, Px(UInt32.max) + 1, -1, Px.min, Px.max] {
            XCTAssertThrowsError(try decoder.decode(RowSpec.self, from: encoded(heightPx: corrupt))) {
                if case DecodingError.dataCorrupted = $0 {} else { XCTFail("\(corrupt): \($0)") }
            }
        }
        for edge in [Px(0), Px(Int32.max)] {
            let decoded = try decoder.decode(RowSpec.self, from: encoded(heightPx: edge))
            XCTAssertEqual(decoded.heightPx, edge)
            XCTAssertEqual(decoded.key, spec.key)
            XCTAssertEqual(decoded.flags, spec.flags)
            XCTAssertEqual(decoded.order, spec.order)
            XCTAssertEqual(decoded.isArrival, spec.isArrival)
        }
    }
}
