import XCTest
import ChatHistoryPosition

final class OpeningTests: XCTestCase {
    private func key(_ row: Int) -> RowKey { EngineHarness.key(row) }
    private let viewport = Viewport()

    func testNewestAndShortOpenings() {
        let c1 = EngineHarness.runChecked(Scenario(name: "C1", world: .w300(loaded: 250..<300), start: .open(.newest), frames: 40).at(3, .replaceWindow(rows: 200..<300)))
        XCTAssertEqual(c1.result.mode(at: 0)?.kind, .pinned)
        XCTAssertEqual(c1.decisions.first?.decision.instantReason, .openingFrameZero)
        XCTAssertEqual(c1.result.row(key(299), at: 0)!.presentedBottomPt, viewport.bottomPt - viewport.restGapPt, accuracy: 0.5)
        c1.assertStill([key(299), key(298)], frames: 0...39)

        let c2 = EngineHarness.runChecked(Scenario(name: "C2", world: .w5(), start: .open(.newest), frames: 50).at(5, .incoming(heightPt: 60)))
        XCTAssertEqual(c2.result.row(key(4), at: 0)!.presentedBottomPt, viewport.bottomPt - viewport.restGapPt, accuracy: 0.5)
        XCTAssertEqual(c2.result.displacement(key(0), frames: 4...49) ?? .nan, -60, accuracy: 0.5)
        XCTAssertEqual(c2.result.mode(at: 49)?.kind, .pinned)

        let world = World.w300(), engine = PositionEngine(lines: world.lines)
        let opened = engine.openFixture(world.loadedSpecs(), initialLines: world.lines)
        let loading = engine.apply(PositionTransaction(ops: [.replaceWindow([])], cause: .loading), snapshot: .testSnapshot(offset: opened.offsetPx))
        XCTAssertEqual(loading.offsetPx, opened.offsetPx)
        XCTAssertEqual(engine.rowCount, 300)
        XCTAssertEqual(loading.mode.kind, .pinned)
    }

    func testUnreadDividerHoldsAndYieldsNearNewest() {
        var world = World.w300d()
        let divider = RowKey(600_192)
        world.history.insert(WorldRow(key: divider.raw, heightPt: 30, flags: [.unreadDivider, .notAnchorable],
                                      order: HistoryOrder(major: 1_700_000_000 + 192 * 60, minor: -2)), at: world.history.firstIndex { $0.key == 1_192 }!)
        world.loaded = 0..<world.history.count
        let c3 = EngineHarness.runChecked(Scenario(name: "C3", world: world, start: .open(.unread(row: world.history.firstIndex { $0.key == divider.raw }!)), frames: 70)
            .at(4, .grow(.r(world.history.count - 1), byPt: 50, at: .end, byUser: false))
            .at(6, .incoming(heightPt: 90))
            .at(8, .insets(topPt: 104, bottomPt: nil, curve: .easeOut(duration: 0.25))))
        XCTAssertEqual(c3.result.mode(at: 0)?.hold, .openingUnread)
        c3.assertPlaced(divider, linePt: viewport.topPt, at: 0)
        c3.assertStill([divider], frames: 0...7)
        c3.assertPlaced(divider, linePt: 104, at: 69)

        let c4 = EngineHarness.runChecked(Scenario(name: "C4", start: .open(.unread(row: 298)), frames: 40).at(4, .incoming(heightPt: 70)))
        XCTAssertEqual(c4.result.mode(at: 0)?.kind, .pinned)
        XCTAssertEqual(c4.result.mode(at: 39)?.kind, .pinned)
    }

    func testSavedOpeningHoldsFallsBackAndClamps() {
        let full: [InvariantId] = [.instant, .anchor, .side, .presence, .rest]
        let c5 = EngineHarness.runChecked(Scenario(name: "C5", start: .open(.saved(row: 120, distancePt: 30)), frames: 40)
            .at(3, .grow(.r(119), byPt: 40, at: .end, byUser: false)).at(5, .grow(.r(125), byPt: 40, at: .end, byUser: false)), evaluates: full)
        XCTAssertEqual(c5.result.mode(at: 0)?.hold, .openingSaved)
        c5.assertPlaced(key(120), linePt: viewport.topPt + 30, at: 0)
        c5.assertStill([key(120), key(121)], frames: 0...39)

        let world = World.w300(), engine = PositionEngine(lines: world.lines)
        let fallback = engine.openFixture(world.loadedSpecs(), at: .saved(RowKey(9_999), distancePx: 300, order: world.history[140].order), initialLines: world.lines)
        XCTAssertEqual(fallback.mode.anchor?.key, key(140))
        XCTAssertEqual(fallback.mode.anchor?.distancePx, 0)
        XCTAssertEqual(engine.topPx(of: key(140))! - fallback.offsetPx, world.lines.topPx)

        let clamped = EngineHarness.runChecked(Scenario(name: "C5 clamp", start: .open(.saved(row: 299, distancePt: 0)), frames: 10), evaluates: [.presence, .rest])
        XCTAssertEqual(clamped.result.mode(at: 0)?.kind, .pinned)

        let c13 = EngineHarness.runChecked(Scenario(name: "C13", start: .open(.saved(row: 100, distancePt: 0)), frames: 50)
            .at(2, .insert(count: 5, heightPt: 64, at: .before(.r(90)))).at(4, .grow(.r(100), byPt: 30, at: .end, byUser: false))
            .at(6, .insert(count: 3, heightPt: 50, at: .after(.r(104)))), evaluates: full)
        c13.assertStill([key(100)], frames: 0...49)
        XCTAssertEqual(c13.result.mode(at: 49)?.hold, .openingSaved)
    }

