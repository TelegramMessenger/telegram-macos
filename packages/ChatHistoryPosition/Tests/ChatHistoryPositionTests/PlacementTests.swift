import XCTest
@testable import ChatHistoryPosition

final class PlacementTests: XCTestCase {
    private let lines = Lines(viewportPx: 2_000, topPx: 200, bottomPx: 1_800, restGapPx: 40, topClearancePx: 80, scale: .two)

    private func world(sponsoredTail: Px? = nil) -> RowGeometry {
        var rows: [RowSpec] = []
        for i in 0..<30 {
            let height: Px = i == 20 ? 2_400 : (i == 5 ? 60 : 200)
            let flags: RowFlags = i == 5 ? [.dateHeader, .notAnchorable] : (i == 9 ? .unreadDivider : [])
            rows.append(RowSpec(key: RowKey(Int64(i)), heightPx: height, flags: flags, order: HistoryOrder(major: Int64(i))))
        }
        if let tail = sponsoredTail {
            rows.append(RowSpec(key: RowKey(30), heightPx: tail, flags: .sponsored, order: HistoryOrder(major: 30)))
        }
        var geometry = RowGeometry()
        geometry.insert(rows, at: 0)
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

    func testWorldLayout() {
        let geometry = world()
        XCTAssertEqual(geometry.totalPx, 8_060)
        for key in Int64(0)..<30 {
            XCTAssertEqual(geometry.topPx(of: RowKey(key)), y(key), "key \(key)")
        }
        XCTAssertEqual(lines.midPx, 1_000)
        XCTAssertEqual(lines.readablePx, 1_600)
        XCTAssertEqual(lines.pinLinePx, 1_760)
        XCTAssertEqual(geometry.scrollRange(in: frame()), -200...6_300)
    }

    func testNewestEdgeRestsOnThePinTarget() {
        let result = world().place(.newestEdge, in: frame())
        XCTAssertEqual(result, PlacementResult(offsetPx: 6_300, landing: nil, clamp: nil))
    }

    func testOldestEdgePutsTheFirstRowOnTop() {
        let result = world().place(.oldestEdge, in: frame())
        XCTAssertEqual(result, PlacementResult(offsetPx: -200, landing: Anchor(key: RowKey(0), pointPx: 0, line: .top, distancePx: 0), clamp: nil))
    }

    func testTopPutsTheRowTopTheGapBelowTop() {
        let result = world().place(.top(RowKey(8), gapPx: 100), in: frame())
        XCTAssertEqual(result, PlacementResult(offsetPx: y(8) - 300, landing: Anchor(key: RowKey(8), pointPx: 0, line: .top, distancePx: 100), clamp: nil))
        XCTAssertEqual(y(8) - result!.offsetPx, lines.topPx + 100)
    }

    func testBottomPutsTheRowBottomTheGapAboveBot() {
        let result = world().place(.bottom(RowKey(12), gapPx: 30), in: frame())
        XCTAssertEqual(result, PlacementResult(offsetPx: y(12) + 200 - 1_770, landing: Anchor(key: RowKey(12), pointPx: 200, line: .bottom, distancePx: -30), clamp: nil))
        XCTAssertEqual(y(12) + 200 - result!.offsetPx, lines.bottomPx - 30)
    }

    func testCenterPutsTheMiddleOfAFittingRowOnMid() {
        let result = world().place(.center(RowKey(12)), in: frame())
        XCTAssertEqual(result, PlacementResult(offsetPx: y(12) + 100 - 1_000, landing: Anchor(key: RowKey(12), pointPx: 100, line: .mid, distancePx: 0), clamp: nil))
    }

    func testCenterOfATallRowFallsBackToTopWithClearance() {
        let result = world().place(.center(RowKey(20)), in: frame())
        XCTAssertEqual(result, PlacementResult(offsetPx: y(20) - 280, landing: Anchor(key: RowKey(20), pointPx: 0, line: .top, distancePx: 80), clamp: nil))
    }

    func testRectOfAFittingRowIsTheCenterPlacement() {
        let geometry = world()
        let rect = geometry.place(.rect(RowKey(12), FocusRect(minPx: 20, maxPx: 60)), in: frame())
        XCTAssertEqual(rect, geometry.place(.center(RowKey(12)), in: frame()))
        XCTAssertEqual(rect?.landing, Anchor(key: RowKey(12), pointPx: 100, line: .mid, distancePx: 0))
    }

    func testRectOfATallRowPutsTheRectMiddleOnMid() {
        let result = world().place(.rect(RowKey(20), FocusRect(minPx: 1_000, maxPx: 1_200)), in: frame())
        XCTAssertEqual(result, PlacementResult(offsetPx: y(20) + 1_100 - 1_000, landing: Anchor(key: RowKey(20), pointPx: 1_100, line: .mid, distancePx: 0), clamp: nil))
    }

    func testMinimalVisibleKeepsAFullyVisibleRow() {
        let result = world().place(.minimalVisible(RowKey(18)), in: frame())
        XCTAssertEqual(result, PlacementResult(offsetPx: 3_000, landing: Anchor(key: RowKey(18), pointPx: 0, line: .top, distancePx: y(18) - 3_000 - 200), clamp: nil))
        XCTAssertEqual(result?.landing?.distancePx, 260)
    }

    func testMinimalVisibleBringsARowAboveDownToTop() {
        let result = world().place(.minimalVisible(RowKey(12)), in: frame())
        XCTAssertEqual(result, PlacementResult(offsetPx: y(12) - 200, landing: Anchor(key: RowKey(12), pointPx: 0, line: .top, distancePx: 0), clamp: nil))
        let tall = world().place(.minimalVisible(RowKey(20)), in: frame())
        XCTAssertEqual(tall, PlacementResult(offsetPx: y(20) - 200, landing: Anchor(key: RowKey(20), pointPx: 0, line: .top, distancePx: 0), clamp: nil))
    }

    func testMinimalVisibleBringsARowBelowUpToBot() {
        let result = world().place(.minimalVisible(RowKey(25)), in: frame())
        let offset = y(25) + 200 - 1_800
        XCTAssertEqual(result, PlacementResult(offsetPx: offset, landing: Anchor(key: RowKey(25), pointPx: 0, line: .top, distancePx: y(25) - offset - 200), clamp: nil))
        XCTAssertEqual(result?.landing?.distancePx, 1_400)
    }

    func testKeepHoldsTheCurrentOffset() {
        let result = world().place(.keep(RowKey(18)), in: frame())
        XCTAssertEqual(result, PlacementResult(offsetPx: 3_000, landing: Anchor(key: RowKey(18), pointPx: 0, line: .top, distancePx: 260), clamp: nil))
        let above = world().place(.keep(RowKey(2)), in: frame())
        XCTAssertEqual(above, PlacementResult(offsetPx: 3_000, landing: Anchor(key: RowKey(2), pointPx: 0, line: .top, distancePx: 400 - 3_000 - 200), clamp: nil))
    }

    func testMissingKeyPlacesNothing() {
        XCTAssertNil(world().place(.center(RowKey(99)), in: frame()))
        XCTAssertNil(world().place(.keep(RowKey(99)), in: frame()))
        XCTAssertEqual(RowGeometry().scrollRange(in: frame()), -1_760 ... -1_760)
        XCTAssertEqual(RowGeometry().place(.newestEdge, in: frame()), PlacementResult(offsetPx: -1_760, landing: nil, clamp: nil))
        XCTAssertEqual(RowGeometry().place(.oldestEdge, in: frame()), PlacementResult(offsetPx: -1_760, landing: nil, clamp: .newest))
    }

    func testClampAtTheNewestEdgeRebasesTheLandingAnchor() {
        let geometry = world()
        let result = geometry.place(.center(RowKey(28)), in: frame())
        XCTAssertEqual(result, PlacementResult(offsetPx: 6_300, landing: Anchor(key: RowKey(28), pointPx: 100, line: .mid, distancePx: y(28) + 100 - 6_300 - 1_000), clamp: .newest))
        XCTAssertEqual(result?.landing?.distancePx, 460)
        XCTAssertEqual(geometry.solve(result!.landing!, lines: lines), 6_300)

        let oldest = geometry.place(.center(RowKey(1)), in: frame())
        XCTAssertEqual(oldest, PlacementResult(offsetPx: -200, landing: Anchor(key: RowKey(1), pointPx: 100, line: .mid, distancePx: 200 + 100 + 200 - 1_000), clamp: .oldest))
        XCTAssertEqual(geometry.solve(oldest!.landing!, lines: lines), -200)

        let slackClamped = geometry.place(.center(RowKey(28)), in: frame(slack: 300))
        XCTAssertEqual(slackClamped?.offsetPx, 8_060 + 300 - 1_760)
        XCTAssertEqual(slackClamped?.clamp, .newest)
        let slack = geometry.place(.center(RowKey(28)), in: frame(slack: 500))
        XCTAssertEqual(slack?.offsetPx, y(28) + 100 - 1_000)
        XCTAssertNil(slack?.clamp)
    }

    func testRectCoverClampKeepsTheRowOverTheReadableArea() {
        let geometry = world()
        let top = y(20)
        let bottom = top + 2_400

        let low = geometry.place(.rect(RowKey(20), FocusRect(minPx: 1_800, maxPx: 2_000)), in: frame())
        XCTAssertEqual(low?.offsetPx, bottom - 1_800)
        XCTAssertEqual(low?.landing, Anchor(key: RowKey(20), pointPx: 1_900, line: .mid, distancePx: top + 1_900 - (bottom - 1_800) - 1_000))
        XCTAssertEqual(low?.landing?.distancePx, 300)
        XCTAssertNil(low?.clamp)
        XCTAssertEqual(bottom - low!.offsetPx, lines.bottomPx)
        XCTAssertLessThanOrEqual(top - low!.offsetPx, lines.topPx)

        let high = geometry.place(.rect(RowKey(20), FocusRect(minPx: 0, maxPx: 100)), in: frame())
        XCTAssertEqual(high?.offsetPx, top - 280)
        XCTAssertEqual(high?.landing, Anchor(key: RowKey(20), pointPx: 50, line: .mid, distancePx: top + 50 - (top - 280) - 1_000))
        XCTAssertEqual(top - high!.offsetPx, lines.topPx + lines.topClearancePx)
        XCTAssertGreaterThanOrEqual(bottom - high!.offsetPx, lines.bottomPx)

        for (key, offset) in [(low!.landing!, low!.offsetPx), (high!.landing!, high!.offsetPx)] {
            XCTAssertEqual(geometry.solve(key, lines: lines), offset)
        }
    }

    func testTopPlacementOfAMessageRowClearsTheStickyStack() {
        let geometry = world()
        let message = geometry.place(.top(RowKey(8), gapPx: 0), in: frame())
        XCTAssertEqual(message, PlacementResult(offsetPx: y(8) - 280, landing: Anchor(key: RowKey(8), pointPx: 0, line: .top, distancePx: 80), clamp: nil))
        XCTAssertEqual(y(8) - message!.offsetPx, lines.topPx + lines.topClearancePx)

        let smallGap = geometry.place(.top(RowKey(8), gapPx: 30), in: frame())
        XCTAssertEqual(smallGap?.offsetPx, y(8) - 280)

        let dateRow = geometry.place(.top(RowKey(5), gapPx: 0), in: frame())
        XCTAssertEqual(dateRow, PlacementResult(offsetPx: y(5) - 200, landing: Anchor(key: RowKey(5), pointPx: 0, line: .top, distancePx: 0), clamp: nil))

        let divider = geometry.place(.top(RowKey(9), gapPx: 0), in: frame())
        XCTAssertEqual(divider, PlacementResult(offsetPx: y(9) - 200, landing: Anchor(key: RowKey(9), pointPx: 0, line: .top, distancePx: 0), clamp: nil))

        let oldest = geometry.place(.oldestEdge, in: frame())
        XCTAssertEqual(oldest?.offsetPx, -lines.topPx)
    }

    func testPinLineSitsRestGapAboveBot() {
        let geometry = world()
        XCTAssertEqual(lines.pinLinePx, lines.bottomPx - lines.restGapPx)
        let pinned = geometry.place(.newestEdge, in: frame())!
        XCTAssertEqual(geometry.totalPx - pinned.offsetPx, lines.pinLinePx)
        XCTAssertEqual(geometry.scrollRange(in: frame()).upperBound, geometry.totalPx - lines.pinLinePx)

        var noGap = lines
        noGap.restGapPx = 0
        let flush = geometry.place(.newestEdge, in: PlacementFrame(lines: noGap, offsetPx: 0, bottomSlackPx: 0, pin: .tucked, scanLimit: 64))!
        XCTAssertEqual(geometry.totalPx - flush.offsetPx, lines.bottomPx)

        let bottomPlaced = geometry.place(.bottom(RowKey(29), gapPx: 0), in: frame())!
        XCTAssertEqual(bottomPlaced.offsetPx, 8_060 - 1_800)
        XCTAssertNil(bottomPlaced.clamp)
        XCTAssertEqual(geometry.totalPx - bottomPlaced.offsetPx, lines.bottomPx)
    }

    func testNewestEdgeTucksTrailingAdsOnlyWhenTheRestFillsTheReadableArea() {
        let geometry = world(sponsoredTail: 300)
        XCTAssertEqual(geometry.scrollRange(in: frame()).upperBound, 8_360 - 1_760)
        XCTAssertEqual(geometry.place(.newestEdge, in: frame())?.offsetPx, 8_060 - 1_760)
        XCTAssertEqual(geometry.place(.newestEdge, in: frame(pin: PinTarget(revealedTrailingPx: 300)))?.offsetPx, 8_360 - 1_760)
        XCTAssertEqual(geometry.place(.newestEdge, in: frame(pin: PinTarget(revealedTrailingPx: 120)))?.offsetPx, 8_060 + 120 - 1_760)

        var short = RowGeometry()
        short.insert(makeRows(keysFrom: 0, count: 3, height: 200), at: 0)
        short.insert(CollectionOfOne(RowSpec(key: RowKey(3), heightPx: 300, flags: .sponsored, order: HistoryOrder(major: 3))), at: 3)
        let shortResult = short.place(.newestEdge, in: frame())
        XCTAssertEqual(shortResult?.offsetPx, 900 - 1_760)
        XCTAssertEqual(short.scrollRange(in: frame()), (900 - 1_760)...(900 - 1_760))
    }

    private func boundaryWorld(targetHeight: Px, targetFlags: RowFlags = []) -> RowGeometry {
        var rows = makeRows(keysFrom: 0, count: 10, height: 200)
        rows.append(RowSpec(key: RowKey(10), heightPx: targetHeight, flags: targetFlags, order: HistoryOrder(major: 10)))
        rows.append(contentsOf: makeRows(keysFrom: 11, count: 10, height: 200))
        var geometry = RowGeometry()
        geometry.insert(rows, at: 0)
        return geometry
    }

    func testCenterOfARowExactlyAsTallAsTheReadableAreaIsCentered() {
        let target: Px = 2_000
        let fits = boundaryWorld(targetHeight: lines.readablePx)
        let result = fits.place(.center(RowKey(10)), in: frame())
        let offset = target + lines.readablePx / 2 - lines.midPx
        XCTAssertEqual(offset, 1_800)
        XCTAssertEqual(result, PlacementResult(offsetPx: offset, landing: Anchor(key: RowKey(10), pointPx: 800, line: .mid, distancePx: 0), clamp: nil))
        XCTAssertEqual(target - result!.offsetPx, lines.topPx)
        XCTAssertEqual(target + lines.readablePx - result!.offsetPx, lines.bottomPx)

        let tall = boundaryWorld(targetHeight: lines.readablePx + 1)
        let tallResult = tall.place(.center(RowKey(10)), in: frame())
        XCTAssertEqual(tallResult, PlacementResult(offsetPx: target - (lines.topPx + lines.topClearancePx), landing: Anchor(key: RowKey(10), pointPx: 0, line: .top, distancePx: 80), clamp: nil))
        XCTAssertEqual(tallResult?.offsetPx, 1_720)
    }

    func testRectOfARowExactlyAsTallAsTheReadableAreaIsTheCenterPlacement() {
        let target: Px = 2_000
        let upperHalf = FocusRect(minPx: 200, maxPx: 400)
        let lowerHalf = FocusRect(minPx: 1_300, maxPx: 1_500)

        let fits = boundaryWorld(targetHeight: lines.readablePx)
        for rect in [upperHalf, lowerHalf] {
            let result = fits.place(.rect(RowKey(10), rect), in: frame())
            XCTAssertEqual(result, PlacementResult(offsetPx: 1_800, landing: Anchor(key: RowKey(10), pointPx: 800, line: .mid, distancePx: 0), clamp: nil))
        }

        let tall = boundaryWorld(targetHeight: lines.readablePx + 1)
        let lowest = target - (lines.topPx + lines.topClearancePx)
        let highest = target + lines.readablePx + 1 - lines.bottomPx
        XCTAssertEqual(lowest, 1_720)
        XCTAssertEqual(highest, 1_801)

        let high = tall.place(.rect(RowKey(10), upperHalf), in: frame())
        XCTAssertEqual(target + 300 - lines.midPx, 1_300)
        XCTAssertEqual(high, PlacementResult(offsetPx: lowest, landing: Anchor(key: RowKey(10), pointPx: 300, line: .mid, distancePx: target + 300 - lowest - lines.midPx), clamp: nil))
        XCTAssertEqual(high?.landing?.distancePx, -420)

        let low = tall.place(.rect(RowKey(10), lowerHalf), in: frame())
        XCTAssertEqual(target + 1_400 - lines.midPx, 2_400)
        XCTAssertEqual(low, PlacementResult(offsetPx: highest, landing: Anchor(key: RowKey(10), pointPx: 1_400, line: .mid, distancePx: target + 1_400 - highest - lines.midPx), clamp: nil))
        XCTAssertEqual(low?.landing?.distancePx, 599)

        for result in [high!, low!] {
            XCTAssertEqual(tall.solve(result.landing!, lines: lines), result.offsetPx)
        }
    }

    func testTuckBoundaryIsTheRestOfTheChatFillingTheReadableArea() {
        let readable = lines.readablePx
        let ad: Px = 300
        for (rest, tucks) in [(readable - 1, false), (readable, true), (readable + 1, true)] {
            var geometry = RowGeometry()
            geometry.insert(makeRows(keysFrom: 0, count: 7, height: 200), at: 0)
            geometry.insert(CollectionOfOne(RowSpec(key: RowKey(7), heightPx: rest - 1_400, order: HistoryOrder(major: 7))), at: 7)
            geometry.insert(CollectionOfOne(RowSpec(key: RowKey(8), heightPx: ad, flags: .sponsored, order: HistoryOrder(major: 8))), at: 8)
            XCTAssertEqual(geometry.lastPinTarget(scanLimit: 64)?.bottomPx, rest)
            let trueEnd = rest + ad - lines.pinLinePx
            let tucked = rest - lines.pinLinePx
            XCTAssertEqual(geometry.scrollRange(in: frame()).upperBound, trueEnd, "rest \(rest)")
            let result = geometry.place(.newestEdge, in: frame())
            XCTAssertEqual(result, PlacementResult(offsetPx: tucks ? tucked : trueEnd, landing: nil, clamp: nil), "rest \(rest)")
            let revealed = geometry.place(.newestEdge, in: frame(pin: PinTarget(revealedTrailingPx: 100)))
            XCTAssertEqual(revealed?.offsetPx, tucks ? tucked + 100 : trueEnd, "rest \(rest)")
        }
    }

    func testSyntheticRowsTakeNoTopClearance() {
        let target: Px = 2_000
        for flags in [RowFlags.notAnchorable, [.notAnchorable, .dateHeader], .unreadDivider] {
            let short = boundaryWorld(targetHeight: 200, targetFlags: flags)
            let top = short.place(.top(RowKey(10), gapPx: 0), in: frame())
            XCTAssertEqual(top, PlacementResult(offsetPx: target - lines.topPx, landing: Anchor(key: RowKey(10), pointPx: 0, line: .top, distancePx: 0), clamp: nil), "flags \(flags.rawValue)")
            let gapped = short.place(.top(RowKey(10), gapPx: 30), in: frame())
            XCTAssertEqual(gapped?.offsetPx, target - 230, "flags \(flags.rawValue)")

            let tall = boundaryWorld(targetHeight: 2_400, targetFlags: flags)
            let center = tall.place(.center(RowKey(10)), in: frame())
            XCTAssertEqual(center, PlacementResult(offsetPx: target - lines.topPx, landing: Anchor(key: RowKey(10), pointPx: 0, line: .top, distancePx: 0), clamp: nil), "flags \(flags.rawValue)")
            let rect = tall.place(.rect(RowKey(10), FocusRect(minPx: 0, maxPx: 100)), in: frame())
            XCTAssertEqual(rect?.offsetPx, target - lines.topPx, "flags \(flags.rawValue)")
        }

        for flags in [RowFlags(), .sponsored] {
            let message = boundaryWorld(targetHeight: 200, targetFlags: flags)
            XCTAssertEqual(message.place(.top(RowKey(10), gapPx: 0), in: frame())?.offsetPx, target - lines.topPx - lines.topClearancePx, "flags \(flags.rawValue)")
            let tall = boundaryWorld(targetHeight: 2_400, targetFlags: flags)
            XCTAssertEqual(tall.place(.center(RowKey(10)), in: frame())?.landing, Anchor(key: RowKey(10), pointPx: 0, line: .top, distancePx: 80), "flags \(flags.rawValue)")
        }
    }
}
