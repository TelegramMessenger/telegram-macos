import XCTest
@testable import HarnessCore

final class PlanModeTests: XCTestCase {
    func testPlanCommandCarriesItsTask() {
        XCTAssertEqual(PlanMode.task("/plan clean up my downloads"), "clean up my downloads")
        XCTAssertEqual(PlanMode.task("  /PLAN   move the VM\nto the SSD "), "move the VM\nto the SSD")
        XCTAssertNil(PlanMode.task("/plan"))
        XCTAssertNil(PlanMode.task("/plan   "))
        XCTAssertNil(PlanMode.task("/planner draw a chart"))
        XCTAssertNil(PlanMode.task("plan my week"))
    }

    func testPlanPromptAsksForTheParseableFormatBeforeTheTask() {
        let prompt = PlanMode.prompt("book a table")
        XCTAssertTrue(prompt.hasPrefix("[Plan mode"))
        XCTAssertTrue(prompt.hasSuffix("\n\nbook a table"))
        XCTAssertTrue(prompt.contains("```plan\nTitle: <short title>\n1. <first step>"))
        XCTAssertTrue(prompt.contains("Run Plan"))
    }

    func testPlanIsSuggestedWithTheOtherCommands() {
        let suggested = ClientServer.suggestedCommands
        XCTAssertEqual(suggested.filter { $0.command == "plan" }.count, 1)
        XCTAssertEqual(suggested.first { $0.command == "plan" }?.description, "Plan first, run after you approve")
        XCTAssertNil(ClientServer.commands.first { $0.names.contains("plan") })
    }
}
