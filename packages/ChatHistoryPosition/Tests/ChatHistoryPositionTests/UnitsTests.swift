import XCTest
import ChatHistoryPosition

final class UnitsTests: XCTestCase {
    private let lines = Lines(viewportPx: 2_000, topPx: 200, bottomPx: 1_800, restGapPx: 40, topClearancePx: 80, scale: .two)

    func testVisibleMeansAtLeastOnePixelInsideTopAndBot() {
        XCTAssertEqual(lines.visiblePx(screenTop: 100, screenBottom: 200), 0)
        XCTAssertFalse(lines.isVisible(screenTop: 100, screenBottom: 200))
        XCTAssertEqual(lines.visiblePx(screenTop: 100, screenBottom: 201), 1)
        XCTAssertTrue(lines.isVisible(screenTop: 100, screenBottom: 201))

        XCTAssertEqual(lines.visiblePx(screenTop: 1_800, screenBottom: 1_900), 0)
        XCTAssertFalse(lines.isVisible(screenTop: 1_800, screenBottom: 1_900))
        XCTAssertEqual(lines.visiblePx(screenTop: 1_799, screenBottom: 1_900), 1)
        XCTAssertTrue(lines.isVisible(screenTop: 1_799, screenBottom: 1_900))

        XCTAssertEqual(lines.visiblePx(screenTop: 0, screenBottom: 2_000), 1_600)
        XCTAssertEqual(lines.visiblePx(screenTop: 500, screenBottom: 700), 200)
        XCTAssertEqual(lines.visiblePx(screenTop: 0, screenBottom: 150), 0)
        XCTAssertEqual(lines.visiblePx(screenTop: 1_900, screenBottom: 2_000), 0)
        XCTAssertEqual(lines.visiblePx(screenTop: 600, screenBottom: 600), 0)
    }

    func testFullyVisibleMeansWhollyInsideTopAndBot() {
        XCTAssertTrue(lines.isFullyVisible(screenTop: 200, screenBottom: 1_800))
        XCTAssertTrue(lines.isFullyVisible(screenTop: 200, screenBottom: 201))
        XCTAssertTrue(lines.isFullyVisible(screenTop: 1_799, screenBottom: 1_800))
        XCTAssertFalse(lines.isFullyVisible(screenTop: 199, screenBottom: 1_800))
        XCTAssertFalse(lines.isFullyVisible(screenTop: 200, screenBottom: 1_801))
        XCTAssertFalse(lines.isFullyVisible(screenTop: 199, screenBottom: 300))
        XCTAssertFalse(lines.isFullyVisible(screenTop: 1_700, screenBottom: 1_801))
    }

    func testMidIsTheFloorOfTheMeanOfTopAndBot() {
        func mid(_ top: Px, _ bottom: Px) -> Px {
            Lines(viewportPx: 100, topPx: top, bottomPx: bottom, scale: .two).midPx
        }
        XCTAssertEqual(mid(200, 1_800), 1_000)
        XCTAssertEqual(mid(1, 4), 2)
        XCTAssertEqual(mid(-3, 0), -2)
        XCTAssertEqual(mid(-3, -2), -3)
        XCTAssertEqual(mid(-4, 0), -2)
        XCTAssertEqual(mid(0, 1), 0)
        XCTAssertEqual(lines.readablePx, 1_600)
        XCTAssertEqual(lines.pinLinePx, 1_760)
        XCTAssertEqual(lines.y(.top), 200)
        XCTAssertEqual(lines.y(.mid), 1_000)
        XCTAssertEqual(lines.y(.bottom), 1_800)
        XCTAssertEqual(lines.epsilonPx, 1)
        XCTAssertEqual(Lines(viewportPx: 100, topPx: 0, bottomPx: 100, scale: .one).epsilonPx, 0)
    }

    func testHeightsRoundUpToWholePixels() {
        XCTAssertEqual(PixelScale.two.heightPx(10.25), 21)
        XCTAssertEqual(PixelScale.two.heightPx(10), 20)
        XCTAssertEqual(PixelScale.two.heightPx(10.5), 21)
        XCTAssertEqual(PixelScale.two.heightPx(0.0001), 1)
        XCTAssertEqual(PixelScale.two.heightPx(0), 0)
        XCTAssertEqual(PixelScale.two.heightPx(-3), 0)
        XCTAssertEqual(PixelScale.one.heightPx(10.25), 11)
        XCTAssertEqual(PixelScale(factor: 3).heightPx(1.0 / 3.0), 1)
    }

