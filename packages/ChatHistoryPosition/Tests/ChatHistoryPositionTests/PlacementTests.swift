import XCTest
@testable import ChatHistoryPosition

final class PlacementTests: XCTestCase {
    private let lines = Lines(viewportPx: 2_000, topPx: 200, bottomPx: 1_800, restGapPx: 40, topClearancePx: 80, scale: .two)

    private func world() -> RowGeometry {
        var geometry = RowGeometry()
        geometry.insert((0..<30).map { i in
            let height: Px = i == 20 ? 2_400 : (i == 5 ? 60 : 200)
            let flags: RowFlags = i == 5 ? [.dateHeader, .notAnchorable] : (i == 9 ? .unreadDivider : [])
            return RowSpec(key: RowKey(Int64(i)), heightPx: height, flags: flags, order: HistoryOrder(major: Int64(i)))
        }, at: 0)
        return geometry
    }

    private func y(_ key: Int64) -> Px {
        switch key {
        case ..<5: return 200 * key
        case 5: return 1_000
        case 6...20: return 1_060 + 200 * (key - 6)
        default: return 6_260 + 200 * (key - 21)
        }
    }

    private func frame(offset: Px = 3_000, pin: PinTarget = .tucked, slack: Px = 0) -> PlacementFrame {
        PlacementFrame(lines: lines, offsetPx: offset, bottomSlackPx: slack, pin: pin, scanLimit: 64)
    }

    private func boundaryWorld(targetHeight: Px, targetFlags: RowFlags = []) -> RowGeometry {
        var rows = makeRows(keysFrom: 0, count: 10, height: 200)
        rows.append(RowSpec(key: RowKey(10), heightPx: targetHeight, flags: targetFlags, order: HistoryOrder(major: 10)))
        rows.append(contentsOf: makeRows(keysFrom: 11, count: 10, height: 200))
        var geometry = RowGeometry()
        geometry.insert(rows, at: 0)
        return geometry
    }

    func testPlacementsAndMissingKeys() {
        let g = world(), f = frame()
        XCTAssertEqual(g.totalPx, 8_060)
        XCTAssertEqual(g.scrollRange(in: f), -200...6_300)
        let cases: [(Placement, PlacementResult?)] = [
            (.newestEdge, PlacementResult(offsetPx: 6_300, landing: nil, clamp: nil)),
            (.oldestEdge, PlacementResult(offsetPx: -200, landing: Anchor(key: RowKey(0), pointPx: 0, line: .top, distancePx: 0), clamp: nil)),
            (.top(RowKey(8), gapPx: 100), PlacementResult(offsetPx: y(8) - 300, landing: Anchor(key: RowKey(8), pointPx: 0, line: .top, distancePx: 100), clamp: nil)),
            (.bottom(RowKey(12), gapPx: 30), PlacementResult(offsetPx: y(12) + 200 - 1_770, landing: Anchor(key: RowKey(12), pointPx: 200, line: .bottom, distancePx: -30), clamp: nil)),
            (.center(RowKey(12)), PlacementResult(offsetPx: y(12) + 100 - 1_000, landing: Anchor(key: RowKey(12), pointPx: 100, line: .mid, distancePx: 0), clamp: nil)),
            (.center(RowKey(20)), PlacementResult(offsetPx: y(20) - 280, landing: Anchor(key: RowKey(20), pointPx: 0, line: .top, distancePx: 80), clamp: nil)),
            (.rect(RowKey(12), FocusRect(minPx: 20, maxPx: 60)), PlacementResult(offsetPx: y(12) + 100 - 1_000, landing: Anchor(key: RowKey(12), pointPx: 100, line: .mid, distancePx: 0), clamp: nil)),
            (.rect(RowKey(20), FocusRect(minPx: 1_000, maxPx: 1_200)), PlacementResult(offsetPx: y(20) + 1_100 - 1_000, landing: Anchor(key: RowKey(20), pointPx: 1_100, line: .mid, distancePx: 0), clamp: nil)),
            (.minimalVisible(RowKey(18)), PlacementResult(offsetPx: 3_000, landing: Anchor(key: RowKey(18), pointPx: 0, line: .top, distancePx: 260), clamp: nil)),
            (.minimalVisible(RowKey(12)), PlacementResult(offsetPx: y(12) - 200, landing: Anchor(key: RowKey(12), pointPx: 0, line: .top, distancePx: 0), clamp: nil)),
            (.minimalVisible(RowKey(20)), PlacementResult(offsetPx: y(20) - 200, landing: Anchor(key: RowKey(20), pointPx: 0, line: .top, distancePx: 0), clamp: nil)),
            (.minimalVisible(RowKey(25)), PlacementResult(offsetPx: y(25) + 200 - 1_800, landing: Anchor(key: RowKey(25), pointPx: 0, line: .top, distancePx: 1_400), clamp: nil)),
            (.keep(RowKey(18)), PlacementResult(offsetPx: 3_000, landing: Anchor(key: RowKey(18), pointPx: 0, line: .top, distancePx: 260), clamp: nil)),
            (.keep(RowKey(2)), PlacementResult(offsetPx: 3_000, landing: Anchor(key: RowKey(2), pointPx: 0, line: .top, distancePx: -2_800), clamp: nil)),
            (.center(RowKey(99)), nil),
            (.keep(RowKey(99)), nil),
        ]
        for (request, expected) in cases { XCTAssertEqual(g.place(request, in: f), expected, "\(request)") }
        XCTAssertEqual(RowGeometry().scrollRange(in: f), -1_760 ... -1_760)
        XCTAssertEqual(RowGeometry().place(.newestEdge, in: f), PlacementResult(offsetPx: -1_760, landing: nil, clamp: nil))
        XCTAssertEqual(RowGeometry().place(.oldestEdge, in: f), PlacementResult(offsetPx: -1_760, landing: nil, clamp: .newest))
    }

