import XCTest
import ChatHistoryPosition
import ChatHistoryPositionLab

final class PromptHoldTests: XCTestCase {
    private let viewport = Viewport()
    private let prompt = RowKey(800_001)
    private let reply = RowKey(800_002)
    private var liftLinePt: Double { viewport.topPt + viewport.topClearancePt }
    private var pinPt: Double { viewport.bottomPt - viewport.restGapPt }

    private func lifted(frames: Int = 60) -> Scenario {
        Scenario(name: "prompt", start: .pinned, frames: frames)
            .at(2, .incoming(heightPt: 60), .promptHold(.key(prompt.raw), gapPt: 0))
    }

    private func streaming(_ scenario: Scenario, from start: Int, to end: Int, everyFrames step: Int = 1, byPt growth: Double = 10) -> Scenario {
        var copy = scenario.at(start, .incoming(heightPt: 40))
        var frame = start + 1
        while frame <= end {
            copy = copy.at(frame, .grow(.key(reply.raw), byPt: growth, at: .end, byUser: false))
            frame += step
        }
        return copy
    }

    private func promptTop(_ run: EngineRun, _ frame: Int) -> Double {
        run.result.row(prompt, at: frame)?.presentedTopPt ?? .nan
    }

    private func decisions(_ run: EngineRun, _ frames: ClosedRange<Int>) -> [DecisionRecord] {
        run.decisions.filter { frames.contains($0.frame) }
    }

    func testC116TheLiftSetsTheSlackBeforeItsStartAndHoldsThePromptAtTheTop() {
        let run = EngineHarness.run(lifted())
        assertClean(run, "lift")
        let start = run.decisions.first { $0.frame == 2 }!
        XCTAssertTrue(start.navigation.hasPrefix("start"), start.navigation)
        XCTAssertGreaterThan(start.mode.bottomSlackPx, 0)
        XCTAssertEqual(start.expected.bottomSlackPx, start.mode.bottomSlackPx)
        XCTAssertEqual(run.result.mode(at: 59)?.hold, .prompt)
        XCTAssertEqual(promptTop(run, 59), liftLinePt, accuracy: 0.5)
        XCTAssertEqual(run.result.navigationEnds.map { $0.end.landed }, [true])
        let screenBottom = run.result.row(prompt, at: 59)!.presentedBottomPt
        XCTAssertEqual(Double(run.engine.bottomSlackPx) / 2, pinPt - screenBottom, accuracy: 0.5)
    }

    func testC117GapZeroUsesTheClearanceAndTheSameMode() {
        let run = EngineHarness.run(Scenario(name: "C117", start: .pinned, frames: 60)
            .at(2, .incoming(heightPt: 60), .promptHold(.key(prompt.raw), gapPt: 0)))
        assertClean(run, "C117")
        XCTAssertEqual(run.result.mode(at: 59)?.hold, .prompt)
    }

    func testAStreamingReplyKeepsThePromptPixelFixedAndConsumesTheSlackExactly() {
        let run = EngineHarness.run(streaming(lifted(frames: 140), from: 60, to: 100))
        assertClean(run, "stream", evaluates: [.instant, .anchor, .side, .presence, .rest])
        assertNoFailures(Expectations.still(run.result, rows: [prompt], frames: 55...139, tolerance: 1e-6), "the prompt moved")
        let growing = decisions(run, 61...100)
        XCTAssertEqual(growing.count, 40)
        var previous = decisions(run, 60...60).last!.mode.bottomSlackPx
        for decision in growing {
            XCTAssertEqual(previous - decision.mode.bottomSlackPx, 20, "slack shrinks by exactly the growth at frame \(decision.frame)")
            XCTAssertEqual(decision.mode.hold, .prompt)
            previous = decision.mode.bottomSlackPx
        }
    }

