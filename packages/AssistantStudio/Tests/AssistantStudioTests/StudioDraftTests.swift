import Foundation
import XCTest
@testable import AssistantStudio

final class StudioDraftTests: StudioTestCase {
    func testManifestFormValidatesLikeTheInstaller() throws {
        var form = try StudioManifestForm(json: #"{"id": "assistant.x", "name": "X", "version": "1.0.0", "documents": {"main": "documents/main.loom"}, "permissions": [], "extensions": [{"id": "panel", "point": "floatingPanel", "document": "main", "title": "X"}]}"#)
        XCTAssertEqual(form.problems, [])
        form.addEntry(point: "newMessage", title: "")
        XCTAssertTrue(form.permissions.contains { $0.id == "messages.read" })
        XCTAssertTrue(form.problems.contains("Give messages.read a reason; the consent sheet shows it to the user"))
        form.setReason("Watch for mentions", for: "messages.read")
        XCTAssertEqual(form.problems, [])
        form.version = "1.0"
        XCTAssertFalse(form.problems.isEmpty)
    }

    func testADraftStaysAsItIsWhenItsHistoryCannotBeWritten() throws {
        let id = "assistant.unread"
        ok(agent.perform("addon_new", ["kind": "panel", "name": "Unread", "id": id]))
        let before = try studio.drafts.files(id)
        try FileManager.default.removeItem(at: studio.edits.root)
        try Data().write(to: studio.edits.root)
        XCTAssertEqual(agent.perform("addon_write", ["id": id, "files": ["documents/main.loom": "Text(\"changed\")"]])["ok"] as? Bool, false)
        XCTAssertEqual(try studio.drafts.files(id), before)
    }
}
