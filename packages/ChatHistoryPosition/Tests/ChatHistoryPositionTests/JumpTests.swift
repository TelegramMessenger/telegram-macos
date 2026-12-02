import XCTest
import ChatHistoryPosition
import ChatHistoryPositionLab

final class JumpTests: XCTestCase {
    private func key(_ row: Int) -> RowKey { EngineHarness.key(row) }
    private let viewport = Viewport()
    private var mid: Double { (viewport.topPt + viewport.bottomPt) / 2 }

    private func centre(_ run: EngineRun, _ row: Int, at frame: Int) -> Double {
        guard let sample = run.result.row(key(row), at: frame) else { return .nan }
        return sample.presentedTopPt + sample.presentedHeightPt / 2
    }

    private func jumpId(_ run: EngineRun, _ index: Int = 0) -> IntentId {
        run.result.intents.filter { if case .jump = $0.intent.kind { return true } else { return false } }[index].intent.id
    }

    func testC017NearJumpGlidesToTheCentreHoldsHighlightsAtLandingAndPushesTheReplySource() {
        let source = ReturnEntry(key: key(110), order: World.w300().history[110].order, ref: HistoryRef(raw: 110))
        let run = EngineHarness.run(Scenario(name: "C17", start: .reading(row: 106, offsetPt: 0), frames: 80)
            .at(2, .jump(.r(104), JumpSpec(source: .reply(from: source)))))
        assertClean(run, "C17")
        let id = jumpId(run)
        assertNoFailures(Expectations.ended(run.result, id, landed: true), "C17 ended")
        let landing = run.result.landingFrame(of: 0)!
        XCTAssertEqual(run.result.highlightStarts.map { $0.frame }, [landing])
        XCTAssertEqual(centre(run, 104, at: 79), mid, accuracy: 0.5)
        XCTAssertEqual(run.result.mode(at: 79)?.hold, .jump)
        XCTAssertEqual(run.lastDecision(by: 3)?.goDown.returnStackDepth, 1)
        XCTAssertEqual(run.teleports(from: 0), 0)
    }

    func testC018FarJumpTeleportsOnceAndLands() {
        let run = EngineHarness.run(Scenario(name: "C18", start: .pinned, frames: 80).at(2, .jump(.r(100), JumpSpec())))
        assertClean(run, "C18")
        XCTAssertEqual(run.teleports(from: 0), 1)
        assertNoFailures(Expectations.ended(run.result, jumpId(run), landed: true), "C18")
        XCTAssertEqual(centre(run, 100, at: 79), mid, accuracy: 0.5)
    }

    func testC019UnloadedTargetWaitsForItsWindowShowsProgressAndLandsInOneDecision() {
        var world = World.w300()
        world.loaded = 200..<300
        let run = EngineHarness.run(Scenario(name: "C19", world: world, start: .pinned, frames: 120)
            .at(2, .jumpUnloaded(historyIndex: 60, JumpSpec())))
        assertClean(run, "C19")
        let id = jumpId(run)
        XCTAssertEqual(run.requests(containing: "loadWindow").count, 1)
        XCTAssertEqual(run.requests(containing: "progress").count, 2, run.requests(containing: "progress").joined(separator: ","))
        XCTAssertEqual(run.result.mode(at: 5)?.awaitingWindow, true)
        assertNoFailures(Expectations.ended(run.result, id, landed: true), "C19")
        XCTAssertEqual(centre(run, 60, at: 119), mid, accuracy: 0.5)
        XCTAssertEqual(run.result.highlightStarts.count, 1)
    }

    func testC036MissingTargetToastsAndMovesNothing() {
        var world = World.w300()
        world.loaded = 200..<300
        let run = EngineHarness.run(Scenario(name: "C36", world: world, start: .pinned, frames: 40)
            .at(2, .jumpUnloaded(historyIndex: 5_000, JumpSpec())))
        assertClean(run, "C36")
        let ends = run.ends(jumpId(run))
        XCTAssertEqual(ends.map { $0.reason }, [.missing])
        XCTAssertEqual(run.requests(containing: "toast").count, 1)
        XCTAssertEqual(run.result.mode(at: 39)?.kind, .pinned)
        XCTAssertTrue(run.result.highlightStarts.isEmpty)
    }

