import XCTest
import ChatHistoryPosition

final class PromptHoldTests: XCTestCase {
    private let viewport = Viewport(), prompt = RowKey(800_001), reply = RowKey(800_002)
    private var liftLinePt: Double { viewport.topPt + viewport.topClearancePt }
    private var pinPt: Double { viewport.bottomPt - viewport.restGapPt }

    private func lifted(frames: Int = 60) -> Scenario {
        Scenario(name: "prompt", start: .pinned, frames: frames).at(2, .incoming(heightPt: 60), .promptHold(.key(prompt.raw), gapPt: 0))
    }

    private func streaming(_ scenario: Scenario, from start: Int, to end: Int, everyFrames step: Int = 1, byPt growth: Double = 10) -> Scenario {
        var copy = scenario.at(start, .incoming(heightPt: 40))
        for frame in stride(from: start + 1, through: end, by: step) {
            copy = copy.at(frame, .grow(.key(reply.raw), byPt: growth, at: .end, byUser: false))
        }
        return copy
    }

    private func promptTop(_ run: EngineRun, _ frame: Int) -> Double { run.result.row(prompt, at: frame)?.presentedTopPt ?? .nan }
    private func decisions(_ run: EngineRun, _ frames: ClosedRange<Int>) -> [(decision: Decision, frame: Int)] { run.decisions.filter { frames.contains($0.frame) } }

    func testLiftAndStreamingConsumeSlackPixelFixed() {
        let lift = EngineHarness.runChecked(lifted(), label: "lift")
        let start = lift.decisions.first { $0.frame == 2 }!.decision
        if case .start = start.navigation {} else { XCTFail("did not start") }
        XCTAssertGreaterThan(start.mode.bottomSlackPx, 0)
        XCTAssertEqual(lift.result.mode(at: 59)?.hold, .prompt)
        XCTAssertEqual(promptTop(lift, 59), liftLinePt, accuracy: 0.5)
        XCTAssertEqual(lift.result.navigationEnds.map(\.end.landed), [true])
        XCTAssertEqual(Double(lift.engine.summary.bottomSlackPx) / 2, pinPt - lift.result.row(prompt, at: 59)!.presentedBottomPt, accuracy: 0.5)

        let stream = EngineHarness.runChecked(streaming(lifted(frames: 140), from: 60, to: 100), label: "stream", evaluates: [.instant, .anchor, .side, .presence, .rest])
        stream.assertStill([prompt], frames: 55...139, tolerance: 1e-6)
        let growing = decisions(stream, 61...100)
        XCTAssertEqual(growing.count, 40)
        var previous = decisions(stream, 60...60).last!.decision.mode.bottomSlackPx
        for entry in growing {
            XCTAssertEqual(previous - entry.decision.mode.bottomSlackPx, 20)
            XCTAssertEqual(entry.decision.mode.hold, .prompt)
            previous = entry.decision.mode.bottomSlackPx
        }
    }

    func testSlackExhaustionAndUserScrollRelease() {
        let exhaust = EngineHarness.runChecked(streaming(lifted(frames: 240), from: 60, to: 170, byPt: 12), label: "exhaust", evaluates: [.instant, .anchor, .pin, .presence, .rest])
        guard let exhausted = exhaust.decisions.first(where: { $0.frame > 60 && $0.decision.mode.kind == .pinned }) else {
            return XCTFail("hold never turned into pinned")
        }
        XCTAssertEqual(exhausted.decision.holdRelease, .promptSlackExhausted)
        XCTAssertEqual(exhausted.decision.mode.bottomSlackPx, 0)
        let before = decisions(exhaust, 60...(exhausted.frame - 1)).last!.decision
        XCTAssertLessThanOrEqual(before.mode.bottomSlackPx, 24)
        XCTAssertTrue(exhaust.decisions.filter { $0.frame > exhausted.frame }.allSatisfy { $0.decision.mode.kind == .pinned })
        XCTAssertEqual(exhaust.result.row(reply, at: 239)!.presentedBottomPt, pinPt, accuracy: 0.5)
        XCTAssertEqual(exhausted.decision.offsetPx - before.offsetPx, 24 - before.mode.bottomSlackPx)

        let scroll = EngineHarness.runChecked(streaming(lifted(frames: 220), from: 60, to: 160, everyFrames: 2, byPt: 10).at(80, .input(.wheel(lines: -3))),
                                              label: "scroll", evaluates: [.instant, .anchor, .presence, .rest])
        XCTAssertTrue(scroll.decisions.contains { $0.frame == 80 && $0.decision.holdRelease == .userInput })
        let after = scroll.decisions.filter { $0.frame >= 80 }
        for (a, b) in zip(after, after.dropFirst()) { XCTAssertLessThanOrEqual(b.decision.mode.bottomSlackPx, a.decision.mode.bottomSlackPx) }
        XCTAssertEqual(after.last?.decision.mode.bottomSlackPx, 0)
        XCTAssertEqual(scroll.result.mode(at: 219)?.kind, .reading)
        scroll.assertStill([prompt], frames: 100...219, tolerance: 1e-6)
    }

