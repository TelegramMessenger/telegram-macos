import LoomPlugins
import XCTest
@testable import AssistantStudio

final class StarterTests: StudioTestCase {
    func testPanelDocumentsAreBundledAndDecode() {
        for id in [StudioPanelDocuments.pluginPanel, StudioPanelDocuments.floatingBubble, StudioPanelDocuments.stage] {
            XCTAssertNoThrow(try StudioPanelDocuments.document(id), id)
        }
    }

    func testBackgroundEventFixturesUseTheRuntimePermissionChecks() throws {
        for point in LoomPluginPoint.allCases {
            guard let kind = point.eventKind else { continue }
            let entry = LoomPluginManifest.Entry(id: "event", point: point, document: "main", title: "Event")
            XCTAssertNil(StudioSandbox.contextValue(for: entry, grants: [])["event"], point.rawValue)
            let granted = StudioSandbox.contextValue(for: entry, grants: [kind.permission.rawValue])
            let event = try XCTUnwrap(granted["event"] as? [String: Any], point.rawValue)
            XCTAssertEqual(event["kind"] as? String, kind.rawValue)
        }
    }

    func testEveryStarterCompilesPassesItsTestsAndPreviews() throws {
        for template in StudioTemplates.kinds {
            let id = "assistant.starter-" + template.kind.replacingOccurrences(of: "_", with: "-")
            ok(agent.perform("addon_new", ["kind": template.kind, "name": "Starter", "id": id]))
            let check = agent.perform("addon_check", ["id": id])
            ok(check)
            let test = agent.perform("addon_test", ["id": id])
            XCTAssertEqual(test["passed"] as? Bool, true, "\(template.kind): \(test)")
            if StudioCaptureSupport.hasSoftwareSnapshot, template.entries.contains(where: { !["timer", "newMessage"].contains($0["point"] as? String ?? "") }) {
                let preview = agent.perform("addon_preview", ["id": id])
                ok(preview)
                if template.kind != "overlay" {
                    XCTAssertTrue(texts(preview).contains("Starter"), "\(template.kind): \(texts(preview))")
                }
            }
        }
    }

    func testCatalogMatchesTheToolSpecs() throws {
        let catalog = try Catalog.load()
        XCTAssertTrue(catalog.groups.contains { $0["id"] as? String == "addons" })
        for spec in StudioToolSpec.all {
            let entry = try XCTUnwrap(catalog.tools[spec.name], spec.name)
            XCTAssertEqual(entry["rule"] as? String, spec.rule, spec.name)
            XCTAssertEqual(entry["group"] as? String, "addons", spec.name)
            XCTAssertEqual(entry["required"] as? [String], spec.required, spec.name)
            XCTAssertEqual(Set((entry["parameters"] as? [String: Any] ?? [:]).keys), Set(spec.parameters.keys), spec.name)
            XCTAssertEqual(entry["description"] as? String, spec.description, spec.name)
        }
        XCTAssertEqual(Set(catalog.tools.keys.filter { $0.hasPrefix("addon_") }), AssistantStudio.toolNames)
    }

    func testHarnessGuideIsGeneratedFromTheCurrentCode() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../tools/agent-harness/Sources/HarnessCore/GuestAddons.generated.swift").standardizedFileURL
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "tools/agent-harness is the Dictator submodule: run git submodule update --init --recursive -- tools/agent-harness")
        let commit = ", commit it inside the tools/agent-harness submodule, push it to Dictator and commit the gitlink"
        let current = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(current, StudioGuide.harnessSource, "run: swift run --package-path packages/AssistantStudio assistant-guide harness tools/agent-harness/Sources/HarnessCore/GuestAddons.generated.swift" + commit)
        let docs = url.deletingLastPathComponent().appendingPathComponent("../../docs/assistant-capability-guide.md").standardizedFileURL
        XCTAssertEqual(try String(contentsOf: docs, encoding: .utf8), StudioGuide.markdown, "run: swift run --package-path packages/AssistantStudio assistant-guide guide tools/agent-harness/docs/assistant-capability-guide.md" + commit)
        for word in ["floatingPanel", "telegram.chats.list", "addon_apply", "messages.read", "Never use the words Loom", "PieChart", "Shorthand modifiers"] {
            XCTAssertTrue(StudioGuide.markdown.contains(word), word)
        }
    }
}
