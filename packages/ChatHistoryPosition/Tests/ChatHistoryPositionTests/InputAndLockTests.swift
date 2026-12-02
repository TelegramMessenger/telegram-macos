import XCTest
import ChatHistoryPosition
import ChatHistoryPositionLab

final class InputAndLockTests: XCTestCase {
    private func key(_ row: Int) -> RowKey { EngineHarness.key(row) }
    private let viewport = Viewport()
    private var pinPt: Double { viewport.bottomPt - viewport.restGapPt }

    private func jumpId(_ run: EngineRun) -> IntentId {
        run.result.intents.first { if case .jump = $0.intent.kind { return true } else { return false } }!.intent.id
    }

    func testC085InputReleasesAHold() {
        let run = EngineHarness.run(Scenario(name: "C85", start: .held(row: 150, placement: .center), frames: 40)
            .at(5, .input(.wheel(lines: -2))))
        assertClean(run, "C85")
        XCTAssertTrue(run.decisions.contains { $0.holdRelease == .userInput })
        XCTAssertEqual(run.result.mode(at: 39)?.kind, .reading)
    }

    func testC047PinnedInputWithinEpsilonSettlesToTheNewBottomAndRepins() {
        let run = EngineHarness.run(Scenario(name: "C47", start: .pinned, frames: 60)
            .at(3, .input(.wheel(lines: 0)))
            .at(5, .incoming(heightPt: 90)))
        assertClean(run, "C47")
        XCTAssertTrue(run.decisions.contains { $0.motion.contains("0.2") && $0.mode.kind == .pinned && $0.mode.tracking == nil })
        XCTAssertEqual(run.result.mode(at: 59)?.kind, .pinned)
        XCTAssertEqual(run.result.row(RowKey(800_001), at: 59)!.presentedBottomPt, pinPt, accuracy: 0.5)
    }

    func testPinnedInputPastEpsilonReleasesThePinAndArrivalsThenStayHidden() {
        let run = EngineHarness.run(Scenario(name: "release", start: .pinned, frames: 60)
            .at(3, .input(.wheel(lines: -4)))
            .at(30, .incoming(heightPt: 90))
            .at(32, .incoming(heightPt: 60)))
        assertClean(run, "release")
        XCTAssertEqual(run.result.mode(at: 59)?.kind, .reading)
        assertNoFailures(Expectations.still(run.result, rows: [key(299)], frames: 25...59), "arrivals moved the reading view")
        XCTAssertEqual(run.lastDecision(by: 59)?.goDown.hiddenArrivals, 2)
        XCTAssertEqual(run.lastDecision(by: 59)?.goDown.visible, true)
    }

    func testC095InputComingToRestAtTheNewestEdgePins() {
        let run = EngineHarness.run(Scenario(name: "C95", start: .reading(row: 296, offsetPt: 0), frames: 80)
            .at(3, .input(.wheel(lines: 60)))
            .at(40, .incoming(heightPt: 80)))
        assertClean(run, "C95")
        XCTAssertEqual(run.result.mode(at: 39)?.kind, .pinned)
        XCTAssertEqual(run.result.row(RowKey(800_001), at: 79)!.presentedBottomPt, pinPt, accuracy: 0.5)
    }

    func testC094InputFreezesTheGlideAndC127HighlightsAVisibleTarget() {
        let run = EngineHarness.run(Scenario(name: "C94", start: .reading(row: 110, offsetPt: 0), frames: 60)
            .at(2, .jump(.r(105), JumpSpec()))
            .at(14, .input(.wheel(lines: 0))))
        assertClean(run, "C94")
        XCTAssertEqual(run.ends(jumpId(run)).map { $0.reason }, [.userInput])
        XCTAssertEqual(run.result.highlightStarts.map { $0.frame }, [14])
        XCTAssertEqual(run.result.mode(at: 59)?.kind, .reading)
        assertNoFailures(Expectations.still(run.result, rows: [key(105)], frames: 16...59), "the frozen glide kept moving")
    }

    func testC127InterruptedFarFromTheTargetDropsTheHighlight() {
        let run = EngineHarness.run(Scenario(name: "C127", start: .pinned, frames: 40)
            .at(2, .jump(.r(100), JumpSpec()))
            .at(3, .input(.wheel(lines: 0))))
        assertClean(run, "C127")
        XCTAssertEqual(run.ends(jumpId(run)).map { $0.reason }, [.userInput])
        XCTAssertTrue(run.result.highlightStarts.isEmpty)
    }

    func testC039InputWhileAwaitingAWindowCancelsIt() {
        var world = World.w300()
        world.loaded = 200..<300
        let run = EngineHarness.run(Scenario(name: "C39", world: world, start: .pinned, frames: 40)
            .at(2, .jumpUnloaded(historyIndex: 50, JumpSpec()))
            .at(4, .input(.wheel(lines: -1))))
        assertClean(run, "C39")
        XCTAssertEqual(run.ends(jumpId(run)).map { $0.reason }, [.userInput])
        XCTAssertEqual(run.requests(containing: "cancelWindow").count, 1)
        XCTAssertEqual(run.runner.server.outstandingWindows, [])
    }