    func testSecondPromptAndStreamingDuringLift() {
        let second = RowKey(800_003)
        var s1 = streaming(lifted(frames: 200), from: 60, to: 90, byPt: 8).at(91, .incoming(heightPt: 50), .promptHold(.key(second.raw), gapPt: 0))
        for frame in 93...120 { s1 = s1.at(frame, .grow(.key(reply.raw), byPt: 4, at: .end, byUser: false)) }
        let run1 = EngineHarness.runChecked(s1, label: "second prompt")
        let lifts = run1.result.intents.filter { if case .promptHold = $0.intent.kind { return true } else { return false } }
        XCTAssertEqual(lifts.count, 2)
        XCTAssertEqual(run1.ends(lifts[1].intent.id).map(\.landed), [true])
        XCTAssertEqual(run1.result.mode(at: 199)?.hold, .prompt)
        XCTAssertEqual(run1.result.row(second, at: 199)!.presentedTopPt, liftLinePt, accuracy: 0.5)

        var s2 = lifted(frames: 120).at(6, .incoming(heightPt: 40))
        for frame in 7...40 { s2 = s2.at(frame, .grow(.key(reply.raw), byPt: 5, at: .end, byUser: false)) }
        let run2 = EngineHarness.runChecked(s2, label: "stream during lift")
        XCTAssertEqual(run2.result.navigationEnds.map(\.end.landed), [true])
        XCTAssertEqual(promptTop(run2, 119), liftLinePt, accuracy: 0.5)
        XCTAssertEqual(run2.result.mode(at: 119)?.hold, .prompt)
    }

    func testComposerRenameRegroupAndVisibilityDuringStream() {
        let composer = EngineHarness.runChecked(streaming(lifted(frames: 160), from: 60, to: 110, everyFrames: 2, byPt: 6)
            .at(75, .insets(topPt: nil, bottomPt: 660, curve: .easeOut(duration: 0.25)))
            .at(95, .insets(topPt: nil, bottomPt: 720, curve: .easeOut(duration: 0.25))), label: "composer")
        composer.assertStill([prompt], frames: 55...159, tolerance: 1e-6)
        XCTAssertEqual(composer.decisions.last { $0.frame == 75 }!.decision.mode.bottomSlackPx - composer.decisions.last { $0.frame <= 74 }!.decision.mode.bottomSlackPx, -132)

        let renamed = EngineHarness.runChecked(streaming(lifted(frames: 120), from: 60, to: 100, everyFrames: 2, byPt: 6)
            .at(70, .rename(.key(prompt.raw), toKey: 900_001)), label: "rename", evaluates: [.instant, .anchor, .presence, .rest])
        renamed.assertStill([RowKey(900_001)], frames: 70...119, tolerance: 1e-6)
        XCTAssertEqual(renamed.result.mode(at: 119)?.anchor?.key, RowKey(900_001))
        XCTAssertEqual(renamed.result.mode(at: 119)?.hold, .prompt)

        var rg = Scenario(name: "regroup", start: .pinned, frames: 140)
            .at(2, .incoming(heightPt: 60), .incoming(heightPt: 80), .promptHold(.key(prompt.raw), gapPt: 0))
            .at(60, .incoming(heightPt: 40))
            .at(70, .regroup([.key(prompt.raw), .key(800_002)], intoKey: 900_002, heightPt: 140))
        for frame in stride(from: 61, through: 110, by: 2) { rg = rg.at(frame, .grow(.key(800_003), byPt: 6, at: .end, byUser: false)) }
        let regrouped = EngineHarness.runChecked(rg, label: "regroup", evaluates: [.instant, .anchor, .presence, .rest])
        regrouped.assertStill([RowKey(900_002)], frames: 70...139, tolerance: 1e-6)
        XCTAssertEqual(regrouped.result.mode(at: 139)?.hold, .prompt)

        let hidden = EngineHarness.runChecked(streaming(lifted(frames: 160), from: 60, to: 130, everyFrames: 2, byPt: 6).at(80, .hide).at(110, .show), label: "hide")
        XCTAssertTrue(hidden.decisions.filter { $0.frame > 80 && $0.frame < 110 }.allSatisfy { $0.decision.motion == .instant })
        XCTAssertEqual(promptTop(hidden, 79), promptTop(hidden, 159), accuracy: 1e-6)
        XCTAssertEqual(hidden.result.mode(at: 159)?.hold, .prompt)
    }
}