    func testNonFiniteHeightsBecomeOnePoint() {
        XCTAssertEqual(PixelScale.two.heightPx(.nan), 2)
        XCTAssertEqual(PixelScale.two.heightPx(.infinity), 2)
        XCTAssertEqual(PixelScale.two.heightPx(-.infinity), 2)
        XCTAssertEqual(PixelScale(factor: 3).heightPx(.nan), 3)
    }

    func testHugeFiniteHeightsClampToTheStorableMaximum() {
        XCTAssertEqual(RowSpec.maxHeightPx, Px(Int32.max))
        XCTAssertEqual(PixelScale.two.heightPx(Double.greatestFiniteMagnitude), Px(Int32.max))
        XCTAssertEqual(PixelScale.two.heightPx(1e10), Px(Int32.max))
        XCTAssertEqual(PixelScale.two.heightPx(1e300), Px(Int32.max))
        XCTAssertEqual(PixelScale.one.heightPx(2_147_483_647), 2_147_483_647)
        XCTAssertEqual(PixelScale.one.heightPx(2_147_483_648), Px(Int32.max))
        XCTAssertEqual(PixelScale.two.heightPx(-Double.greatestFiniteMagnitude), 0)
    }

    func testPositionsRoundToTheNearestPixelHalfAwayFromZero() {
        XCTAssertEqual(PixelScale.two.px(-0.25), -1)
        XCTAssertEqual(PixelScale.two.px(0.25), 1)
        XCTAssertEqual(PixelScale.two.px(0.24), 0)
        XCTAssertEqual(PixelScale.two.px(-0.24), 0)
        XCTAssertEqual(PixelScale.two.px(10.75), 22)
        XCTAssertEqual(PixelScale.two.px(-10.75), -22)
        XCTAssertEqual(PixelScale.one.px(2.5), 3)
        XCTAssertEqual(PixelScale.one.px(-2.5), -3)
        XCTAssertEqual(PixelScale.two.px(.nan), 0)
        XCTAssertEqual(PixelScale.two.px(.infinity), 0)
        XCTAssertEqual(PixelScale.two.px(-.infinity), 0)
    }

    func testHugeFinitePositionsClampToTheLimit() {
        XCTAssertEqual(PixelScale.limitPx, 1 << 53)
        XCTAssertEqual(PixelScale.two.px(1e19), PixelScale.limitPx)
        XCTAssertEqual(PixelScale.two.px(-1e19), -PixelScale.limitPx)
        XCTAssertEqual(PixelScale.two.px(Double.greatestFiniteMagnitude), PixelScale.limitPx)
        XCTAssertEqual(PixelScale.two.px(-Double.greatestFiniteMagnitude), -PixelScale.limitPx)
        XCTAssertEqual(PixelScale.one.px(Double(1 << 52)), 1 << 52)
    }

    func testPointsAreExactMultiplesOfOnePixel() {
        XCTAssertEqual(PixelScale.two.points(21), 10.5)
        XCTAssertEqual(PixelScale.two.points(-3), -1.5)
        XCTAssertEqual(PixelScale.one.points(7), 7)
        for value: Px in [0, 1, 7, 255, 1_000_001] {
            XCTAssertEqual(PixelScale.two.px(PixelScale.two.points(value)), value)
            XCTAssertEqual(PixelScale.two.heightPx(PixelScale.two.points(value)), value)
        }
    }

    func testScaleFactorsStayWithinOneToSixtyFour() {
        XCTAssertEqual(PixelScale.factorRange, 1...64)
        XCTAssertEqual(PixelScale(backingScale: 0).factor, 1)
        XCTAssertEqual(PixelScale(backingScale: 1).factor, 1)
        XCTAssertEqual(PixelScale(backingScale: 1.5).factor, 2)
        XCTAssertEqual(PixelScale(backingScale: 2).factor, 2)
        XCTAssertEqual(PixelScale(backingScale: 3).factor, 3)
        XCTAssertEqual(PixelScale(backingScale: -2).factor, 1)
        XCTAssertEqual(PixelScale(backingScale: .nan).factor, 1)
        XCTAssertEqual(PixelScale(backingScale: .infinity).factor, 1)
        XCTAssertEqual(PixelScale(backingScale: 1e9).factor, 64)
        XCTAssertEqual(PixelScale(factor: 0).factor, 1)
        XCTAssertEqual(PixelScale(factor: -5).factor, 1)
        XCTAssertEqual(PixelScale(factor: 64).factor, 64)
        XCTAssertEqual(PixelScale(factor: 1_000).factor, 64)
        XCTAssertEqual(PixelScale(factor: .max).factor, 64)
    }