    func testSlackReachingZeroTurnsTheHoldIntoPinnedWithoutAStepAndGrowthThenFollowsAsPinned() {
        let run = EngineHarness.run(streaming(lifted(frames: 240), from: 60, to: 170, byPt: 12))
        assertClean(run, "exhaust", evaluates: [.instant, .anchor, .pin, .presence, .rest])
        guard let exhausted = run.decisions.first(where: { $0.frame > 60 && $0.mode.kind == .pinned }) else {
            return XCTFail("the hold never turned into pinned")
        }
        XCTAssertEqual(exhausted.holdRelease, .promptSlackExhausted)
        XCTAssertEqual(exhausted.mode.bottomSlackPx, 0)
        let before = decisions(run, 60...(exhausted.frame - 1)).last!
        XCTAssertLessThanOrEqual(before.mode.bottomSlackPx, 24, "the last held decision had less slack than one growth step")
        XCTAssertTrue(run.decisions.filter { $0.frame > exhausted.frame }.allSatisfy { $0.mode.kind == .pinned })
        XCTAssertEqual(run.result.row(reply, at: 239)!.presentedBottomPt, pinPt, accuracy: 0.5)
        XCTAssertEqual(exhausted.offsetPx - before.offsetPx, 24 - before.mode.bottomSlackPx,
                       "at the exhaustion only the growth beyond the remaining slack pushes the content up")
    }

    func testUserScrollDuringTheStreamReleasesTheHoldTheSlackOnlyShrinksAndNothingMovesWhenItRetires() {
        let scenario = streaming(lifted(frames: 220), from: 60, to: 160, everyFrames: 2, byPt: 10)
            .at(80, .input(.wheel(lines: -3)))
        let run = EngineHarness.run(scenario)
        assertClean(run, "scroll", evaluates: [.instant, .anchor, .presence, .rest])
        XCTAssertTrue(run.decisions.contains { $0.frame == 80 && $0.holdRelease == .userInput })
        let after = run.decisions.filter { $0.frame >= 80 }
        for (a, b) in zip(after, after.dropFirst()) {
            XCTAssertLessThanOrEqual(b.mode.bottomSlackPx, a.mode.bottomSlackPx, "slack grew at frame \(b.frame)")
        }
        XCTAssertEqual(after.last?.mode.bottomSlackPx, 0)
        XCTAssertEqual(run.result.mode(at: 219)?.kind, .reading)
        assertNoFailures(Expectations.still(run.result, rows: [prompt], frames: 100...219, tolerance: 1e-6), "something moved after the input")
    }

    func testASecondPromptWhileTheFirstReplyStreamsLiftsTheNewPrompt() {
        let second = RowKey(800_003)
        var scenario = streaming(lifted(frames: 200), from: 60, to: 90, byPt: 8)
            .at(91, .incoming(heightPt: 50), .promptHold(.key(second.raw), gapPt: 0))
        for frame in stride(from: 93, through: 120, by: 1) {
            scenario = scenario.at(frame, .grow(.key(reply.raw), byPt: 4, at: .end, byUser: false))
        }
        let run = EngineHarness.run(scenario)
        assertClean(run, "second prompt")
        let lifts = run.result.intents.filter { if case .promptHold = $0.intent.kind { return true } else { return false } }
        XCTAssertEqual(lifts.count, 2)
        XCTAssertEqual(run.ends(lifts[1].intent.id).map { $0.landed }, [true])
        XCTAssertEqual(run.result.mode(at: 199)?.hold, .prompt)
        XCTAssertEqual(run.result.row(second, at: 199)!.presentedTopPt, liftLinePt, accuracy: 0.5)
    }

