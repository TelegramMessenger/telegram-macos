import XCTest
import ChatHistoryPosition
import ChatHistoryPositionLab

final class HighlightAndStackTests: XCTestCase {
    private func key(_ row: Int) -> RowKey { EngineHarness.key(row) }
    private let world = World.w300()

    private func jumpIds(_ run: EngineRun) -> [IntentId] {
        run.result.intents.compactMap { entry -> IntentId? in
            if case .jump = entry.intent.kind { return entry.intent.id }
            return nil
        }
    }

    private func commands(_ run: EngineRun, containing text: String) -> [(frame: Int, text: String)] {
        run.decisions.flatMap { d in d.highlights.filter { $0.contains(text) }.map { (d.frame, $0) } }
    }

    private func entry(_ row: Int) -> ReturnEntry {
        ReturnEntry(key: key(row), order: world.history[row].order, ref: HistoryRef(raw: UInt64(row)))
    }

    func testC119HighlightStartsAtLandingPlaysOnceAndClearsAfterOneSecond() {
        let run = EngineHarness.run(Scenario(name: "C119", start: .reading(row: 108, offsetPt: 0), frames: 200)
            .at(2, .jump(.r(104), JumpSpec()))
            .at(60, .grow(.r(104), byPt: 30, at: .end, byUser: false)))
        assertClean(run, "C119")
        let landing = run.result.landingFrame(of: 0)!
        XCTAssertEqual(run.result.highlightStarts.map { $0.frame }, [landing])
        let clears = commands(run, containing: "clear")
        XCTAssertEqual(clears.count, 1)
        XCTAssertEqual(Double(clears[0].frame - landing) / 120, 1.0, accuracy: 2.0 / 120)
        XCTAssertTrue(run.decisions.filter { $0.frame == 60 }.allSatisfy { $0.highlights.isEmpty }, "C121: an update restarts nothing")
    }

    func testC122SupersessionFadesTheOldHighlightAndC123SameRowCutsIt() {
        let run = EngineHarness.run(Scenario(name: "C122", start: .reading(row: 108, offsetPt: 0), frames: 200)
            .at(2, .jump(.r(104), JumpSpec()))
            .at(60, .jump(.r(110), JumpSpec())))
        assertClean(run, "C122")
        XCTAssertEqual(commands(run, containing: "fadeOut").map { $0.frame }, [60])
        XCTAssertEqual(run.result.highlightStarts.count, 2)
        let same = EngineHarness.run(Scenario(name: "C123", start: .reading(row: 108, offsetPt: 0), frames: 200)
            .at(2, .jump(.r(104), JumpSpec()))
            .at(60, .jump(.r(104), JumpSpec(skipsWhenFullyVisible: true))))
        assertClean(same, "C123")
        XCTAssertEqual(same.result.highlightStarts.map { $0.frame }.count, 2)
        let cut = commands(same, containing: "clear").filter { $0.frame == 60 }
        XCTAssertEqual(cut.count, 1, "the fading record on the same row is cut when the new one starts")
    }

    func testHighlightIsClearedWhenItsRowIsDeletedAndMovedWhenRenamed() {
        let deleted = EngineHarness.run(Scenario(name: "delete", start: .reading(row: 108, offsetPt: 0), frames: 120)
            .at(2, .jump(.r(104), JumpSpec()))
            .at(70, .delete([.r(104)])))
        assertClean(deleted, "delete")
        XCTAssertEqual(commands(deleted, containing: "clear").map { $0.frame }, [70])
        let renamed = EngineHarness.run(Scenario(name: "rename", start: .reading(row: 108, offsetPt: 0), frames: 120)
            .at(2, .jump(.r(104), JumpSpec()))
            .at(70, .rename(.r(104), toKey: 66_104)))
        assertClean(renamed, "rename")
        XCTAssertEqual(commands(renamed, containing: "moved").map { $0.frame }, [70])
        XCTAssertTrue(commands(renamed, containing: "clear").allSatisfy { $0.text.contains("66104") })
    }

    func testC129OnlyIntentsWithARequestHighlight() {
        let run = EngineHarness.run(Scenario(name: "C129", start: .reading(row: 200, offsetPt: 0), frames: 200)
            .at(2, .jump(.r(195), JumpSpec(highlight: nil, source: .pip)))
            .at(60, .toNewest)
            .at(130, .keepInPlace(.r(299))))
        assertClean(run, "C129")
        XCTAssertTrue(run.result.highlightStarts.isEmpty)
    }

    func testC025GoDownPopsTheReturnStackJumpsBackWithHighlightThenGoesToTheNewest() {
        let run = EngineHarness.run(Scenario(name: "C25", start: .reading(row: 110, offsetPt: 0), frames: 220)
            .at(2, .jump(.r(104), JumpSpec(source: .reply(from: entry(112)))))
            .at(70, .goDown)
            .at(150, .goDown))
        assertClean(run, "C25")
        XCTAssertEqual(run.lastDecision(by: 69)?.goDown.returnStackDepth, 1)
        XCTAssertEqual(run.lastDecision(by: 75)?.goDown.returnStackDepth, 0)
        XCTAssertEqual(run.result.highlightStarts.map { $0.key }, [key(104), key(112)])
        XCTAssertEqual(run.result.mode(at: 219)?.kind, .pinned)
    }

    func testC040ScrollingPastTheReturnEntryPrunesIt() {
        let run = EngineHarness.run(Scenario(name: "C40", start: .reading(row: 110, offsetPt: 0), frames: 140)
            .at(2, .jump(.r(104), JumpSpec(source: .reply(from: entry(112)))))
            .at(70, .input(.wheel(lines: 30))))
        assertClean(run, "C40")
        XCTAssertEqual(run.lastDecision(by: 69)?.goDown.returnStackDepth, 1)
        XCTAssertEqual(run.lastDecision(by: 139)?.goDown.returnStackDepth, 0)
    }

    func testC096GoDownPredicateFollowsTheDistanceToTheNewestEdge() {
        let pinned = EngineHarness.run(Scenario(name: "C96 pinned", start: .pinned, frames: 10))
        XCTAssertEqual(pinned.lastDecision(by: 9)?.goDown.visible, false)
        let far = EngineHarness.run(Scenario(name: "C96 far", start: .reading(row: 200, offsetPt: 0), frames: 30))
        XCTAssertEqual(far.lastDecision(by: 29)?.goDown.visible, true)
        let near = EngineHarness.run(Scenario(name: "C96 near", start: .pinned, frames: 40).at(3, .input(.wheel(lines: -1))))
        assertClean(near, "C96 near")
        XCTAssertEqual(near.result.mode(at: 39)?.kind, .reading)
        XCTAssertEqual(near.lastDecision(by: 39)?.goDown.visible, false, "24 pt above the edge is under the 40 pt threshold")
    }

    func testC112HiddenArrivalsCountUpAndClearWhenPinned() {
        let run = EngineHarness.run(Scenario(name: "C112", start: .reading(row: 280, offsetPt: 0), frames: 140)
            .at(5, .incoming(heightPt: 60))
            .at(7, .incoming(heightPt: 60))
            .at(9, .incoming(heightPt: 60))
            .at(30, .toNewest))
        assertClean(run, "C112")
        XCTAssertEqual(run.lastDecision(by: 20)?.goDown.hiddenArrivals, 3)
        XCTAssertEqual(run.lastDecision(by: 139)?.goDown.hiddenArrivals, 0)
        XCTAssertEqual(run.result.mode(at: 139)?.kind, .pinned)
    }
}
