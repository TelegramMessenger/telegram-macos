import Foundation
import LoomCompilerXPC
import LoomPlugins
import LoomTools

enum StudioTestRunner {
    static func run(package: LoomPluginPackage, files: [String: Data], filter: String?) throws -> [String: Any] {
        let fixtures = files.keys.filter { $0.hasPrefix("tests/") && $0.hasSuffix(".test.loom") }.sorted()
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("assistant-studio-tests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        for (path, data) in files where path.hasSuffix(".loom") && !path.hasPrefix("tests/") && !path.split(separator: "/").contains("..") {
            let url = scratch.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        let tools = LoomDeveloperTools()
        let messageDocuments = LoomPluginPackage.messageDocuments(package.manifest)
        var results: [[String: Any]] = []
        for fixture in fixtures {
            let name = String(fixture.dropFirst("tests/".count).dropLast(".test.loom".count))
            guard let document = package.document(name), let path = package.manifest.documents[name], let source = files[path].flatMap({ String(data: $0, encoding: .utf8) }) else {
                results.append(["file": fixture, "name": fixture, "passed": false, "error": "no document \"\(name)\" in plugin.json documents; name the test after a document id"])
                continue
            }
            let entry = package.manifest.extensions.first { $0.document == name && !$0.point.background } ?? package.manifest.extensions.first { $0.document == name }
            let context = entry.map { StudioSandbox.contextValue(for: $0, grants: package.manifest.requestedGrants) } ?? ["point": "settings"]
            let mockPath = "tests/\(name).mock.json"
            guard var mock = files[mockPath].map(StudioJSON.object) ?? [:] else {
                results.append(["file": mockPath, "name": mockPath, "passed": false,
                                "error": "Invalid JSON in \(mockPath); fix the JSON object syntax and run addon_test again"])
                continue
            }
            var state = mock["state"] as? [String: Any] ?? [:]
            if state["context"] == nil, document.state.contains(where: { $0.name == "context" }) { state["context"] = context }
            mock["state"] = state
            let folder = scratch.appendingPathComponent(path).deletingLastPathComponent(), fixtureURL = folder.appendingPathComponent(name + ".test.loom")
            try files[fixture]!.write(to: fixtureURL)
            try StudioJSON.data(mock).write(to: folder.appendingPathComponent(name + ".mock.json"))
            let invoke = entry.map { _ in StudioJSON.value(state["context"] ?? context) }
            do {
                let message = messageDocuments.contains(name)
                let report = try tools.runnerTest(fixture: fixtureURL, source: source, registry: message ? LoomWidgetProfile.libraries : LoomPluginLibraries.declarations(),
                                            trust: message ? .untrusted : .user, invoke: message ? nil : invoke, filter: filter)
                for test in report.tests {
                    var item: [String: Any] = ["file": fixture, "name": test.name, "line": test.line, "passed": test.passed]
                    if let error = test.error { item["error"] = error }
                    if let notes = test.notes { item["notes"] = notes }
                    results.append(item)
                }
            } catch {
                results.append(["file": fixture, "name": fixture, "passed": false, "error": "\(error)"])
            }
        }
        let missing = package.manifest.documents.keys.filter { files["tests/\($0).test.loom"] == nil }.sorted()
        let failed = results.filter { $0["passed"] as? Bool != true }.count
        return ["tests": results, "passed": results.count - failed, "failed": failed, "untested_documents": missing]
    }
}
