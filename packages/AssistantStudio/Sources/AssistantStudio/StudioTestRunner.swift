import Foundation
import LoomCompilerXPC
import LoomCore
import LoomPlugins
import LoomTools

enum StudioTestRunner {
    static func run(package: LoomPluginPackage, files: [String: Data], filter: String?) throws -> [String: Any] {
        let fixtures = files.keys.filter { $0.hasPrefix("tests/") && $0.hasSuffix(".test.loom") }.sorted()
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("assistant-studio-tests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let tools = LoomDeveloperTools()
        let messageDocuments = LoomPluginPackage.messageDocuments(package.manifest)
        var results: [[String: Any]] = []
        var missing: [String] = []
        for fixture in fixtures {
            let name = String(fixture.dropFirst("tests/".count).dropLast(".test.loom".count))
            guard let document = package.document(name) else {
                results.append(["file": fixture, "name": fixture, "passed": false, "error": "no document \"\(name)\" in plugin.json documents; name the test after a document id"])
                continue
            }
            let entry = package.manifest.extensions.first { $0.document == name && !$0.point.background } ?? package.manifest.extensions.first { $0.document == name }
            let grants = package.manifest.requestedGrants
            let context = entry.map { StudioSandbox.contextValue(for: $0, grants: grants) } ?? ["point": "settings"]
            var mock: [String: Any] = [:]
            if let mockData = files["tests/\(name).mock.json"] {
                guard let parsed = StudioJSON.object(mockData) else {
                    results.append(["file": "tests/\(name).mock.json", "name": "tests/\(name).mock.json", "passed": false,
                                    "error": "Invalid JSON in tests/\(name).mock.json; fix the JSON object syntax and run addon_test again"])
                    continue
                }
                mock = parsed
            }
            var state = mock["state"] as? [String: Any] ?? [:]
            if state["context"] == nil, document.state.contains(where: { $0.name == "context" }) { state["context"] = context }
            mock["state"] = state
            let fixtureURL = scratch.appendingPathComponent(name + ".test.loom")
            try files[fixture]!.write(to: fixtureURL)
            try StudioJSON.data(mock).write(to: scratch.appendingPathComponent(name + ".mock.json"))
            let invoke = entry.map { _ in (name: "invoke", arguments: [StudioJSON.value(state["context"] ?? context)]) }
            do {
                let message = messageDocuments.contains(name)
                let report = try tools.test(fixture: fixtureURL, document: document, registry: message ? LoomWidgetProfile.libraries : LoomPluginLibraries.declarations(),
                                            trust: message ? .untrusted : .user, invoke: message ? nil : invoke, filter: filter)
                for test in report.tests {
                    var item: [String: Any] = ["file": fixture, "name": test.name, "line": test.line, "passed": test.passed]
                    if let error = test.error { item["error"] = error }
                    results.append(item)
                }
            } catch {
                results.append(["file": fixture, "name": fixture, "passed": false, "error": "\(error)"])
            }
        }
        for document in package.manifest.documents.keys.sorted() where files["tests/\(document).test.loom"] == nil {
            missing.append(document)
        }
        let failed = results.filter { $0["passed"] as? Bool != true }.count
        return ["tests": results, "passed": results.count - failed, "failed": failed, "untested_documents": missing]
    }
}