    func testFocusAnchorOnlyOldestAndHiddenOpenings() {
        let mid = (viewport.topPt + viewport.bottomPt) / 2
        let c6 = EngineHarness.runChecked(Scenario(name: "C6", start: .open(.focus(row: 150, rect: nil)), frames: 30).at(5, .incoming(heightPt: 80)))
        XCTAssertEqual(c6.result.mode(at: 0)?.hold, .openingFocus)
        let row = c6.result.row(key(150), at: 0)!
        XCTAssertEqual(row.presentedTopPt + row.presentedHeightPt / 2, mid, accuracy: 0.5)
        XCTAssertEqual(c6.result.highlightStarts.map(\.frame), [-1])
        XCTAssertEqual(c6.result.highlightStarts.first?.key, key(150))

        let c6Clamp = EngineHarness.runChecked(Scenario(name: "C6 clamp", start: .open(.focus(row: 298, rect: nil)), frames: 30).at(5, .incoming(heightPt: 80)))
        XCTAssertEqual(c6Clamp.result.mode(at: 29)?.kind, .held)
        c6Clamp.assertStill([key(298)], frames: 0...29)

        var tallWorld = World.w300(); tallWorld.history[150].heightPt = 1500
        let c7 = EngineHarness.runChecked(Scenario(name: "C7", world: tallWorld, start: .open(.focus(row: 150, rect: nil)), frames: 10), evaluates: [.rest])
        c7.assertPlaced(key(150), linePt: viewport.topPt + viewport.topClearancePt, at: 0)
        let c7Quote = EngineHarness.runChecked(Scenario(name: "C7 quote", world: tallWorld, start: .open(.focus(row: 150, rect: FocusRect(minPx: 1600, maxPx: 1800))), frames: 10), evaluates: [.rest])
        XCTAssertEqual(c7Quote.result.row(key(150), at: 0)!.presentedTopPt + 850, mid, accuracy: 0.5)

        let c8 = EngineHarness.runChecked(Scenario(name: "C8", start: .open(.anchorOnly(row: 150)), frames: 40)
            .at(4, .keepInPlace(.r(150)), .insert(count: 2, heightPt: 70, at: .after(.r(150)))))
        XCTAssertEqual(c8.result.mode(at: 0)?.hold, .openingAnchorOnly)
        XCTAssertEqual(c8.result.row(key(150), at: 0)!.presentedBottomPt, viewport.bottomPt, accuracy: 0.5)
        XCTAssertEqual(c8.result.mode(at: 39)?.hold, .openingAnchorOnly)
        c8.assertStill([key(150)], frames: 0...39)

        let c9 = EngineHarness.runChecked(Scenario(name: "C9", start: .open(.oldest), frames: 30)
            .at(3, .grow(.r(3), byPt: 50, at: .end, byUser: false)), evaluates: [.instant, .anchor, .side, .presence, .rest])
        XCTAssertEqual(c9.result.mode(at: 0)?.hold, .openingOldest)
        c9.assertPlaced(key(0), linePt: viewport.topPt, at: 29)

        let c16 = EngineHarness.runChecked(Scenario(name: "C16", start: .pinned, frames: 60)
            .at(2, .hide).at(4, .incoming(heightPt: 120)).at(6, .jump(.r(150), JumpSpec())).at(8, .incoming(heightPt: 60)).at(20, .show), evaluates: [.presence, .rest])
        let hidden = c16.decisions.filter { $0.frame >= 2 && $0.frame < 20 }
        XCTAssertFalse(hidden.isEmpty)
        XCTAssertTrue(hidden.allSatisfy { $0.decision.motion == .instant })
        c16.assertStill([key(150)], frames: 20...59)
        XCTAssertEqual(c16.result.highlightStarts.first?.frame, 20)
    }
}
