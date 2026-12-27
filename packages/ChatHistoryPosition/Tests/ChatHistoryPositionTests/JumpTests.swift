import XCTest
import ChatHistoryPosition

final class JumpTests: XCTestCase {
    private func key(_ row: Int) -> RowKey { EngineHarness.key(row) }
    private let viewport = Viewport()
    private var mid: Double { (viewport.topPt + viewport.bottomPt) / 2 }

    private func centre(_ run: EngineRun, _ row: Int, at frame: Int) -> Double {
        run.result.row(key(row), at: frame).map { $0.presentedTopPt + $0.presentedHeightPt / 2 } ?? .nan
    }

    private func jumpId(_ run: EngineRun, _ index: Int = 0) -> IntentId { run.result.jumpIds[index] }

    func testNearFarUnloadedAndMissingJumps() {
        let near = EngineHarness.runChecked(Scenario(name: "C17", start: .reading(row: 106, offsetPt: 0), frames: 80).at(2, .jump(.r(104), JumpSpec())))
        near.assertEnded(jumpId(near), landed: true)
        XCTAssertEqual(near.result.highlightStarts.map(\.frame), [near.result.landingFrame(of: 0)!])
        XCTAssertEqual(centre(near, 104, at: 79), mid, accuracy: 0.5)
        XCTAssertEqual(near.result.mode(at: 79)?.hold, .jump)
        XCTAssertEqual(near.teleports(from: 0), 0)

        let far = EngineHarness.runChecked(Scenario(name: "C18", start: .pinned, frames: 80).at(2, .jump(.r(100), JumpSpec())))
        XCTAssertEqual(far.teleports(from: 0), 1)
        far.assertEnded(jumpId(far), landed: true)
        XCTAssertEqual(centre(far, 100, at: 79), mid, accuracy: 0.5)

        let unloaded = EngineHarness.runChecked(Scenario(name: "C19", world: .w300(loaded: 200..<300), start: .pinned, frames: 120)
            .at(2, .jumpUnloaded(historyIndex: 60, JumpSpec())))
        XCTAssertEqual(unloaded.requests(containing: "loadWindow").count, 1)
        XCTAssertEqual(unloaded.requests(containing: "progress").count, 2)
        XCTAssertEqual(unloaded.result.mode(at: 5)?.awaitingWindow, true)
        unloaded.assertEnded(jumpId(unloaded), landed: true)
        XCTAssertEqual(centre(unloaded, 60, at: 119), mid, accuracy: 0.5)
        XCTAssertEqual(unloaded.result.highlightStarts.count, 1)

        let missing = EngineHarness.runChecked(Scenario(name: "C36", world: .w300(loaded: 200..<300), start: .pinned, frames: 40)
            .at(2, .jumpUnloaded(historyIndex: 5_000, JumpSpec())))
        XCTAssertEqual(missing.ends(jumpId(missing)).map(\.reason), [.missing])
        XCTAssertEqual(missing.requests(containing: "toast").count, 1)
        XCTAssertEqual(missing.result.mode(at: 39)?.kind, .pinned)
        XCTAssertTrue(missing.result.highlightStarts.isEmpty)
    }