    func testEdgeClampsAndSlackRebaseTheLandingAnchor() {
        let g = world()
        let newest = g.place(.center(RowKey(28)), in: frame())!
        XCTAssertEqual(newest, PlacementResult(offsetPx: 6_300, landing: Anchor(key: RowKey(28), pointPx: 100, line: .mid, distancePx: 460), clamp: .newest))
        XCTAssertEqual(g.solve(newest.landing!, lines: lines), 6_300)
        let oldest = g.place(.center(RowKey(1)), in: frame())!
        XCTAssertEqual(oldest, PlacementResult(offsetPx: -200, landing: Anchor(key: RowKey(1), pointPx: 100, line: .mid, distancePx: -500), clamp: .oldest))
        XCTAssertEqual(g.solve(oldest.landing!, lines: lines), -200)
        XCTAssertEqual(g.place(.center(RowKey(28)), in: frame(slack: 300))?.clamp, .newest)
        let free = g.place(.center(RowKey(28)), in: frame(slack: 500))
        XCTAssertEqual(free?.offsetPx, y(28) + 100 - 1_000)
        XCTAssertNil(free?.clamp)
    }

    func testTallRowCenterAndRectCoverClampAtReadableBoundary() {
        let target: Px = 2_000
        let fits = boundaryWorld(targetHeight: lines.readablePx)
        let centered = PlacementResult(offsetPx: 1_800, landing: Anchor(key: RowKey(10), pointPx: 800, line: .mid, distancePx: 0), clamp: nil)
        XCTAssertEqual(fits.place(.center(RowKey(10)), in: frame()), centered)
        for rect in [FocusRect(minPx: 200, maxPx: 400), FocusRect(minPx: 1_300, maxPx: 1_500)] {
            XCTAssertEqual(fits.place(.rect(RowKey(10), rect), in: frame()), centered)
        }
        let tall = boundaryWorld(targetHeight: lines.readablePx + 1)
        XCTAssertEqual(tall.place(.center(RowKey(10)), in: frame()), PlacementResult(offsetPx: 1_720, landing: Anchor(key: RowKey(10), pointPx: 0, line: .top, distancePx: 80), clamp: nil))
        let high = tall.place(.rect(RowKey(10), FocusRect(minPx: 200, maxPx: 400)), in: frame())!
        XCTAssertEqual(high, PlacementResult(offsetPx: 1_720, landing: Anchor(key: RowKey(10), pointPx: 300, line: .mid, distancePx: -420), clamp: nil))
        let low = tall.place(.rect(RowKey(10), FocusRect(minPx: 1_300, maxPx: 1_500)), in: frame())!
        XCTAssertEqual(low, PlacementResult(offsetPx: 1_801, landing: Anchor(key: RowKey(10), pointPx: 1_400, line: .mid, distancePx: 599), clamp: nil))
        for r in [high, low] { XCTAssertEqual(tall.solve(r.landing!, lines: lines), r.offsetPx) }
        XCTAssertEqual(target - high.offsetPx, lines.topPx + lines.topClearancePx)
        XCTAssertEqual(target + lines.readablePx + 1 - low.offsetPx, lines.bottomPx)
    }

