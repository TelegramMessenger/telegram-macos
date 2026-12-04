import XCTest
import InputDataUI
import LoomCore
@testable import AIAssistantUI

final class AIAssistantLoomScreensTests: XCTestCase {
    private let screenIds = [
        "ai.connect",
        "ai.shortcut.library",
        "ai.floating.bubble",
        "ai.floating.panel",
        "ai.agent.basic",
        "ai.agent.new",
        "ai.group.create",
        "ai.task",
        "ai.agent.instructions",
        "ai.access",
        "ai.name",
        "ai.automation",
        "ai.access.agent",
        "ai.shortcut.edit",
        "ai.shortcut.input",
        "ai.agent.edit",
        "ai.chat.profile",
        "ai.group.profile",
        "ai.settings",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        super.tearDown()
    }

    func testRegisterPopulatesAIAssistantScreensWithBundledDocuments() throws {
        AIAssistantLoomScreens.register()
        let accountRequired: Set<String> = [
            "ai.agent.edit",
            "ai.chat.profile",
            "ai.group.profile",
            "ai.settings",
        ]
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            if accountRequired.contains(id) {
                XCTAssertTrue(entry.requiresAccount, id)
                XCTAssertNotNil(entry.makeConfiguration, id)
            }
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }
}
