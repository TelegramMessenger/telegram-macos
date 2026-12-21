import XCTest
import ChatHistoryPosition

final class HighlightAndStackTests: XCTestCase {
    private func commands(_ run: EngineRun, containing text: String) -> [(frame: Int, text: String)] {
        run.decisions.flatMap { d in d.decision.highlights.map { String(describing: $0) }.filter { $0.contains(text) }.map { (d.frame, $0) } }
    }

    func testHighlightLifecycleSupersessionDeleteRenameAndOptOut() {
        let c119 = EngineHarness.runChecked(Scenario(name: "C119", start: .reading(row: 108, offsetPt: 0), frames: 200)
            .at(2, .jump(.r(104), JumpSpec())).at(60, .grow(.r(104), byPt: 30, at: .end, byUser: false)))
        let landing = c119.result.landingFrame(of: 0)!
        XCTAssertEqual(c119.result.highlightStarts.map(\.frame), [landing])
        let clears = commands(c119, containing: "clear")
        XCTAssertEqual(clears.count, 1)
        XCTAssertEqual(Double(clears[0].frame - landing) / 120, 1.0, accuracy: 2.0 / 120)
        XCTAssertTrue(c119.decisions.filter { $0.frame == 60 }.allSatisfy { $0.decision.highlights.isEmpty })

        let c122 = EngineHarness.runChecked(Scenario(name: "C122", start: .reading(row: 108, offsetPt: 0), frames: 200)
            .at(2, .jump(.r(104), JumpSpec())).at(60, .jump(.r(110), JumpSpec())))
        XCTAssertEqual(commands(c122, containing: "fadeOut").map(\.frame), [60])
        XCTAssertEqual(c122.result.highlightStarts.count, 2)

        let c123 = EngineHarness.runChecked(Scenario(name: "C123", start: .reading(row: 108, offsetPt: 0), frames: 200)
            .at(2, .jump(.r(104), JumpSpec())).at(60, .jump(.r(104), JumpSpec(skipsWhenFullyVisible: true))))
        XCTAssertEqual(c123.result.highlightStarts.count, 2)
        XCTAssertEqual(commands(c123, containing: "clear").filter { $0.frame == 60 }.count, 1)

        let deleted = EngineHarness.runChecked(Scenario(name: "delete", start: .reading(row: 108, offsetPt: 0), frames: 120)
            .at(2, .jump(.r(104), JumpSpec())).at(70, .delete([.r(104)])))
        XCTAssertEqual(commands(deleted, containing: "clear").map(\.frame), [70])

        let renamed = EngineHarness.runChecked(Scenario(name: "rename", start: .reading(row: 108, offsetPt: 0), frames: 120)
            .at(2, .jump(.r(104), JumpSpec())).at(70, .rename(.r(104), toKey: 66_104)))
        XCTAssertEqual(commands(renamed, containing: "moved").map(\.frame), [70])
        XCTAssertTrue(commands(renamed, containing: "clear").allSatisfy { $0.text.contains("66104") })

        let c129 = EngineHarness.runChecked(Scenario(name: "C129", start: .reading(row: 200, offsetPt: 0), frames: 200)
            .at(2, .jump(.r(195), JumpSpec(highlight: nil))).at(60, .toNewest).at(130, .keepInPlace(.r(299))))
        XCTAssertTrue(c129.result.highlightStarts.isEmpty)
    }
}