    func testPinLineRestGapAndTrailingAdTuckBoundary() {
        let g = world()
        var noGap = lines
        noGap.restGapPx = 0
        XCTAssertEqual(g.totalPx - g.place(.newestEdge, in: PlacementFrame(lines: noGap, offsetPx: 0, bottomSlackPx: 0, pin: .tucked, scanLimit: 64))!.offsetPx, lines.bottomPx)
        let bottom = g.place(.bottom(RowKey(29), gapPx: 0), in: frame())!
        XCTAssertEqual(g.totalPx - bottom.offsetPx, lines.bottomPx)
        XCTAssertNil(bottom.clamp)

        let readable = lines.readablePx, ad: Px = 300
        for (rest, tucks) in [(600, false), (readable - 1, false), (readable, true), (readable + 1, true)] {
            var geometry = RowGeometry()
            geometry.insert([RowSpec(key: RowKey(0), heightPx: rest, order: HistoryOrder(major: 0)),
                             RowSpec(key: RowKey(1), heightPx: ad, flags: .sponsored, order: HistoryOrder(major: 1))], at: 0)
            let trueEnd = rest + ad - lines.pinLinePx, tucked = rest - lines.pinLinePx
            XCTAssertEqual(geometry.scrollRange(in: frame()).upperBound, trueEnd)
            XCTAssertEqual(geometry.place(.newestEdge, in: frame())?.offsetPx, tucks ? tucked : trueEnd)
            XCTAssertEqual(geometry.place(.newestEdge, in: frame(pin: PinTarget(revealedTrailingPx: 100)))?.offsetPx, tucks ? tucked + 100 : trueEnd)
            XCTAssertEqual(geometry.place(.newestEdge, in: frame(pin: PinTarget(revealedTrailingPx: ad)))?.offsetPx, trueEnd)
        }
    }

    func testSyntheticRowsTakeNoTopClearance() {
        let target: Px = 2_000
        for flags in [RowFlags.notAnchorable, [.notAnchorable, .dateHeader], .unreadDivider] {
            let short = boundaryWorld(targetHeight: 200, targetFlags: flags)
            XCTAssertEqual(short.place(.top(RowKey(10), gapPx: 0), in: frame()), PlacementResult(offsetPx: target - lines.topPx, landing: Anchor(key: RowKey(10), pointPx: 0, line: .top, distancePx: 0), clamp: nil))
            XCTAssertEqual(short.place(.top(RowKey(10), gapPx: 30), in: frame())?.offsetPx, target - 230)
            let tall = boundaryWorld(targetHeight: 2_400, targetFlags: flags)
            XCTAssertEqual(tall.place(.center(RowKey(10)), in: frame())?.offsetPx, target - lines.topPx)
            XCTAssertEqual(tall.place(.rect(RowKey(10), FocusRect(minPx: 0, maxPx: 100)), in: frame())?.offsetPx, target - lines.topPx)
        }
        for flags in [RowFlags(), .sponsored] {
            XCTAssertEqual(boundaryWorld(targetHeight: 200, targetFlags: flags).place(.top(RowKey(10), gapPx: 0), in: frame())?.offsetPx, target - lines.topPx - lines.topClearancePx)
            XCTAssertEqual(boundaryWorld(targetHeight: 2_400, targetFlags: flags).place(.center(RowKey(10)), in: frame())?.landing, Anchor(key: RowKey(10), pointPx: 0, line: .top, distancePx: 80))
        }
    }
}