    func testDecodingRejectsAFactorOutsideTheRange() throws {
        let decoder = JSONDecoder()
        XCTAssertEqual(try decoder.decode(PixelScale.self, from: Data(#"{"factor":2}"#.utf8)), .two)
        XCTAssertEqual(try decoder.decode(PixelScale.self, from: Data(#"{"factor":64}"#.utf8)).factor, 64)
        for corrupt in [#"{"factor":0}"#, #"{"factor":-1}"#, #"{"factor":65}"#, #"{"factor":9223372036854775807}"#] {
            XCTAssertThrowsError(try decoder.decode(PixelScale.self, from: Data(corrupt.utf8)), corrupt) { error in
                guard case DecodingError.dataCorrupted = error else {
                    return XCTFail("\(corrupt): \(error)")
                }
            }
        }
        XCTAssertThrowsError(try decoder.decode(Lines.self, from: Data(#"{"viewportPx":10,"topPx":0,"bottomPx":10,"restGapPx":0,"topClearancePx":0,"scale":{"factor":0}}"#.utf8)))

        let encoded = try JSONEncoder().encode(lines)
        XCTAssertEqual(try decoder.decode(Lines.self, from: encoded), lines)
        XCTAssertEqual(try decoder.decode(PixelScale.self, from: JSONEncoder().encode(PixelScale(factor: 3))).factor, 3)
    }

    func testRowSpecsClampTheirHeightToTheStorableRange() {
        XCTAssertEqual(RowSpec(key: RowKey(1), heightPx: -4, order: HistoryOrder(major: 1)).heightPx, 0)
        XCTAssertEqual(RowSpec(key: RowKey(1), heightPx: Px(Int32.max) + 10, order: HistoryOrder(major: 1)).heightPx, Px(Int32.max))
        XCTAssertEqual(RowSpec(key: RowKey(1), heightPx: 77, order: HistoryOrder(major: 1)).heightPx, 77)
    }

    func testAssignedRowSpecHeightsKeepTheStorableRange() {
        var spec = RowSpec(key: RowKey(1), heightPx: 77, order: HistoryOrder(major: 1))
        spec.heightPx = Px(Int32.max) + 10
        XCTAssertEqual(spec.heightPx, Px(Int32.max))
        spec.heightPx = Px(UInt32.max) + 1
        XCTAssertEqual(spec.heightPx, Px(Int32.max))
        spec.heightPx = -4
        XCTAssertEqual(spec.heightPx, 0)
        spec.heightPx = Px(Int32.max)
        XCTAssertEqual(spec.heightPx, Px(Int32.max))
        spec.heightPx += 1
        XCTAssertEqual(spec.heightPx, Px(Int32.max))
        spec.heightPx = 0
        XCTAssertEqual(spec.heightPx, 0)
        spec.heightPx = 120
        XCTAssertEqual(spec.heightPx, 120)

        var rows = [RowSpec(key: RowKey(1), heightPx: 10, order: HistoryOrder(major: 1)), RowSpec(key: RowKey(2), heightPx: 20, order: HistoryOrder(major: 2))]
        rows[0].heightPx = Px(UInt32.max) + 1
        rows[1].heightPx = -1
        var geometry = RowGeometry()
        geometry.insert(rows, at: 0)
        XCTAssertEqual(geometry.heightPx(of: RowKey(1)), rows[0].heightPx)
        XCTAssertEqual(geometry.heightPx(of: RowKey(2)), rows[1].heightPx)
        XCTAssertEqual(geometry.totalPx, rows[0].heightPx + rows[1].heightPx)
    }

    func testDecodingRejectsARowSpecHeightOutsideTheStorableRange() throws {
        let spec = RowSpec(key: RowKey(7), heightPx: 77, flags: [.dateHeader], order: HistoryOrder(major: 9, minor: -1), isArrival: true)
        let decoder = JSONDecoder()
        XCTAssertEqual(try decoder.decode(RowSpec.self, from: JSONEncoder().encode(spec)), spec)

        func encoded(heightPx: Px) throws -> Data {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(spec)) as? [String: Any])
            XCTAssertNotNil(object["heightPx"])
            object["heightPx"] = NSNumber(value: heightPx)
            return try JSONSerialization.data(withJSONObject: object)
        }

        for corrupt in [Px(Int32.max) + 1, Px(UInt32.max) + 1, -1, Px.min, Px.max] {
            XCTAssertThrowsError(try decoder.decode(RowSpec.self, from: encoded(heightPx: corrupt))) { error in
                guard case DecodingError.dataCorrupted = error else {
                    return XCTFail("\(corrupt): \(error)")
                }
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
