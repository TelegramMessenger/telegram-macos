import Foundation
import LoomPlugins
import XCTest
@testable import AssistantStudio

final class LoomDeveloperHistoryTests: StudioTestCase {
    var projects: LoomDeveloperProjects!
    var runner: LoomDeveloperRunner!
    var history: LoomDeveloperHistory!
    var applied: [String] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        projects = studioTestProjects(root: root.appendingPathComponent("developer"), trashIn: root.appendingPathComponent("trash"))
        runner = LoomDeveloperRunner(projects: projects, compile: LoomPluginPackage.compileInProcess)
        history = LoomDeveloperHistory(projects: projects, runner: runner)
        history.onApplied = { [weak self] step in self?.applied.append((step.isUndo ? "undo " : "redo ") + step.title) }
    }

    private func entries(_ key: String) throws -> [String] {
        try StudioManifestForm(json: projects.read(key, path: "plugin.json")).entries.compactMap { $0["id"] as? String }
    }

    func testManifestFilesAndAccessUndoRedo() throws {
        let project = try projects.create(kind: "panel", name: "Entries")
        try history.files("Remove menu", key: project.key, paths: ["plugin.json"]) {
            var form = try StudioManifestForm(json: projects.read(project.key, path: "plugin.json"))
            form.removeEntry("menu")
            try projects.write(project.key, path: "plugin.json", text: form.json)
        }
        XCTAssertEqual(try entries(project.key), ["panel"])
        history.undo(); XCTAssertEqual(try entries(project.key), ["panel", "menu"])
        history.undoManager.redo(); XCTAssertEqual(try entries(project.key), ["panel"])
        XCTAssertEqual(applied, ["undo Remove menu", "redo Remove menu"])

        let added = try history.files("New page.loom", key: project.key, paths: ["documents/page.loom"]) { try projects.addDocument(project.key, name: "page") }
        try projects.write(project.key, path: added, text: "Screen { Text(\"row\") }")
        try history.files("Rename", key: project.key, paths: [added, "documents/home.loom"]) { try projects.renameFile(project.key, from: added, to: "documents/home.loom") }
        history.undo(); XCTAssertTrue(projects.paths(project.key).contains(added))
        let copy = try history.files("Dup", key: project.key, paths: ["documents/page_copy.loom"]) { try projects.duplicateFile(project.key, path: added) }
        history.undo(); XCTAssertFalse(projects.paths(project.key).contains(copy))
        try history.files("Delete", key: project.key, paths: [added]) { try projects.removeFile(project.key, path: added) }
        XCTAssertFalse(projects.paths(project.key).contains(added))
        history.undo(); XCTAssertEqual(try projects.read(project.key, path: added), "Screen { Text(\"row\") }")

        history.settings("Access: User", key: project.key) { runner.setAccess(.user, for: project.key) }
        history.settings("Deny chats", key: project.key) { runner.setGrant("chats.read", allowed: false, for: project.key) }
        history.undo(); XCTAssertEqual(runner.deniedGrants(project.key), [])
        history.undo(); XCTAssertEqual(runner.access(project.key), .full)
        history.undoManager.redo(); XCTAssertEqual(runner.access(project.key), .user)
    }

    func testAssistantEditAndDeletedProjectUndo() throws {
        let project = try projects.create(kind: "empty", name: "Assistant")
        let original = try projects.read(project.key, path: "documents/main.loom")
        let done = expectation(description: "write")
        studio.link(project: project.pluginID, folder: project.folder, run: {}) { [history] written, before, after in
            history!.recordFiles("Assistant changed " + written.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "), key: project.key,
                                 before: Dictionary(uniqueKeysWithValues: written.map { ($0, Optional(before[$0])) }).mapValues { $0 ?? nil },
                                 after: Dictionary(uniqueKeysWithValues: written.map { ($0, Optional(after[$0])) }).mapValues { $0 ?? nil })
        }
        studio.call("addon_write", ["id": project.pluginID, "files": ["documents/main.loom": "Screen { Text(\"agent\") }"]]) { reply in
            XCTAssertEqual(reply["ok"] as? Bool, true)
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(history.undoManager.undoActionName, "Assistant changed main.loom")
        history.undo(); XCTAssertEqual(try projects.read(project.key, path: "documents/main.loom"), original)
        history.undoManager.redo(); XCTAssertEqual(try projects.read(project.key, path: "documents/main.loom"), "Screen { Text(\"agent\") }")

        try history.deleteProject("Delete Assistant", key: project.key)
        XCTAssertNil(projects.project(project.key))
        history.undo(); XCTAssertEqual(projects.project(project.key)?.name, "Assistant")
        try FileManager.default.removeItem(at: project.folder)
    }
}