    func testC084HardLockHoldsTheClickedPointAgainstChangesAndThePin() {
        let run = EngineHarness.run(Scenario(name: "C84", start: .pinned, frames: 60)
            .at(3, .lock(.r(296), pointPt: 20, .menu))
            .at(6, .incoming(heightPt: 90))
            .at(9, .grow(.r(295), byPt: 40, at: .end, byUser: false))
            .at(40, .unlock))
        assertClean(run, "C84", evaluates: [.instant, .anchor, .presence, .rest])
        XCTAssertEqual(run.result.mode(at: 20)?.hold, .lockHard)
        assertNoFailures(Expectations.still(run.result, rows: [key(296)], frames: 3...59), "the locked row moved")
        XCTAssertEqual(run.result.mode(at: 59)?.kind, .reading)
        XCTAssertTrue(run.decisions.contains { $0.holdRelease == .unlock })
    }

    func testC084HoverLockNeverStopsThePin() {
        let run = EngineHarness.run(Scenario(name: "C84 soft", start: .pinned, frames: 60)
            .at(3, .lock(.r(296), pointPt: 20, .hoverPanel))
            .at(6, .incoming(heightPt: 90)))
        assertClean(run, "C84 soft")
        XCTAssertEqual(run.result.mode(at: 59)?.kind, .pinned)
        XCTAssertEqual(run.result.row(RowKey(800_001), at: 59)!.presentedBottomPt, pinPt, accuracy: 0.5)
    }

    func testSoftLockReplacesTheReadingAnchorWhileItLasts() {
        let run = EngineHarness.run(Scenario(name: "soft reading", start: .reading(row: 100, offsetPt: 0), frames: 100)
            .at(20, .lock(.r(103), pointPt: 10, .tooltip))
            .at(22, .grow(.r(101), byPt: 50, at: .end, byUser: false))
            .at(60, .unlock)
            .at(62, .grow(.r(98), byPt: 30, at: .end, byUser: false)))
        assertClean(run, "soft reading", evaluates: [.instant, .anchor, .side, .presence, .rest])
        assertNoFailures(Expectations.still(run.result, rows: [key(103)], frames: 20...99), "the hovered row moved")
        XCTAssertEqual(run.result.displacement(key(100), frames: 21...59) ?? .nan, -50, accuracy: 0.5)
    }

    func testC068ExpansionAboveTheClickKeepsTheTopBelowItKeepsTheBottomAndReleasesAfterwards() {
        let top = EngineHarness.run(Scenario(name: "C68 top", start: .reading(row: 98, offsetPt: 0), frames: 60)
            .at(20, .lock(.r(100), pointPt: 10, .expansion))
            .at(22, .grow(.r(100), byPt: 200, at: .at(30), byUser: true)))
        assertClean(top, "C68 top")
        XCTAssertEqual(top.result.displacement(key(99), frames: 21...59) ?? .nan, 0, accuracy: 0.5)
        XCTAssertEqual(top.result.displacement(key(101), frames: 21...59) ?? .nan, 200, accuracy: 0.5)
        XCTAssertTrue(top.decisions.contains { $0.holdRelease == .expansionApplied })
        XCTAssertEqual(top.result.mode(at: 59)?.kind, .reading)
        let bottom = EngineHarness.run(Scenario(name: "C68 bottom", start: .reading(row: 98, offsetPt: 0), frames: 60)
            .at(20, .lock(.r(100), pointPt: 40, .expansion))
            .at(22, .grow(.r(100), byPt: 200, at: .at(30), byUser: true)))
        assertClean(bottom, "C68 bottom")
        XCTAssertEqual(bottom.result.displacement(key(99), frames: 21...59) ?? .nan, -200, accuracy: 0.5)
        XCTAssertEqual(bottom.result.displacement(key(101), frames: 21...59) ?? .nan, 0, accuracy: 0.5)
    }

    func testC068ExpansionWhilePinnedReleasesThePinWhenItPushesTheEdgeAndShowsGoDown() {
        let run = EngineHarness.run(Scenario(name: "C68 pinned", start: .pinned, frames: 60)
            .at(3, .lock(.r(299), pointPt: 10, .expansion))
            .at(5, .grow(.r(299), byPt: 200, at: .at(30), byUser: true)))
        assertClean(run, "C68 pinned")
        XCTAssertEqual(run.result.mode(at: 59)?.kind, .reading)
        XCTAssertEqual(run.lastDecision(by: 59)?.goDown.visible, true)
        let below = EngineHarness.run(Scenario(name: "C68 pinned below", start: .pinned, frames: 60)
            .at(3, .lock(.r(299), pointPt: 100, .expansion))
            .at(5, .grow(.r(299), byPt: 200, at: .at(30), byUser: true)))
        assertClean(below, "C68 pinned below")
        XCTAssertEqual(below.result.mode(at: 59)?.kind, .pinned)
    }

    func testA17NonStreamingExpansionLockEndsAfterTwoSeconds() {
        let run = EngineHarness.run(Scenario(name: "A17", start: .reading(row: 100, offsetPt: 0), frames: 270)
            .at(5, .lock(.r(101), pointPt: 10, .expansion)))
        assertClean(run, "A17", evaluates: [.presence, .rest])
        XCTAssertEqual(run.result.mode(at: 200)?.hold, .lockHard)
        XCTAssertEqual(run.result.mode(at: 269)?.kind, .reading)
        XCTAssertTrue(run.decisions.contains { $0.holdRelease == .lockTimeout })
    }
}