    func testC022FullyVisibleTargetEndsWithoutMotionAndHighlightsNow() {
        let run = EngineHarness.run(Scenario(name: "C22", start: .reading(row: 100, offsetPt: 0), frames: 30)
            .at(2, .jump(.r(101), JumpSpec())))
        assertClean(run, "C22")
        XCTAssertEqual(run.ends(jumpId(run)).map { $0.reason }, [.noMotion])
        XCTAssertEqual(run.result.highlightStarts.map { $0.frame }, [2])
        assertNoFailures(Expectations.still(run.result, rows: [key(101)], frames: 1...29), "C22")
        XCTAssertEqual(run.result.mode(at: 29)?.hold, .jump)
    }

    func testC024DateJumpPutsTheRowAtTopPlusGapWithoutHighlight() {
        let run = EngineHarness.run(Scenario(name: "C24", start: .pinned, frames: 80)
            .at(2, .jump(.r(200), JumpSpec(placement: .top(gapPx: 80), highlight: nil, source: .date))))
        assertClean(run, "C24")
        assertNoFailures(Expectations.placed(run.result, row: key(200), linePt: viewport.topPt + 40, at: 79), "C24")
        XCTAssertTrue(run.result.highlightStarts.isEmpty)
    }

    func testC026ToNewestGlidesAndPinsAtLanding() {
        let run = EngineHarness.run(Scenario(name: "C26", start: .reading(row: 280, offsetPt: 0), frames: 80)
            .at(2, .toNewest)
            .at(10, .incoming(heightPt: 90)))
        assertClean(run, "C26")
        XCTAssertEqual(run.result.mode(at: 79)?.kind, .pinned)
        XCTAssertTrue(run.result.highlightStarts.isEmpty)
        XCTAssertEqual(run.result.navigationEnds.map { $0.end.landed }, [true])
    }

    func testC027ToNewestWithTheNewestUnloadedAwaitsItsWindow() {
        var world = World.w300()
        world.loaded = 50..<150
        let run = EngineHarness.run(Scenario(name: "C27", world: world, start: .reading(row: 100, offsetPt: 0), frames: 100)
            .at(2, .toNewest))
        assertClean(run, "C27")
        XCTAssertEqual(run.requests(containing: "loadWindow(ChatHistoryPosition.WindowTarget.newest").count, 1)
        XCTAssertEqual(run.result.mode(at: 99)?.kind, .pinned)
    }

    func testC028TallNewestWhollyBelowTakesTwoPresses() {
        var world = World.w300()
        world.history[299].heightPt = 1400
        let run = EngineHarness.run(Scenario(name: "C28", world: world, start: .reading(row: 290, offsetPt: 0), frames: 140)
            .at(2, .toNewest)
            .at(70, .toNewest))
        assertClean(run, "C28")
        XCTAssertEqual(run.result.mode(at: 69)?.hold, .jump)
        assertNoFailures(Expectations.placed(run.result, row: key(299), linePt: viewport.topPt + viewport.topClearancePt, at: 69), "C28 first")
        XCTAssertEqual(run.result.mode(at: 139)?.kind, .pinned)
    }

    func testC029ToOldestHoldsAtTheStart() {
        let run = EngineHarness.run(Scenario(name: "C29", start: .reading(row: 4, offsetPt: 0), frames: 80).at(2, .toOldest))
        assertClean(run, "C29")
        assertNoFailures(Expectations.placed(run.result, row: key(0), linePt: viewport.topPt, at: 79), "C29")
        XCTAssertEqual(run.result.mode(at: 79)?.hold, .jump)
    }

    func testC033SearchJumpIsAnInstantPlacementThatEndsOnceAndHighlights() {
        let run = EngineHarness.run(Scenario(name: "C33", start: .pinned, frames: 30)
            .at(2, .jump(.r(120), JumpSpec(animated: false, source: .search, skipsWhenFullyVisible: false))))
        assertClean(run, "C33", evaluates: [.presence, .rest])
        XCTAssertEqual(run.ends(jumpId(run)).map { $0.reason }, [.landed])
        XCTAssertEqual(run.decisions.first { $0.frame == 2 }?.instantReason, .instantPlacement)
        XCTAssertEqual(run.result.highlightStarts.map { $0.frame }, [2])
        XCTAssertEqual(centre(run, 120, at: 2), mid, accuracy: 0.5)
    }

