import AssistantStudioLab
import Foundation
import LoomTools
import LoomUI
import LoomPlugins
import XCTest
@testable import AssistantStudio

final class LoomDeveloperOpenBenchmarkTests: XCTestCase {
    private var root: URL!
    private var projects: LoomDeveloperProjects!
    private var runner: LoomDeveloperRunner!
    private var key: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        StudioLabEnvironment.installFixtureMetadata()
        LoomCompilation.useInProcessCompiler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-developer-open-" + UUID().uuidString, isDirectory: true)
        projects = LoomDeveloperProjects(root: root.appendingPathComponent("developer", isDirectory: true))
        runner = LoomDeveloperRunner(projects: projects, compile: LoomPluginPackage.compileInProcess)
        let folder = projects.projectsFolder.appendingPathComponent("terminal", isDirectory: true)
        try FileManager.default.createDirectory(at: projects.projectsFolder, withIntermediateDirectories: true)
        if let source = ProcessInfo.processInfo.environment["LOOM_DEVELOPER_BENCH_PLUGIN"], !source.isEmpty {
            try FileManager.default.copyItem(at: URL(fileURLWithPath: source, isDirectory: true), to: folder)
        } else {
            try Self.writeTerminalShapedProject(into: folder)
        }
        key = folder.standardizedFileURL.path
        XCTAssertNotNil(projects.project(key))
    }

    override func tearDownWithError() throws {
        runner = nil
        projects = nil
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private static func writeTerminalShapedProject(into folder: URL) throws {
        var generator = SystemRandomNumberGenerator()
        func bytes(_ count: Int) -> Data { Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) }) }
        func write(_ path: String, _ data: Data) throws {
            let url = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        var documents: [String: String] = ["main": "documents/main.loom"]
        try write("documents/main.loom", Data(("Screen {\n" + String(repeating: "    Text(\"row\")\n", count: 3_600) + "}\n").utf8))
        for index in 0..<49 {
            let path = "documents/part\(index).module.loom"
            documents["part\(index)"] = path
            try write(path, Data(("let value\(index) = 1\n" + (0..<700).map { "let filler\($0) = \"\(index)\"\n" }.joined()).utf8))
        }
        for index in 0..<16 { try write("assets/model\(index).glb", bytes(350_000)) }
        for index in 0..<38 { try write("assets/sound\(index).m4a", bytes(64_000)) }
        try write("assets/icon.png", bytes(4_000))
        for language in ["en", "ru"] {
            let entries = (0..<900).map { "\"key\($0)\": \"Value \($0)\"" }.joined(separator: ",\n")
            try write("l10n/\(language).json", Data(("{\n" + entries + "\n}\n").utf8))
        }
        let manifest: [String: Any] = [
            "format": 1, "id": "org.example.terminal", "name": "Terminal", "version": "1.0.0", "author": "Bench",
            "minimumEngineVersion": "1.0.0", "documents": documents, "permissions": [Any](),
        ]
        try write("plugin.json", try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]))
    }

    private func milliseconds(_ runs: Int = 5, _ body: () -> Void) -> Double {
        var samples: [Double] = []
        for _ in 0..<runs {
            let start = DispatchTime.now().uptimeNanoseconds
            body()
            samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }
        return samples.sorted()[samples.count / 2]
    }

    private func publishWork() {
        _ = projects.list()
        _ = projects.project(key)
        _ = try? projects.manifestForm(key)
        _ = projects.paths(key)
        _ = try? projects.checkedRunSettings(key)
        _ = runner.deniedGrants(key)
        _ = runner.access(key)
    }

    func testOpeningATerminalSizedProjectKeepsTheMainThreadLight() throws {
        let paths = projects.paths(key)
        XCTAssertEqual(paths.first, "plugin.json")
        XCTAssertGreaterThan(paths.count, 100)
        XCTAssertTrue(paths.contains { $0.hasPrefix("assets/") && $0.hasSuffix(".glb") })

        let pathsTime = milliseconds { _ = projects.paths(key) }
        let publishTime = milliseconds { publishWork() }
        let checkTime = milliseconds { runner.check(key) }
        let open = milliseconds(3) {
            _ = try? projects.read(key, path: "plugin.json")
            publishWork()
            runner.check(key)
            publishWork()
            publishWork()
            publishWork()
        }
        print("loom-developer-open paths=\(String(format: "%.2f", pathsTime))ms publish=\(String(format: "%.2f", publishTime))ms check=\(String(format: "%.2f", checkTime))ms open=\(String(format: "%.2f", open))ms")
        XCTAssertLessThan(publishTime, 25)
        XCTAssertLessThan(checkTime, 10)
    }

    func testCheckDiagnosesTheProjectOffTheMainThread() throws {
        let expectation = expectation(description: "diagnostics")
        var calls = 0
        runner.onChange = {
            calls += 1
            expectation.fulfill()
        }
        runner.check(key)
        XCTAssertEqual(calls, 0)
        wait(for: [expectation], timeout: 20)
        XCTAssertTrue(Thread.isMainThread)
    }

    func testCheckSkipsRecompilingUnchangedCleanSources() throws {
        var compiled = 0
        let lock = NSLock()
        runner = LoomDeveloperRunner(projects: projects) { source, path, modules in
            lock.lock()
            compiled += 1
            lock.unlock()
            return try LoomPluginPackage.compileInProcess(source, path, modules)
        }
        let clean = try projects.create(kind: "panel", name: "Unread").key
        func check() {
            let done = expectation(description: "check")
            runner.onChange = { done.fulfill() }
            runner.check(clean)
            wait(for: [done], timeout: 60)
        }
        check()
        lock.lock()
        let first = compiled
        lock.unlock()
        XCTAssertGreaterThan(first, 0)
        XCTAssertEqual(runner.diagnostics, [])
        check()
        lock.lock()
        XCTAssertEqual(compiled, first)
        lock.unlock()
        let source = try projects.read(clean, path: "documents/main.loom")
        try projects.write(clean, path: "documents/main.loom", text: source + "\n")
        check()
        lock.lock()
        XCTAssertGreaterThan(compiled, first)
        lock.unlock()
    }

    func testFileIdentitiesChangeOnlyWhenTheFolderChanges() throws {
        let folder = URL(fileURLWithPath: key, isDirectory: true)
        let identities = try LoomDeveloperProjects.fileIdentities(folder)
        XCTAssertEqual(identities.count, projects.paths(key).count)
        XCTAssertEqual(try LoomDeveloperProjects.fileIdentities(folder), identities)
        try projects.write(key, path: "documents/main.loom", text: "Screen { Text(\"changed\") }\n")
        XCTAssertNotEqual(try LoomDeveloperProjects.fileIdentities(folder), identities)
    }
}
