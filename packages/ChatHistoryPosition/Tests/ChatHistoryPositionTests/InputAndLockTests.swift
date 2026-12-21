import XCTest
import ChatHistoryPosition

final class InputAndLockTests: XCTestCase {
    private func key(_ row: Int) -> RowKey { EngineHarness.key(row) }
    private var pinPt: Double { let v = Viewport(); return v.bottomPt - v.restGapPt }

    func testInputHoldsPinsAndReleases() {
        let c85 = EngineHarness.runChecked(Scenario(name: "C85", start: .held(row: 150, placement: .center), frames: 40).at(5, .input(.wheel(lines: -2))))
        XCTAssertTrue(c85.decisions.contains { $0.decision.holdRelease == .userInput })
        XCTAssertEqual(c85.result.mode(at: 39)?.kind, .reading)

        let c47 = EngineHarness.runChecked(Scenario(name: "C47", start: .pinned, frames: 60).at(3, .input(.wheel(lines: 0))).at(5, .incoming(heightPt: 90)))
        XCTAssertTrue(c47.decisions.contains { $0.decision.motion == .animated(.easeOut(duration: 0.2)) && $0.decision.mode.kind == .pinned && $0.decision.mode.tracking == nil })
        XCTAssertEqual(c47.result.mode(at: 59)?.kind, .pinned)
        XCTAssertEqual(c47.result.row(RowKey(800_001), at: 59)!.presentedBottomPt, pinPt, accuracy: 0.5)

        let release = EngineHarness.runChecked(Scenario(name: "release", start: .pinned, frames: 60)
            .at(3, .input(.wheel(lines: -4))).at(30, .incoming(heightPt: 90)).at(32, .incoming(heightPt: 60)))
        XCTAssertEqual(release.result.mode(at: 59)?.kind, .reading)
        release.assertStill([key(299)], frames: 25...59)

        let c95 = EngineHarness.runChecked(Scenario(name: "C95", start: .reading(row: 296, offsetPt: 0), frames: 80)
            .at(3, .input(.wheel(lines: 60))).at(40, .incoming(heightPt: 80)))
        XCTAssertEqual(c95.result.mode(at: 39)?.kind, .pinned)
        XCTAssertEqual(c95.result.row(RowKey(800_001), at: 79)!.presentedBottomPt, pinPt, accuracy: 0.5)
    }

    func testInputInterruptsGlidesAndWindowLoads() {
        let c94 = EngineHarness.runChecked(Scenario(name: "C94", start: .reading(row: 110, offsetPt: 0), frames: 60)
            .at(2, .jump(.r(105), JumpSpec())).at(14, .input(.wheel(lines: 0))))
        XCTAssertEqual(c94.ends(c94.result.jumpIds[0]).map(\.reason), [.userInput])
        XCTAssertEqual(c94.result.highlightStarts.map(\.frame), [14])
        XCTAssertEqual(c94.result.mode(at: 59)?.kind, .reading)
        c94.assertStill([key(105)], frames: 16...59)

        let c127 = EngineHarness.runChecked(Scenario(name: "C127", start: .pinned, frames: 40)
            .at(2, .jump(.r(100), JumpSpec())).at(3, .input(.wheel(lines: 0))))
        XCTAssertEqual(c127.ends(c127.result.jumpIds[0]).map(\.reason), [.userInput])
        XCTAssertTrue(c127.result.highlightStarts.isEmpty)

        let c39 = EngineHarness.runChecked(Scenario(name: "C39", world: .w300(loaded: 200..<300), start: .pinned, frames: 40)
            .at(2, .jumpUnloaded(historyIndex: 50, JumpSpec())).at(4, .input(.wheel(lines: -1))))
        XCTAssertEqual(c39.ends(c39.result.jumpIds[0]).map(\.reason), [.userInput])
        XCTAssertEqual(c39.requests(containing: "cancelWindow").count, 1)
        XCTAssertEqual(c39.runner.server.outstandingWindows, [])
    }
}
