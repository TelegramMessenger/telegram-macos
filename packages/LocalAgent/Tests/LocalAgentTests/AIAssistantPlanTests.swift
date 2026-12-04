import XCTest
@testable import LocalAgent

final class AIAssistantPlanTests: LocalAgentTestCase {
    func testParsesTheFencedPlanWithItsNote() {
        let reply = """
        I checked the folder first.

        ```plan
        Title: Clean up Downloads
        1. List files older than 30 days
        2) Group them by type
           and size
        3. Move installers to the Trash
        ```

        Should I keep the PDFs?
        """
        let plan = AIAssistantPlan.parse(reply)
        XCTAssertEqual(plan?.title, "Clean up Downloads")
        XCTAssertEqual(plan?.steps, ["List files older than 30 days", "Group them by type and size", "Move installers to the Trash"])
        XCTAssertEqual(plan?.note, "I checked the folder first.\n\nShould I keep the PDFs?")
        XCTAssertEqual(plan?.text, "Clean up Downloads\n1. List files older than 30 days\n2. Group them by type and size\n3. Move installers to the Trash")
    }

    func testAcceptsAHeadingTitleBulletsAndAnUnclosedFence() {
        let plan = AIAssistantPlan.parse("```PLAN\n# Book dinner\n- Find a table for two\n- Confirm with Anna")
        XCTAssertEqual(plan?.title, "Book dinner")
        XCTAssertEqual(plan?.steps, ["Find a table for two", "Confirm with Anna"])
        XCTAssertEqual(plan?.note, "")
    }

    func testFallsBackToPlainTextWithoutAPlanBlock() {
        XCTAssertNil(AIAssistantPlan.parse("1. Do this\n2. Then that"))
        XCTAssertNil(AIAssistantPlan.parse("```plan\nTitle: Nothing to do\n```"))
        XCTAssertEqual(AIAssistantPlan.parse("```plan\n1. Only a step\n```")?.title, AIAssistantPlan.defaultTitle)
    }

    func testLimitsStepsAndTheirLength() {
        let steps = (1 ... 40).map { "\($0). " + String(repeating: "x", count: 400) }.joined(separator: "\n")
        let plan = AIAssistantPlan.parse("```plan\n" + steps + "\n```")
        XCTAssertEqual(plan?.steps.count, AIAssistantPlan.maxSteps)
        XCTAssertEqual(plan?.steps.first?.count, AIAssistantPlan.maxStepLength)
    }

    func testRunPromptCarriesTheApprovedPlan() {
        let plan = AIAssistantPlan(title: "Tidy", steps: ["One", "Two"])
        XCTAssertTrue(plan.runPrompt.hasPrefix("[The user approved this plan."))
        XCTAssertTrue(plan.runPrompt.hasSuffix("\n\nTidy\n1. One\n2. Two"))
        XCTAssertTrue(AIAssistantPlan.editText(plan).contains("Tidy\n1. One\n2. Two"))
    }

    func testPlanCommand() {
        XCTAssertEqual(AIAssistantPlan.command("/plan clean up my downloads").task, "clean up my downloads")
        XCTAssertTrue(AIAssistantPlan.command("/plan clean up").matched)
        XCTAssertEqual(AIAssistantPlan.command("  /Plan  ").task, "")
        XCTAssertTrue(AIAssistantPlan.command("/plan").matched)
        XCTAssertFalse(AIAssistantPlan.command("/planner week").matched)
        XCTAssertFalse(AIAssistantPlan.command("plan my week").matched)
        XCTAssertEqual(AIAssistantPlan.command("/plan\nmove the VM").task, "move the VM")
    }

    func testPlanningRefusesChangingActionsOnlyInThePlanningChat() {
        let chat = "plan-test-\(UUID().uuidString)"
        XCTAssertNil(AIAssistantPlanning.refusal(action: "send_message", chat: chat))
        AIAssistantPlanning.begin(chat)
        AIAssistantPlanning.begin(chat)
        XCTAssertEqual(AIAssistantPlanning.refusal(action: "send_message", chat: chat), .failed(AIAssistantPlanning.refusal))
        XCTAssertEqual(AIAssistantPlanning.refusal(action: "forward_messages", chat: chat), .failed(AIAssistantPlanning.refusal))
        XCTAssertNil(AIAssistantPlanning.refusal(action: "read_messages", chat: chat))
        XCTAssertNil(AIAssistantPlanning.refusal(action: "send_message", chat: "other-chat"))
        XCTAssertNil(AIAssistantPlanning.refusal(action: "send_message", chat: nil))
        AIAssistantPlanning.end(chat)
        XCTAssertNotNil(AIAssistantPlanning.refusal(action: "send_message", chat: chat))
        AIAssistantPlanning.end(chat)
        XCTAssertNil(AIAssistantPlanning.refusal(action: "send_message", chat: chat))
    }

    func testEveryWriteActionIsRefusedWhilePlanning() {
        for tool in LocalAgentCatalog.tools where LocalAgentPermissions.isWrite(tool.name) || LocalAgentActionDispatcher.postingActions[tool.name] != nil {
            XCTAssertTrue(AIAssistantPlanning.changesState(tool.name), tool.name)
        }
        XCTAssertTrue(AIAssistantPlanning.changesState("delete_messages"))
        XCTAssertTrue(AIAssistantPlanning.changesState("edit_message"))
        XCTAssertFalse(AIAssistantPlanning.changesState("search_messages"))
    }
}