    func testVisibleDateSearchAndInstantJumps() {
        let visible = EngineHarness.runChecked(Scenario(name: "C22", start: .reading(row: 100, offsetPt: 0), frames: 30).at(2, .jump(.r(101), JumpSpec())))
        XCTAssertEqual(visible.ends(jumpId(visible)).map(\.reason), [.noMotion])
        XCTAssertEqual(visible.result.highlightStarts.map(\.frame), [2])
        visible.assertStill([key(101)], frames: 1...29)
        XCTAssertEqual(visible.result.mode(at: 29)?.hold, .jump)

        let date = EngineHarness.runChecked(Scenario(name: "C24", start: .pinned, frames: 80).at(2, .jump(.r(200), JumpSpec(placement: .top(gapPx: 80), highlight: nil))))
        date.assertPlaced(key(200), linePt: viewport.topPt + 40, at: 79)
        XCTAssertTrue(date.result.highlightStarts.isEmpty)

        let search = EngineHarness.runChecked(Scenario(name: "C33", start: .pinned, frames: 30)
            .at(2, .jump(.r(120), JumpSpec(animated: false, skipsWhenFullyVisible: false))), evaluates: [.presence, .rest])
        XCTAssertEqual(search.ends(jumpId(search)).map(\.reason), [.landed])
        XCTAssertEqual(search.decisions.first { $0.frame == 2 }?.decision.instantReason, .instantPlacement)
        XCTAssertEqual(search.result.highlightStarts.map(\.frame), [2])
        XCTAssertEqual(centre(search, 120, at: 2), mid, accuracy: 0.5)

        let multi = EngineHarness.runChecked(Scenario(name: "C165", start: .pinned, frames: 30)
            .at(2, .jump(.r(100), JumpSpec(animated: false)))
            .at(4, .jump(.r(100), JumpSpec(animated: false)))
            .at(6, .jump(.r(200), JumpSpec(animated: false, highlight: nil))))
        for id in multi.result.jumpIds { XCTAssertEqual(multi.ends(id).count, 1) }
    }

    func testDisplayScaleChangePreservesDateGapAndQuoteFocusDuringJump() throws {
        for awaiting in [false, true] {
            for quote in [false, true] {
                var world = World.w300()
                world.history[100].heightPt = 1800
                if awaiting { world.loaded = 200..<300 }
                let spec = quote ? JumpSpec(rect: FocusRect(minPx: 1580, maxPx: 1620), highlight: .quote) : JumpSpec(placement: .top(gapPx: 144), highlight: nil)
                let run = EngineHarness.run(Scenario(name: "scale \(awaiting) \(quote)", world: world, start: .pinned, frames: 120)
                    .at(2, awaiting ? .jumpUnloaded(historyIndex: 100, spec) : .jump(.r(100), spec)).at(6, .scale(1)))
                XCTAssertEqual(run.result.mode(at: 5)?.awaitingWindow, awaiting)
                run.assertEnded(jumpId(run), landed: true)
                XCTAssertEqual(try XCTUnwrap(run.result.row(key(100), at: 119)).presentedTopPt, quote ? mid - 800 : viewport.topPt + 72, accuracy: 1)
            }
        }
    }

    func testEdgeJumpsToNewestAndToOldest() {
        let reply = EngineHarness.runChecked(Scenario(name: "reply", start: .pinned, frames: 40).at(2, .jump(.r(298), JumpSpec())).at(8, .insets(topPt: nil, bottomPt: 660, curve: .easeOut(duration: 0.25))), evaluates: [.presence, .rest])
        XCTAssertEqual(reply.result.row(key(299), at: 39)!.presentedBottomPt, 660 - viewport.restGapPt, accuracy: 0.5)
        let newest = EngineHarness.runChecked(Scenario(name: "C26", start: .reading(row: 280, offsetPt: 0), frames: 80)
            .at(2, .toNewest).at(10, .incoming(heightPt: 90)))
        XCTAssertEqual(newest.result.mode(at: 79)?.kind, .pinned)
        XCTAssertTrue(newest.result.highlightStarts.isEmpty)
        XCTAssertEqual(newest.result.navigationEnds.map(\.end.landed), [true])

        let unloaded = EngineHarness.runChecked(Scenario(name: "C27", world: .w300(loaded: 50..<150), start: .reading(row: 100, offsetPt: 0), frames: 100).at(2, .toNewest))
        XCTAssertEqual(unloaded.requests(containing: "loadWindow(ChatHistoryPosition.WindowTarget.newest").count, 1)
        XCTAssertEqual(unloaded.result.mode(at: 99)?.kind, .pinned)

        var tallWorld = World.w300()
        tallWorld.history[299].heightPt = 1400
        let tall = EngineHarness.runChecked(Scenario(name: "C28", world: tallWorld, start: .reading(row: 290, offsetPt: 0), frames: 140)
            .at(2, .toNewest).at(70, .toNewest))
        XCTAssertEqual(tall.result.mode(at: 69)?.hold, .jump)
        tall.assertPlaced(key(299), linePt: viewport.topPt + viewport.topClearancePt, at: 69)
        XCTAssertEqual(tall.result.mode(at: 139)?.kind, .pinned)

        let oldest = EngineHarness.runChecked(Scenario(name: "C29", start: .reading(row: 4, offsetPt: 0), frames: 80).at(2, .toOldest))
        oldest.assertPlaced(key(0), linePt: viewport.topPt, at: 79)
        XCTAssertEqual(oldest.result.mode(at: 79)?.hold, .jump)
    }