    func testC038SecondJumpSupersedesTheFirstFromThePresentedPosition() {
        let run = EngineHarness.run(Scenario(name: "C38", start: .reading(row: 150, offsetPt: 0), frames: 90)
            .at(2, .jump(.r(146), JumpSpec()))
            .at(12, .jump(.r(155), JumpSpec())))
        assertClean(run, "C38")
        XCTAssertEqual(run.ends(jumpId(run, 0)).map { $0.reason }, [.superseded])
        assertNoFailures(Expectations.ended(run.result, jumpId(run, 1), landed: true), "C38 second")
        XCTAssertEqual(run.result.highlightStarts.map { $0.id }, [jumpId(run, 1)])
        XCTAssertEqual(centre(run, 155, at: 89), mid, accuracy: 0.5)
    }

    func testC041ReSetLocationWithTheOldIdIsDropped() {
        let run = EngineHarness.run(Scenario(name: "C41", start: .reading(row: 150, offsetPt: 0), frames: 90)
            .at(2, .jump(.r(146), JumpSpec()))
            .at(60, .reSetLocation))
        assertClean(run, "C41")
        let applied = run.decisions.flatMap { $0.appliedIntents }
        XCTAssertEqual(applied.filter { $0 == jumpId(run).raw }.count, 1)
        XCTAssertEqual(run.result.highlightStarts.count, 1)
        assertNoFailures(Expectations.still(run.result, rows: [key(146)], frames: 59...89), "C41")
    }

    func testC042ReaimThroughUpdatesKeepsTheGlideAndLandsCentred() {
        let run = EngineHarness.run(Scenario(name: "C42", start: .reading(row: 160, offsetPt: 0), frames: 100)
            .at(2, .jump(.r(140), JumpSpec()))
            .at(5, .grow(.r(145), byPt: 120, at: .end, byUser: false))
            .at(9, .grow(.r(140), byPt: 80, at: .end, byUser: false), .insert(count: 3, heightPt: 50, at: .before(.r(138))))
            .at(14, .delete([.r(150)])))
        assertClean(run, "C42")
        assertNoFailures(Expectations.ended(run.result, jumpId(run), landed: true), "C42")
        XCTAssertEqual(centre(run, 140, at: 99), mid, accuracy: 0.5)
        XCTAssertLessThanOrEqual(run.teleports(from: 0), 1)
    }

    func testC044TargetDeletedDuringTheGlideLandsOnTheSurvivorWithoutHighlight() {
        let run = EngineHarness.run(Scenario(name: "C44", start: .reading(row: 160, offsetPt: 0), frames: 100)
            .at(2, .jump(.r(150), JumpSpec()))
            .at(8, .delete([.r(150)])))
        assertClean(run, "C44")
        XCTAssertEqual(run.ends(jumpId(run)).map { $0.landed }, [false])
        XCTAssertTrue(run.result.highlightStarts.isEmpty)
        XCTAssertEqual(run.result.mode(at: 99)?.kind, .reading)
    }

    func testC071TargetRenamedDuringTheGlideStillLandsAndHighlightsTheNewKey() {
        let run = EngineHarness.run(Scenario(name: "C71 glide", start: .reading(row: 160, offsetPt: 0), frames: 100)
            .at(2, .jump(.r(150), JumpSpec()))
            .at(8, .rename(.r(150), toKey: 88_150)))
        assertClean(run, "C71 glide")
        assertNoFailures(Expectations.ended(run.result, jumpId(run), landed: true), "C71 glide")
        XCTAssertEqual(run.result.highlightStarts.map { $0.key }, [RowKey(88_150)])
    }

    func testC165InstantJumpsEndExactlyOnce() {
        let run = EngineHarness.run(Scenario(name: "C165", start: .pinned, frames: 30)
            .at(2, .jump(.r(100), JumpSpec(animated: false)))
            .at(4, .jump(.r(100), JumpSpec(animated: false)))
            .at(6, .jump(.r(200), JumpSpec(animated: false, highlight: nil))))
        assertClean(run, "C165")
        let ids = run.result.intents.compactMap { entry -> IntentId? in
            if case .jump = entry.intent.kind { return entry.intent.id }
            return nil
        }
        for id in ids {
            XCTAssertEqual(run.ends(id).count, 1)
        }
    }
}
