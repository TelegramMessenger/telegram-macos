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
        projects = LoomDeveloperProjects(root: root.appendingPathComponent("developer"))
        runner = LoomDeveloperRunner(projects: projects, compile: LoomPluginPackage.compileInProcess)
        history = LoomDeveloperHistory(projects: projects, runner: runner)
        history.onApplied = { [weak self] step in self?.applied.append((step.isUndo ? "undo " : "redo ") + step.title) }
    }

    private func entries(_ key: String) throws -> [String] {
        try StudioManifestForm(json: projects.read(key, path: "plugin.json")).entries.compactMap { $0["id"] as? String }
    }

    func testRemovingAnEntryUndoesAndRedoes() throws {
        let project = try projects.create(kind: "panel", name: "Entries")
        XCTAssertEqual(try entries(project.key), ["panel", "menu"])
        try history.files("Remove menu", key: project.key, paths: ["plugin.json"]) {
            var form = try StudioManifestForm(json: projects.read(project.key, path: "plugin.json"))
            form.removeEntry("menu")
            try projects.write(project.key, path: "plugin.json", text: form.json)
        }
        XCTAssertEqual(try entries(project.key), ["panel"])
        XCTAssertEqual(history.undoTitle, "Remove menu")
        history.undo()
        XCTAssertEqual(try entries(project.key), ["panel", "menu"])
        XCTAssertTrue(history.canRedo)
        history.redo()
        XCTAssertEqual(try entries(project.key), ["panel"])
        history.undo()
        XCTAssertEqual(try entries(project.key), ["panel", "menu"])
        XCTAssertEqual(applied, ["undo Remove menu", "redo Remove menu", "undo Remove menu"])
    }

    func testADeletedFileComesBackWithItsContents() throws {
        let project = try projects.create(kind: "empty", name: "Files")
        let path = try projects.addDocument(project.key, name: "row")
        try projects.write(project.key, path: path, text: "Screen { Text(\"row\") }")
        try history.files("Delete row.loom", key: project.key, paths: [path]) { try projects.removeFile(project.key, path: path) }
        XCTAssertFalse(projects.paths(project.key).contains(path))
        history.undo()
        XCTAssertEqual(try projects.read(project.key, path: path), "Screen { Text(\"row\") }")
        history.redo()
        XCTAssertFalse(projects.paths(project.key).contains(path))
    }

    func testNewRenamedAndDuplicatedFilesUndo() throws {
        let project = try projects.create(kind: "empty", name: "Rename")
        let added = try history.files("New page.loom", key: project.key, paths: ["documents/page.loom"]) { try projects.addDocument(project.key, name: "page") }
        XCTAssertEqual(added, "documents/page.loom")
        try history.files("Rename page.loom", key: project.key, paths: [added, "documents/home.loom"]) {
            try projects.renameFile(project.key, from: added, to: "documents/home.loom")
        }
        XCTAssertTrue(projects.paths(project.key).contains("documents/home.loom"))
        history.undo()
        XCTAssertTrue(projects.paths(project.key).contains(added))
        XCTAssertFalse(projects.paths(project.key).contains("documents/home.loom"))
        history.undo()
        XCTAssertFalse(projects.paths(project.key).contains(added))
        history.redo()
        let copy = try history.files("Duplicate page.loom", key: project.key, paths: ["documents/page_copy.loom"]) { try projects.duplicateFile(project.key, path: added) }
        XCTAssertEqual(copy, "documents/page_copy.loom")
        history.undo()
        XCTAssertFalse(projects.paths(project.key).contains(copy))
    }

    func testAccessAndPermissionChangesUndo() throws {
        let project = try projects.create(kind: "panel", name: "Access")
        history.settings("Access: User", key: project.key) { runner.setAccess(.user, for: project.key) }
        history.settings("Turn off chats.read", key: project.key) { runner.setGrant("chats.read", allowed: false, for: project.key) }
        XCTAssertEqual(runner.access(project.key), .user)
        XCTAssertEqual(runner.deniedGrants(project.key), ["chats.read"])
        history.undo()
        XCTAssertEqual(runner.deniedGrants(project.key), [])
        history.undo()
        XCTAssertEqual(runner.access(project.key), .full)
        history.redo()
        XCTAssertEqual(runner.access(project.key), .user)
    }

    func testAnAssistantEditIsOneUndoStep() throws {
        let project = try projects.create(kind: "empty", name: "Assistant")
        let original = try projects.read(project.key, path: "documents/main.loom")
        let done = expectation(description: "write")
        studio.link(project: project.pluginID, folder: project.folder, run: {}) { [history, projects] written, before, after in
            history!.recordFiles("Assistant changed " + written.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "), key: project.key,
                                 before: Dictionary(uniqueKeysWithValues: written.map { ($0, Optional(before[$0])) }).mapValues { $0 ?? nil },
                                 after: Dictionary(uniqueKeysWithValues: written.map { ($0, Optional(after[$0])) }).mapValues { $0 ?? nil })
            XCTAssertNotNil(projects)
        }
        studio.call("addon_write", ["id": project.pluginID, "files": ["documents/main.loom": "Screen { Text(\"agent\") }"]]) { reply in
            XCTAssertEqual(reply["ok"] as? Bool, true, "\(reply)")
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(try projects.read(project.key, path: "documents/main.loom"), "Screen { Text(\"agent\") }")
        XCTAssertEqual(history.undoTitle, "Assistant changed main.loom")
        history.undo()
        XCTAssertEqual(try projects.read(project.key, path: "documents/main.loom"), original)
        history.redo()
        XCTAssertEqual(try projects.read(project.key, path: "documents/main.loom"), "Screen { Text(\"agent\") }")
    }

    func testADeletedProjectComesBackFromTheTrash() throws {
        let project = try projects.create(kind: "empty", name: "Trash Me")
        try history.deleteProject("Delete Trash Me", key: project.key)
        XCTAssertNil(projects.project(project.key))
        history.undo()
        XCTAssertEqual(projects.project(project.key)?.name, "Trash Me")
        history.redo()
        XCTAssertNil(projects.project(project.key))
        history.undo()
        XCTAssertNotNil(projects.project(project.key))
        try FileManager.default.removeItem(at: project.folder)
    }
}
