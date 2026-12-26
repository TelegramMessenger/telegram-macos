import Foundation
import LoomCore
import LoomUI
import XCTest
@testable import StudioCore

final class LoomDeveloperProjectsTests: XCTestCase {
    private var root: URL!
    private var metadata: FixtureMetadata!
    private var projects: LoomDeveloperProjects!

    private let manifest = Data(#"{"format":1,"id":"org.example.timer","name":"Timer","author":"Example","version":"1.2.0","minimumEngineVersion":"1.0.0","documents":{"main":"documents/main.loom"},"extensions":[],"permissions":[]}"#.utf8)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("studio-core-tests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        metadata = FixtureMetadata()
        projects = LoomDeveloperProjects(root: root.appendingPathComponent("developer"), metadata: metadata, trash: discard)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func reopen() -> LoomDeveloperProjects {
        LoomDeveloperProjects(root: projects.root, metadata: metadata, trash: discard)
    }

    private func discard(_ folder: URL) throws -> URL? {
        let target = root.appendingPathComponent("discarded-" + folder.lastPathComponent)
        try FileManager.default.moveItem(at: folder, to: target)
        return target
    }

    private func check(_ files: [String: Data], _ body: (String, String, @escaping LoomModuleResolver) throws -> Void = { _, _, _ in }) -> [LoomDeveloperDiagnostic] {
        LoomDeveloperProjects.checkDocuments(files, metadata: metadata, problems: { _ in [] }, check: body)
    }

    func testEveryTemplateBecomesAProject() throws {
        XCTAssertEqual(LoomDeveloperProjects.templates.first?.kind, "empty")
        for template in LoomDeveloperProjects.templates {
            let project = try projects.create(kind: template.kind, name: "My " + template.kind)
            XCTAssertTrue(project.pluginID.hasPrefix("dev.my-"), project.pluginID)
            let form = try projects.manifestForm(project.key)
            XCTAssertEqual(form.name, "My " + template.kind)
            XCTAssertEqual(form.object["author"] as? String, LoomDeveloperProjects.author)
            XCTAssertEqual(check(try projects.files(project.key)), [], template.kind)
        }
        XCTAssertEqual(projects.managedCount, LoomDeveloperProjects.templates.count)
        XCTAssertThrowsError(try projects.create(kind: "unknown", name: "X"))
    }

    func testCopyRenameDeleteAndRestore() throws {
        let project = try projects.create(kind: "empty", name: "Привет, мир")
        XCTAssertEqual(project.pluginID, "dev.privet-mir")
        let copy = try projects.duplicate(project.key)
        XCTAssertEqual(copy.name, "Привет, мир Copy")
        XCTAssertNotEqual(copy.pluginID, project.pluginID)
        XCTAssertEqual(try projects.rename(copy.key, to: " Renamed ").name, "Renamed")
        let trashed = try XCTUnwrap(projects.delete(copy.key))
        XCTAssertEqual(projects.list().map(\.key), [project.key])
        try projects.restore(trashed: trashed, to: copy.folder)
        XCTAssertEqual(projects.project(copy.key)?.name, "Renamed")
        XCTAssertThrowsError(try projects.restore(trashed: trashed, to: copy.folder))
    }

    func testTheManifestThatWasReadLastStaysInMemory() throws {
        let folders = try (0 ..< 200).map { index -> String in
            let folder = projects.projectsFolder.appendingPathComponent("timer-\(index)", isDirectory: true).standardizedFileURL
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try manifest.write(to: folder.appendingPathComponent("plugin.json"))
            return folder.path
        }
        for folder in folders { XCTAssertEqual(projects.project(folder)?.name, "Timer") }
        let decoded = metadata.decoded
        for _ in 0 ..< 3 { XCTAssertEqual(projects.project(folders[199])?.name, "Timer") }
        XCTAssertEqual(metadata.decoded, decoded)
    }

    func testFilesStayInsideTheProject() throws {
        let project = try projects.create(kind: "empty", name: "Files")
        for path in ["../escape.loom", "/etc/passwd", "documents/../plugin.json", "documents/.hidden.loom", "assets/tool.sh", "documents/main.loomb"] {
            XCTAssertThrowsError(try projects.write(project.key, path: path, text: ""), path)
        }
        XCTAssertThrowsError(try projects.write(project.key, path: "documents/main.loom", text: String(repeating: "a", count: DraftStore.maxFileBytes + 1)))
        XCTAssertThrowsError(try projects.removeFile(project.key, path: "plugin.json"))
        let page = try projects.addDocument(project.key, name: "Second \"page\"")
        XCTAssertEqual(page, "documents/second_page.loom")
        XCTAssertEqual(try projects.addDocument(project.key, name: "Second page"), "documents/second_page_2.loom")
        try projects.renameFile(project.key, from: page, to: "documents/home.loom")
        XCTAssertEqual(projects.paths(project.key), ["plugin.json", "documents/home.loom", "documents/main.loom", "documents/second_page_2.loom", "tests/main.test.loom"])
        let outside = root.appendingPathComponent("outside.loom")
        try Data("secret".utf8).write(to: outside)
        try projects.removeFile(project.key, path: "documents/home.loom")
        try FileManager.default.createSymbolicLink(at: project.folder.appendingPathComponent("documents/home.loom"), withDestinationURL: outside)
        XCTAssertThrowsError(try projects.read(project.key, path: "documents/home.loom"))
    }

    func testSnapshotsRestoreDeletedAndAddedFiles() throws {
        let project = try projects.create(kind: "empty", name: "Undo")
        let paths = ["documents/main.loom", "documents/new.loom"]
        let before = projects.snapshot(project.key, paths: paths)
        XCTAssertEqual(Set(before.keys), Set(paths))
        try projects.removeFile(project.key, path: paths[0])
        try projects.write(project.key, path: paths[1], text: "Screen {}")
        try projects.restore(project.key, snapshot: before)
        XCTAssertEqual(projects.snapshot(project.key, paths: paths), before)
        XCTAssertFalse(projects.paths(project.key).contains(paths[1]))
    }

    func testPackageFilesDropTestsAndFillTheManifest() throws {
        let snapshot = ["plugin.json": Data(#"{"id":"dev.x","name":"X"}"#.utf8), "documents/main.loom": Data("Text(1)".utf8), "tests/main.test.loom": Data()]
        let files = try LoomDeveloperProjects.packageFiles(snapshot, metadata: metadata)
        XCTAssertEqual(files.keys.sorted(), ["documents/main.loom", "plugin.json"])
        let manifest = try metadata.object(try XCTUnwrap(files["plugin.json"]))
        XCTAssertEqual(manifest["format"] as? Int, 1)
        XCTAssertEqual(manifest["version"] as? String, "1.0.0")
        XCTAssertEqual(manifest["author"] as? String, LoomDeveloperProjects.author)
    }

    func testDocumentChecksReportTheLastResolvedModule() throws {
        var files = try projects.files(projects.create(kind: "empty", name: "Modules").key)
        files["documents/nested/helper.loom"] = Data("helper source".utf8)
        files["assets/outside.loom"] = Data()
        let found = check(files) { _, path, resolve in
            let helper = try resolve("nested/helper.loom", path)
            XCTAssertEqual(helper.text, "helper source")
            _ = try resolve("../../assets/outside.loom", helper.id)
        }
        XCTAssertEqual(found, [LoomDeveloperDiagnostic(file: "documents/nested/helper.loom", line: 0, column: 0, message: "module ../../assets/outside.loom is not in documents/")])
        XCTAssertEqual(check([:]).map(\.message), ["plugin.json is missing"])
        files["documents/main.loom"] = nil
        XCTAssertEqual(check(files).map(\.file), ["documents/main.loom"])
        files["plugin.json"] = Data("[]".utf8)
        XCTAssertEqual(check(files).map(\.file), ["plugin.json"])
    }

    func testPendingManifestsAreFilledInLater() throws {
        let project = try projects.create(kind: "empty", name: "Later")
        metadata.isPending = true
        let opened = reopen()
        XCTAssertEqual(opened.project(project.key)?.name, project.folder.lastPathComponent)
        XCTAssertEqual(opened.project(project.key)?.pluginID, "")
        XCTAssertEqual(metadata.prepared.count, 1)
        let changed = expectation(description: "manifests changed")
        opened.manifestsChanged = { changed.fulfill() }
        let ready = expectation(description: "prepared")
        opened.afterPreparingManifests([project]) { ready.fulfill() }
        metadata.finish()
        wait(for: [changed, ready], timeout: 5)
        XCTAssertEqual(opened.project(project.key)?.name, "Later")
        XCTAssertEqual(metadata.prepared.count, 1)
    }

    func testToolAccessIsLimitedToTheGrantedFolder() throws {
        let project = try projects.create(kind: "empty", name: "Tool")
        XCTAssertEqual(projects.access(project.key), .full)
        try projects.requireToolConsent(project.key)
        XCTAssertEqual(projects.access(project.key), .user)
        var settings = projects.runSettings(project.key)
        settings.access = .app
        try projects.saveRunSettings(settings, for: project.key)
        XCTAssertEqual(reopen().access(project.key), .user)
        try projects.changeToolFile(project.key, path: "documents/main.loom", bytes: Data("Text(\"x\")".utf8))
        XCTAssertEqual(try projects.toolFile(project.key, path: "documents/main.loom"), Data("Text(\"x\")".utf8))
        var changes = 0
        for (path, bytes) in [("../plugin.json", Data()), ("plugin.json", nil), ("tests/missing.test.loom", nil), ("documents/main.loom", Data(count: 1 << 20))] as [(String, Data?)] {
            XCTAssertThrowsError(try projects.changeToolFile(project.key, path: path, bytes: bytes) { changes += 1 }, path)
        }
        XCTAssertEqual(changes, 0)
        try projects.returnToManual(project.key)
        XCTAssertFalse(projects.runSettings(project.key).toolManaged)
    }

    func testProtectedRootsAndUnreadableSettings() throws {
        for folder in [try XCTUnwrap(root), projects.root, projects.projectsFolder, URL(fileURLWithPath: "/"), FileManager.default.homeDirectoryForCurrentUser, root.appendingPathComponent("missing")] {
            XCTAssertThrowsError(try projects.toolFolder(folder), folder.path)
        }
        #if os(Windows)
        let drive = String(root.path.prefix(3))
        XCTAssertTrue(drive.hasSuffix(":/"), drive)
        for path in [drive, projects.projectsFolder.path.uppercased(), FileManager.default.homeDirectoryForCurrentUser.path.uppercased()] {
            XCTAssertThrowsError(try projects.toolFolder(URL(fileURLWithPath: path, isDirectory: true)), path)
        }
        #endif
        let project = try projects.create(kind: "empty", name: "Manual")
        let damaged = Data("unreadable".utf8)
        let settings = projects.root.appendingPathComponent("run-settings.json")
        try damaged.write(to: settings)
        XCTAssertThrowsError(try projects.saveRunSettings(projects.runSettings(project.key), for: project.key))
        XCTAssertThrowsError(try projects.requireToolConsent(project.key))
        XCTAssertEqual(try Data(contentsOf: settings), damaged)
        XCTAssertEqual(projects.access(project.key), .user)
    }

    func testDuplicatingTestAndMockFilesKeepsTheirSuffix() throws {
        let project = try projects.create(kind: "empty", name: "Copies")
        try projects.write(project.key, path: "tests/main.mock.json", text: "{}")
        XCTAssertEqual(try projects.duplicateFile(project.key, path: "tests/main.test.loom"), "tests/main_copy.test.loom")
        XCTAssertEqual(try projects.duplicateFile(project.key, path: "tests/main.test.loom"), "tests/main_copy2.test.loom")
        XCTAssertEqual(try projects.duplicateFile(project.key, path: "tests/main.mock.json"), "tests/main_copy.mock.json")
    }

    func testToolLinksReuseDirectoryIdentityAndKeepProjectRootsSeparate() throws {
        let parent = try projects.create(kind: "empty", name: "Parent")
        let alternate = parent.folder.deletingLastPathComponent().appendingPathComponent("PARENT")
        if FileManager.default.fileExists(atPath: alternate.path) {
            XCTAssertEqual(try projects.link(alternate, forTool: true).key, parent.key)
        }
        let nested = parent.folder.appendingPathComponent("documents/sample")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: nested.appendingPathComponent("plugin.json"))
        XCTAssertThrowsError(try projects.link(nested, forTool: true))
        XCTAssertEqual(projects.toolProjects { _ in true }.map(\.key), [parent.key])
        XCTAssertEqual(projects.toolProject(parent.key)?.key, parent.key)
        let second = try projects.link(nested)
        XCTAssertTrue(projects.toolProjects { _ in true }.isEmpty)
        XCTAssertNil(projects.toolProject(parent.key))
        XCTAssertNil(projects.toolProject(second.key))
        try projects.delete(second.key)
        XCTAssertEqual(projects.toolProjects { _ in true }.map(\.key), [parent.key])
    }

    func testLinkedRootIsPinnedAcrossReopenAndLegacyAliasesKeepTheirSettings() throws {
        let a = root.appendingPathComponent("a", isDirectory: true)
        let b = root.appendingPathComponent("b", isDirectory: true)
        for folder in [a, b] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: folder.appendingPathComponent("plugin.json"))
        }
        let alias = root.appendingPathComponent("alias", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: a)
        let selected = try projects.link(alias, forTool: true)
        XCTAssertEqual(selected.folder.path, a.standardizedFileURL.path)
        try JSONEncoder().encode([alias.path]).write(to: projects.root.appendingPathComponent("linked.json"))
        var settings = projects.runSettings(alias.path)
        settings.access = .user
        settings.denied = ["messages.read"]
        try projects.saveRunSettings(settings, for: alias.path)
        try projects.markEditedCopy(alias.path, pluginID: "dev.edited")
        let reopened = reopen()
        XCTAssertNil(reopened.registrationError)
        XCTAssertEqual(reopened.list().map(\.key), [selected.key])
        XCTAssertEqual(reopened.runSettings(selected.key).denied, ["messages.read"])
        XCTAssertEqual(reopened.runSettings(selected.key).access, .user)
        XCTAssertEqual(reopened.editedCopyID(selected.key), "dev.edited")
        try FileManager.default.removeItem(at: alias)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: b)
        XCTAssertEqual(reopen().list().map(\.key), [selected.key])
    }

    func testTheCopyKeepsThePluginIdAndTheOriginalBytes() throws {
        let source = Data("Text(\"Timer\")\n".utf8)
        let project = try projects.createEditedCopy(named: "Timer", files: ["plugin.json": manifest, "documents/main.loom": source])
        XCTAssertEqual(project.pluginID, "org.example.timer")
        XCTAssertEqual(project.name, "Timer")
        XCTAssertEqual(project.folder.lastPathComponent, "timer-edited")
        XCTAssertEqual(try projects.files(project.key), ["plugin.json": manifest, "documents/main.loom": source])
        let second = try projects.createEditedCopy(named: "Timer", files: ["plugin.json": manifest])
        XCTAssertEqual(second.folder.lastPathComponent, "timer-edited-2")
    }

    func testFilesLoomDeveloperCanNotEditFailClosed() throws {
        XCTAssertThrowsError(try projects.createEditedCopy(named: "Timer", files: ["plugin.json": manifest, "assets/alarm.mp3": Data([1])])) {
            XCTAssertTrue("\($0)".contains("assets/alarm.mp3"), "\($0)")
        }
        XCTAssertThrowsError(try projects.createEditedCopy(named: "Timer", files: ["documents/main.loom": Data()]))
        XCTAssertTrue(projects.list().isEmpty)
    }

    func testEditedCopySettingsRefuseSymlinks() throws {
        let outside = root.appendingPathComponent("outside.json")
        try Data("keep".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(at: projects.root.appendingPathComponent("edited-copies.json"), withDestinationURL: outside)
        XCTAssertThrowsError(try projects.markEditedCopy(root.appendingPathComponent("copy").path, pluginID: "org.example.timer"))
        XCTAssertEqual(try Data(contentsOf: outside), Data("keep".utf8))
    }
}
