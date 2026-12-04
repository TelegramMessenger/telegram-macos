import Foundation
import LoomAssetServer
import LoomUI
@_spi(LoomPluginTools) import LoomPlugins
import XCTest
@testable import AssistantStudio

final class DeveloperManifestPreparationTests: XCTestCase {
    private final class Requests {
        private let lock = NSLock()
        private var value = 0

        func next() -> Int {
            lock.lock()
            defer { lock.unlock() }
            value += 1
            return value
        }

        var count: Int {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    override func tearDown() {
        LoomPluginMetadata.installService(nil)
        super.tearDown()
    }

    func testDirectLookupAndFullWorkspaceWhileMetadataIsPending() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let projects = LoomDeveloperProjects(root: root)
        var folders: [URL] = []
        func bytes(_ index: Int) -> Data { Data(#"{"name":"Display \#(index)","id":"dev.p\#(index)"}"#.utf8) }
        for index in 0..<160 {
            let parent = index < 128 ? projects.projectsFolder : root.appendingPathComponent("links")
            let folder = parent.appendingPathComponent("p\(index)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try bytes(index).write(to: folder.appendingPathComponent("plugin.json"))
            folders.append(folder)
        }
        try JSONEncoder().encode(folders.suffix(32).map(\.path)).write(to: root.appendingPathComponent("linked.json"))
        let requests = Requests()
        let started = expectation(description: "first manifest requested")
        let release = DispatchSemaphore(value: 0)
        LoomPluginMetadata.installService { data in
            XCTAssertFalse(Thread.isMainThread)
            if requests.next() == 1 {
                started.fulfill()
                XCTAssertEqual(release.wait(timeout: .now() + 5), .success)
            }
            return try LoomAssetJSONParser.parse(data, limits: .pluginMetadata, requiresRecord: true, uniqueKeys: true)
        }
        let key = folders[159].standardizedFileURL.path
        XCTAssertEqual(projects.project(key)?.name, "p159")
        wait(for: [started], timeout: 2)
        let first = expectation(description: "direct lookup ready")
        projects.manifestsChanged = { first.fulfill() }
        release.signal()
        wait(for: [first], timeout: 2)
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(projects.project(key)?.pluginID, "dev.p159")

        let complete = expectation(description: "all summaries ready")
        projects.manifestsChanged = {
            if projects.list().allSatisfy({ !$0.pluginID.isEmpty }) {
                projects.manifestsChanged = nil
                complete.fulfill()
            }
        }
        XCTAssertEqual(projects.list().count, 160)
        wait(for: [complete], timeout: 10)
        XCTAssertEqual(projects.list().count, 160)
        XCTAssertEqual(requests.count, 160)
        let file = folders[159].appendingPathComponent("plugin.json")
        let updated = expectation(description: "replacement prepared")
        projects.manifestsChanged = { updated.fulfill() }
        try bytes(999).write(to: file, options: .atomic)
        _ = projects.project(key)
        wait(for: [updated], timeout: 2)
        XCTAssertEqual(projects.project(key)?.pluginID, "dev.p999")
        XCTAssertEqual(requests.count, 161)
    }

    func testServiceFailureIsReportedAsUnavailable() {
        LoomPluginMetadata.installService { _ in throw LoomCompilation.Failure(message: "Metadata service unavailable", transient: true) }
        let complete = expectation(description: "diagnosed")
        DispatchQueue.global().async {
            let files = ["plugin.json": Data("{}".utf8)]
            let result = LoomDeveloperProjects.diagnose(files, compile: LoomPluginPackage.compileInProcess)
            XCTAssertEqual(result.first?.message, "Metadata service unavailable")
            complete.fulfill()
        }
        wait(for: [complete], timeout: 2)
    }
}
