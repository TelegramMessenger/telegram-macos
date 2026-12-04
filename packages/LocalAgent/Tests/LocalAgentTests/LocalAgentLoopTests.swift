import XCTest
@testable import LocalAgent

final class LocalAgentLoopTests: LocalAgentTestCase {
    func testALoopFromTeleharnessBecomesItsCardData() throws {
        let loop = try XCTUnwrap(LocalAgentLoop(["id": 3, "title": "check the deploy", "pace": "fixed", "pace_text": "every 5 min", "next": 1_800_000_300, "runs": 4, "quiet": 2, "running": false, "reason": ""]))
        XCTAssertEqual(loop, LocalAgentLoop(id: 3, title: "check the deploy", paceText: "every 5 min", selfPaced: false, next: 1_800_000_300, runs: 4, quiet: 2, running: false, reason: nil))
        XCTAssertNil(LocalAgentLoop(["title": "no id"]))
        let data = loop.cardData
        XCTAssertEqual(data["pace"] as? String, "every 5 min")
        XCTAssertEqual(data["ended"] as? Bool, false)
        XCTAssertEqual(LocalAgentLoop.pinnedTitle(data), "🔁 every 5 min · check the deploy")
        let ended = LocalAgentLoop.endedData(data, id: 3)
        XCTAssertEqual(ended["ended"] as? Bool, true)
        XCTAssertEqual(ended["runs"] as? Int, 4, "an ended card keeps what it last showed")
        XCTAssertEqual(LocalAgentLoop.endedData(nil, id: 7)["id"] as? Int, 7)
        let paced = try XCTUnwrap(LocalAgentLoop(["id": 1, "pace": "self_paced", "pace_text": "self-paced", "reason": "build has 4 min left"]))
        XCTAssertTrue(paced.selfPaced)
        XCTAssertEqual(paced.reason, "build has 4 min left")
    }
}