    func testSupersessionDedupReaimDeleteAndRenameDuringGlide() {
        let sup = EngineHarness.runChecked(Scenario(name: "C38", start: .reading(row: 150, offsetPt: 0), frames: 90)
            .at(2, .jump(.r(146), JumpSpec())).at(12, .jump(.r(155), JumpSpec())))
        XCTAssertEqual(sup.ends(jumpId(sup, 0)).map(\.reason), [.superseded])
        sup.assertEnded(jumpId(sup, 1), landed: true)
        XCTAssertEqual(sup.result.highlightStarts.map(\.id), [jumpId(sup, 1)])
        XCTAssertEqual(centre(sup, 155, at: 89), mid, accuracy: 0.5)

        let dedup = EngineHarness.runChecked(Scenario(name: "C41", start: .reading(row: 150, offsetPt: 0), frames: 90)
            .at(2, .jump(.r(146), JumpSpec())).at(60, .reSetLocation))
        XCTAssertEqual(dedup.decisions.flatMap(\.decision.appliedIntents).filter { $0 == jumpId(dedup) }.count, 1)
        XCTAssertEqual(dedup.result.highlightStarts.count, 1)
        dedup.assertStill([key(146)], frames: 59...89)

        let reaim = EngineHarness.runChecked(Scenario(name: "C42", start: .reading(row: 160, offsetPt: 0), frames: 100)
            .at(2, .jump(.r(140), JumpSpec())).at(5, .grow(.r(145), byPt: 120, at: .end, byUser: false))
            .at(9, .grow(.r(140), byPt: 80, at: .end, byUser: false), .insert(count: 3, heightPt: 50, at: .before(.r(138))))
            .at(14, .delete([.r(150)])))
        reaim.assertEnded(jumpId(reaim), landed: true)
        XCTAssertEqual(centre(reaim, 140, at: 99), mid, accuracy: 0.5)
        XCTAssertLessThanOrEqual(reaim.teleports(from: 0), 1)

        let deleted = EngineHarness.runChecked(Scenario(name: "C44", start: .reading(row: 160, offsetPt: 0), frames: 100)
            .at(2, .jump(.r(150), JumpSpec())).at(8, .delete([.r(150)])))
        XCTAssertEqual(deleted.ends(jumpId(deleted)).map(\.landed), [false])
        XCTAssertTrue(deleted.result.highlightStarts.isEmpty)
        XCTAssertEqual(deleted.result.mode(at: 99)?.kind, .reading)

        let renamed = EngineHarness.runChecked(Scenario(name: "C71 glide", start: .reading(row: 160, offsetPt: 0), frames: 100)
            .at(2, .jump(.r(150), JumpSpec())).at(8, .rename(.r(150), toKey: 88_150)))
        renamed.assertEnded(jumpId(renamed), landed: true)
        XCTAssertEqual(renamed.result.highlightStarts.map(\.key), [RowKey(88_150)])
    }
}