    func testTheComposerChangingDuringTheStreamMovesNothingAndKeepsTheSlackAccount() {
        let scenario = streaming(lifted(frames: 160), from: 60, to: 110, everyFrames: 2, byPt: 6)
            .at(75, .insets(topPt: nil, bottomPt: 660, curve: .easeOut(duration: 0.25)))
            .at(95, .insets(topPt: nil, bottomPt: 720, curve: .easeOut(duration: 0.25)))
        let run = EngineHarness.run(scenario)
        assertClean(run, "composer")
        assertNoFailures(Expectations.still(run.result, rows: [prompt], frames: 55...159, tolerance: 1e-6), "the prompt moved")
        let at75 = run.decisions.last { $0.frame == 75 }!
        let at74 = run.decisions.last { $0.frame <= 74 }!
        XCTAssertEqual(at75.mode.bottomSlackPx - at74.mode.bottomSlackPx, -120 - 12, "a 60 pt taller composer takes 60 pt of slack, the growth 6 pt")
    }

    func testTheDraftTurningIntoTheSentMessageMovesNothing() {
        let scenario = streaming(lifted(frames: 120), from: 60, to: 100, everyFrames: 2, byPt: 6)
            .at(70, .rename(.key(prompt.raw), toKey: 900_001))
        let run = EngineHarness.run(scenario)
        assertClean(run, "rename", evaluates: [.instant, .anchor, .presence, .rest])
        assertNoFailures(Expectations.still(run.result, rows: [RowKey(900_001)], frames: 70...119, tolerance: 1e-6), "rename")
        XCTAssertEqual(run.result.mode(at: 119)?.anchor?.key, RowKey(900_001))
        XCTAssertEqual(run.result.mode(at: 119)?.hold, .prompt)
    }

    func testADraftRegroupedWithItsAttachmentMovesNothing() {
        let attachment = RowKey(800_002)
        let replyKey = RowKey(800_003)
        var scenario = Scenario(name: "regroup", start: .pinned, frames: 140)
            .at(2, .incoming(heightPt: 60), .incoming(heightPt: 80), .promptHold(.key(prompt.raw), gapPt: 0))
            .at(60, .incoming(heightPt: 40))
            .at(70, .regroup([.key(prompt.raw), .key(attachment.raw)], intoKey: 900_002, heightPt: 140))
        for frame in stride(from: 61, through: 110, by: 2) {
            scenario = scenario.at(frame, .grow(.key(replyKey.raw), byPt: 6, at: .end, byUser: false))
        }
        let run = EngineHarness.run(scenario)
        assertClean(run, "regroup", evaluates: [.instant, .anchor, .presence, .rest])
        assertNoFailures(Expectations.still(run.result, rows: [RowKey(900_002)], frames: 70...139, tolerance: 1e-6), "regroup")
        XCTAssertEqual(run.result.mode(at: 139)?.hold, .prompt)
    }

    func testHidingAndShowingDuringTheStreamMovesNothing() {
        let scenario = streaming(lifted(frames: 160), from: 60, to: 130, everyFrames: 2, byPt: 6)
            .at(80, .hide)
            .at(110, .show)
        let run = EngineHarness.run(scenario)
        assertClean(run, "hide")
        let hidden = run.decisions.filter { $0.frame > 80 && $0.frame < 110 }
        XCTAssertTrue(hidden.allSatisfy { $0.motion == "instant" })
        XCTAssertEqual(promptTop(run, 79), promptTop(run, 159), accuracy: 1e-6)
        XCTAssertEqual(run.result.mode(at: 159)?.hold, .prompt)
    }

    func testStreamingDuringTheLiftReaimsAndStillLandsOnTheTop() {
        var scenario = lifted(frames: 120).at(6, .incoming(heightPt: 40))
        for frame in 7...40 {
            scenario = scenario.at(frame, .grow(.key(reply.raw), byPt: 5, at: .end, byUser: false))
        }
        let run = EngineHarness.run(scenario)
        assertClean(run, "stream during lift")
        XCTAssertEqual(run.result.navigationEnds.map { $0.end.landed }, [true])
        XCTAssertEqual(promptTop(run, 119), liftLinePt, accuracy: 0.5)
        XCTAssertEqual(run.result.mode(at: 119)?.hold, .prompt)
    }
}
