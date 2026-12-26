import Foundation
import LoomPlugins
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

    func testBuildLedgerStagesBinarySnapshotsAndRefusesLinkedOrOversizedIndexes() throws {
        let id = "assistant.staged"
        ok(agent.perform("addon_new", ["kind": "widget", "name": "Staged", "id": id]))
        let (package, stamped) = try studio.package(id, files: try studio.drafts.files(id))
        try studio.ledger.stage(package, summary: "Staged", files: stamped)
        let snapshotURL = studio.ledger.root.appendingPathComponent(id).appendingPathComponent("1.0.0.plist")
        XCTAssertTrue(try Data(contentsOf: snapshotURL).prefix(8).elementsEqual("bplist00".utf8))
        XCTAssertEqual(studio.ledger.snapshot(id, version: "1.0.0"), stamped)
        let linked = root.appendingPathComponent("linked-ledger", isDirectory: true)
        try FileManager.default.createDirectory(at: linked, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linked.appendingPathComponent("index.json"), withDestinationURL: studio.ledger.root.appendingPathComponent("index.json"))
        XCTAssertNil(try BuildLedger.read(linked).pending)
        let oversized = root.appendingPathComponent("oversized-ledger", isDirectory: true)
        try FileManager.default.createDirectory(at: oversized, withIntermediateDirectories: true)
        try Data(count: 4 * 1024 * 1024 + 1).write(to: oversized.appendingPathComponent("index.json"))
        XCTAssertTrue(try BuildLedger.read(oversized).items.isEmpty)
    }
}
