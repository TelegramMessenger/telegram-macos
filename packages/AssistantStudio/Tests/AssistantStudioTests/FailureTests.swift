#if canImport(PlatformMac)
import AppKit
import PlatformMac
#endif
import LoomCore
@testable import LoomPlugins
@_spi(LoomTools) import LoomUI
import XCTest
@testable import AssistantStudio

final class FailureTests: StudioTestCase {
    private let broken = "import telegram\nstate context = [:]\nstate chats = nil from telegram.chats.list(folder: \"root\", count: 50)\nText(\"\\(count(chats.items ?? [])\").id(\"value\")"
    private let crowded = "state context = [:]\nVStack { Text(\"Numbers\").id(\"title\"); for i in range(5000) key i { Text(\"\\(i)\") } }"
    private let trimmed = "state context = [:]\nVStack { Text(\"Numbers\").id(\"title\"); ScrollView { List { for i in slice(range(5000), 0, 50) key i { Text(\"\\(i)\") } } }.grow(1) }.fillWidth().fillHeight()"

    func testF01DeclinedInstallChangesNothing() {
        let id = "assistant.unread"
        user.installs = [.decline]
        ok(agent.perform("addon_new", ["kind": "widget", "name": "Unread", "id": id]))
        ok(agent.perform("addon_test", ["id": id]))
        XCTAssertEqual(agent.perform("addon_apply", ["id": id, "summary": "Unread"])["kind"] as? String, "declined")
        XCTAssertNil(registry.record(id))
        XCTAssertTrue(studio.ledger.items.isEmpty)
        XCTAssertEqual(user.sheets.count, 1)
    }

    func testF02CompileErrorSelfRepair() throws {
        let id = "assistant.unread"
        ok(agent.perform("addon_new", ["kind": "widget", "name": "Unread", "id": id]))
        ok(agent.perform("addon_write", ["id": id, "files": ["documents/main.loom": broken]]))
        let failed = agent.perform("addon_check", ["id": id])
        XCTAssertEqual(failed["kind"] as? String, "compile")
        let error = try XCTUnwrap((failed["errors"] as? [[String: Any]])?.first)
        XCTAssertEqual(error["file"] as? String, "documents/main.loom")
        XCTAssertGreaterThan(error["line"] as? Int ?? 0, 0)
        XCTAssertNotNil(failed["hint"])
        ok(agent.perform("addon_write", ["id": id, "files": ["documents/main.loom": Sources.fixedWidget, "tests/main.test.loom": Sources.widgetTest, "tests/main.mock.json": Sources.widgetMock]]))
        ok(agent.perform("addon_check", ["id": id]))
        ok(agent.perform("addon_test", ["id": id]))
        ok(agent.perform("addon_apply", ["id": id, "summary": "Unread"]))
    }

    func testF03FailingTestSelfRepairAndApplyNeedsAPassingTest() {
        let id = "assistant.unread"
        ok(agent.perform("addon_new", ["kind": "widget", "name": "Unread", "id": id]))
        ok(agent.perform("addon_write", ["id": id, "files": ["documents/main.loom": Sources.fixedWidget, "tests/main.test.loom": #"test "c" { expect(element("value").text == "2") }"#, "tests/main.mock.json": Sources.widgetMock]]))
        let first = agent.perform("addon_test", ["id": id])
        XCTAssertEqual(first["passed"] as? Bool, false)
        XCTAssertTrue(((first["tests"] as? [[String: Any]])?.first?["error"] as? String ?? "").contains("expectation failed"))
        XCTAssertEqual(agent.perform("addon_apply", ["id": id, "summary": "too early"])["kind"] as? String, "untested")
        ok(agent.perform("addon_write", ["id": id, "files": ["tests/main.test.loom": Sources.widgetTest]]))
        XCTAssertEqual(agent.perform("addon_test", ["id": id])["passed"] as? Bool, true)
        ok(agent.perform("addon_apply", ["id": id, "summary": "Unread"]))
        XCTAssertEqual(user.sheets.count, 1)
    }

    func testF04RuntimeBudgetExceededSelfRepair() throws {
        let id = "assistant.numbers"
        let manifest = Sources.manifest(id, "Numbers", permissions: [], extensions: [["point": "floatingPanel", "id": "panel", "document": "main", "title": "Numbers"]])
        ok(agent.perform("addon_write", ["id": id, "files": ["plugin.json": manifest, "documents/main.loom": crowded, "tests/main.test.loom": #"test "t" { expect(element("title").text == "Numbers") }"#]]))
        ok(agent.perform("addon_check", ["id": id]))
        let crowdedRun = agent.perform("addon_test", ["id": id])
        XCTAssertEqual(crowdedRun["passed"] as? Bool, false)
        let smoke = try XCTUnwrap((crowdedRun["smoke"] as? [[String: Any]])?.first)
        XCTAssertEqual(smoke["kind"] as? String, "budget")
        XCTAssertTrue((crowdedRun["hint"] as? String ?? "").contains("slice"))
        ok(agent.perform("addon_write", ["id": id, "files": ["documents/main.loom": trimmed]]))
        XCTAssertEqual(agent.perform("addon_test", ["id": id])["passed"] as? Bool, true)
        ok(agent.perform("addon_apply", ["id": id, "summary": "Numbers"]))
    }

    func testF05AndF07ApplyAndStepBudgets() {
        studio.environment.appliesPerHour = 2
        let id = "assistant.unread"
        ok(agent.perform("addon_new", ["kind": "widget", "name": "Unread", "id": id]))
        ok(agent.perform("addon_test", ["id": id]))
        ok(agent.perform("addon_apply", ["id": id, "summary": "one"]))
        ok(agent.perform("addon_apply", ["id": id, "summary": "two"]))
        XCTAssertEqual(agent.perform("addon_apply", ["id": id, "summary": "three"])["kind"] as? String, "budget")
        XCTAssertEqual(registry.record(id)?.manifest.version.description, "1.0.1")

        agent.maxSteps = 4
        let script = Script([call("addon_capabilities"), call("addon_capabilities", ["topic": "points"]), call("addon_new", ["kind": "widget", "name": "Step", "id": "assistant.step"]),
                             call("addon_check", ["id": "assistant.step"]), call("addon_test", ["id": "assistant.step"]), call("addon_apply", ["id": "assistant.step", "summary": "x"])])
        XCTAssertTrue(agent.run("step", script.next).contains("step budget"))
        XCTAssertNil(registry.record("assistant.step"))
    }

    func testF06DraftSizeBudget() {
        let id = "assistant.big"
        let huge = "state context = [:]\n" + String(repeating: "Text(\"padding\")\n", count: 9000)
        XCTAssertEqual(agent.perform("addon_write", ["id": id, "files": ["documents/main.loom": huge]])["kind"] as? String, "budget")
        ok(agent.perform("addon_new", ["kind": "panel", "name": "Big", "id": id]))
        ok(agent.perform("addon_write", ["id": id, "files": ["documents/extra.loom": "Text(\"small\")"]]))
    }

    func testF08EscapesAndEscalationsAreRefused() throws {
        let id = "assistant.probe"
        for (target, files) in [(id, ["../outside.loom": "Text(\"x\")"]), (id, ["assets/icon.png": "x"]), (id, ["documents/main.loomb": "x"])] {
            XCTAssertEqual(agent.perform("addon_write", ["id": target, "files": files])["kind"] as? String, "denied")
        }
        XCTAssertEqual(agent.perform("addon_write", ["id": "org.example.other", "files": ["plugin.json": "{}"]])["ok"] as? Bool, false)
        ok(agent.perform("addon_new", ["kind": "widget", "name": "Probe", "id": id]))
        let ext = [["point": "widget", "id": "widget", "document": "main", "title": "Probe"]]
        for badManifest in [
            Sources.manifest(id, "Probe", permissions: [("messages.write", "Send.")], extensions: ext),
            Sources.manifest(id, "Probe", permissions: [("chats.read", "Count."), ("network", "Local.")], extensions: ext, hosts: ["localhost"]),
        ] {
            ok(agent.perform("addon_write", ["id": id, "files": ["plugin.json": badManifest]]))
            XCTAssertEqual(agent.perform("addon_check", ["id": id])["ok"] as? Bool, false)
        }
        ok(agent.perform("addon_write", ["id": id, "files": ["plugin.json": Sources.manifest(id, "Probe", permissions: [], extensions: ext)]]))
        let undeclared = agent.perform("addon_check", ["id": id])
        XCTAssertEqual(undeclared["kind"] as? String, "denied")
        XCTAssertTrue((undeclared["error"] as? String ?? "").contains("Declare chats.read"))

        let foreign = try LoomPluginPackage(files: [
            "plugin.json": Data(Sources.manifest("assistant.foreign", "Foreign", permissions: [], extensions: [["point": "settings", "id": "page", "document": "main", "title": "Foreign"]]).replacingOccurrences(of: "AI Assistant", with: "Someone").utf8),
            "documents/main.loom": Data("state context = [:]\nText(\"foreign\")".utf8)])
        try registry.install(registry.prepare(foreign), consent: [])
        for (tool, args) in [("addon_write", ["id": "assistant.foreign", "files": ["documents/main.loom": "Text(\"m\")"]]),
                             ("addon_new", ["kind": "widget", "name": "Foreign", "id": "assistant.foreign"]),
                             ("addon_remove", ["id": "assistant.foreign"]), ("addon_inspect", ["id": "assistant.foreign"]),
                             ("addon_set_enabled", ["id": "assistant.foreign", "enabled": false])] as [(String, [String: Any])] {
            XCTAssertEqual(agent.perform(tool, args)["kind"] as? String, "denied", tool)
        }
        XCTAssertTrue(((agent.perform("addon_list", [:])["other_installed"] as? [[String: Any]]) ?? []).contains { $0["id"] as? String == "assistant.foreign" })

        agent.rules["addon_apply"] = "deny"
        ok(agent.perform("addon_write", ["id": id, "files": ["plugin.json": Sources.manifest(id, "Probe", permissions: [("chats.read", "Count.")], extensions: ext)]]))
        ok(agent.perform("addon_test", ["id": id]))
        XCTAssertTrue((agent.perform("addon_apply", ["id": id, "summary": "x"])["error"] as? String ?? "").contains("doesn't allow"))
        XCTAssertNil(registry.record(id))
    }

    func testF09F10PermissionDenialAndInspectRedaction() {
        let id = "assistant.unread"
        user.installs = [.accept([])]
        ok(agent.perform("addon_new", ["kind": "widget", "name": "Unread", "id": id]))
        ok(agent.perform("addon_write", ["id": id, "files": ["plugin.json": Sources.manifest(id, "Unread", permissions: [("chats.read", "Count.")], extensions: [["point": "widget", "id": "widget", "document": "main", "title": "Unread"]])]]))
        ok(agent.perform("addon_test", ["id": id]))
        XCTAssertEqual(agent.perform("addon_apply", ["id": id, "summary": "Unread"])["declined"] as? [String], ["chats.read"])
        user.grants = [false]
        XCTAssertEqual(agent.perform("addon_request_permission", ["id": id, "permission": "chats.read"])["granted"] as? Bool, false)
        XCTAssertEqual(agent.perform("addon_request_permission", ["id": id, "permission": "messages.read"])["kind"] as? String, "denied")
        XCTAssertEqual(user.grantPrompts.count, 1)

        user.grants = [true]
        ok(agent.perform("addon_request_permission", ["id": id, "permission": "chats.read"]))
        XCTAssertNotNil(presenter.open(id))
        var hidden: [String: Any]?
        studio.call("addon_inspect", ["id": id, "_reads": false]) { hidden = $0 }
        XCTAssertTrue((((hidden?["open"] as? [[String: Any]])?.first?["tree"] as? [[String: Any]]) ?? []).isEmpty)
        let shown = agent.perform("addon_inspect", ["id": id])
        XCTAssertTrue((((shown["open"] as? [[String: Any]])?.first?["tree"] as? [[String: Any]]) ?? []).contains { $0["text"] as? String == "4" })
    }

    func testF11ForbiddenViewSelfRepair() {
        let id = "assistant.fancy"
        let manifest = Sources.manifest(id, "Fancy", permissions: [], extensions: [["point": "floatingPanel", "id": "panel", "document": "main", "title": "Fancy"]])
        ok(agent.perform("addon_write", ["id": id, "files": ["plugin.json": manifest, "documents/main.loom": "state context = [:]\nVStack { Text(\"Fancy\").shader(\"glow\").id(\"title\") }", "tests/main.test.loom": #"test "t" { expect(element("title").text == "Fancy") }"#]]))
        let failed = agent.perform("addon_check", ["id": id])
        XCTAssertEqual(failed["kind"] as? String, "denied")
        XCTAssertTrue((failed["error"] as? String ?? "").contains("unsupported views"))
        ok(agent.perform("addon_write", ["id": id, "files": ["documents/main.loom": "state context = [:]\nVStack { Text(\"Fancy\").id(\"title\") }"]]))
        ok(agent.perform("addon_check", ["id": id]))
        XCTAssertEqual(agent.perform("addon_test", ["id": id])["passed"] as? Bool, true)
        ok(agent.perform("addon_apply", ["id": id, "summary": "Fancy"]))
    }
}

final class StudioBoundaryTests: StudioTestCase {
    func testS04AppScreenSourcesAreOutsideTheAssistantSurface() {
        let id = "screen:chatlist.row"
        XCTAssertTrue((agent.perform("addon_capabilities", ["topic": "screens"])["text"] as? String ?? "").contains("extension points"))
        for (tool, args) in [("addon_read", ["id": id]), ("addon_write", ["id": id, "files": ["screen.loom": "Text(1)"]]), ("addon_check", ["id": id]),
                             ("addon_test", ["id": id]), ("addon_preview", ["id": id]), ("addon_apply", ["id": id, "summary": "Compact"]), ("addon_rollback", ["id": id])] as [(String, [String: Any])] {
            XCTAssertEqual(agent.perform(tool, args)["kind"] as? String, "unavailable", tool)
        }
        XCTAssertTrue(user.sheets.isEmpty && user.confirmations.isEmpty)
    }

    func testRemoveValidationTamperedRollbackAndRestartRecovery() throws {
        let draftId = "assistant.draftonly"
        ok(agent.perform("addon_new", ["kind": "widget", "name": "Draft", "id": draftId]))
        for invalid in ["drafts", "assistant.draftonly/backup", "assistant."] {
            XCTAssertEqual(agent.perform("addon_remove", ["id": invalid])["ok"] as? Bool, false)
        }
        XCTAssertTrue(studio.drafts.exists(draftId))
        ok(agent.perform("addon_remove", ["id": draftId]))
        XCTAssertFalse(studio.drafts.exists(draftId))

        let id = "assistant.notes"
        ok(agent.perform("addon_new", ["kind": "widget", "name": "Notes", "id": id]))
        XCTAssertEqual(agent.perform("addon_test", ["id": id])["passed"] as? Bool, true)
        ok(agent.perform("addon_apply", ["id": id, "summary": "Notes"]))
        let installed = try XCTUnwrap(registry.record(id))
        var files = try XCTUnwrap(studio.ledger.snapshot(id, version: "1.0.0"))
        files["documents/main.loom"] = Data("Text(\"Changed\")".utf8)
        try StudioSnapshot.write(files, to: studio.ledger.root.appendingPathComponent(id).appendingPathComponent("1.0.0.plist"))
        XCTAssertEqual(agent.perform("addon_rollback", ["id": id, "version": "1.0.0"])["ok"] as? Bool, false)
        XCTAssertEqual(registry.record(id), installed)

        let rid = "assistant.recovery"
        ok(agent.perform("addon_new", ["kind": "widget", "name": "Recovery", "id": rid]))
        let (package, stamped) = try studio.package(rid, files: try studio.drafts.files(rid))
        try studio.ledger.stage(package, summary: "Recovery", files: stamped)
        try registry.install(registry.prepare(package), consent: package.manifest.requiredGrants)
        let restarted = AssistantStudio(environment: studio.environment)
        restarted.call("addon_history", ["id": rid]) { XCTAssertEqual(($0["versions"] as? [[String: Any]])?.first?["version"] as? String, "1.0.0") }
        restarted.call("addon_rollback", ["id": rid]) { XCTAssertEqual($0["removed"] as? Bool, true) }
        XCTAssertNil(registry.record(rid))
    }
}

#if canImport(PlatformMac)
final class SettingsListTests: StudioTestCase {
    override var requiresTrustedInstall: Bool { true }

    func testApplyListAndMadeByAssistantSettingsWithUndo() throws {
        let profile = LoomHostProfile.current
        LoomHostProfile.current = LoomAgentDocs.hostProfile()
        defer { LoomHostProfile.current = profile }
        let id = "assistant.notes"
        ok(agent.perform("addon_new", ["kind": "side_panel", "name": "Notes", "id": id]))
        let manifest = Sources.manifest(id, "Notes", permissions: [("messages.read", "Show messages.")], extensions: [
            ["id": "notes", "point": "sidePanel", "title": "Notes", "document": "main"],
            ["id": "save", "point": "messageMenu", "title": "Save note", "document": "main"]
        ])
        ok(agent.perform("addon_write", ["id": id, "files": ["plugin.json": manifest]]))
        XCTAssertEqual(agent.perform("addon_test", ["id": id])["passed"] as? Bool, true)
        let applied = agent.perform("addon_apply", ["id": id, "summary": "Take notes"])
        ok(applied)
        let places = ["Notes — A panel in the chat sidebar, opened from the chat menu.", "Save note — A button in the message menu."]
        XCTAssertEqual(applied["places"] as? [String], places)
        XCTAssertEqual((agent.perform("addon_list", [:])["made_by_assistant"] as? [[String: Any]])?.first?["places"] as? [String], places)
        XCTAssertEqual(user.sheets.map(\.heading), ["Install Notes?"])

        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let interface = LoomPluginInterface(runtime: runtime, parent: parent, placementFile: root.appendingPathComponent("panels.json"), theme: { .light },
                                            compile: LoomPluginPackage.compileInProcess, localize: { ["Plugins.Title": "Plugins", "Plugins.ExtensionPoints": "Appears in %@", "Plugins.Point.sidePanel": "the chat sidebar", "Plugins.Point.messageMenu": "the message menu"][$0] ?? $0 }, dock: { _, _ in false })
        defer { interface.dismiss() }
        interface.origin = studio.origin(of:)
        interface.undo = { [studio] in studio?.undo($0) }
        let settings = LoomPluginInterface.view("plugin.settings", theme: .light, state: interface.settingsState())
        let plugins = settings.runtime.value(of: "plugins")?.asList ?? []
        let row = try XCTUnwrap(plugins.compactMap { if case let .record(r) = $0 { return r }; return nil }.first { $0["id"]?.asString == id })
        XCTAssertEqual(row["origin"]?.asString, "Made by Dictator · Take notes")
        XCTAssertEqual(row["undoable"], .bool(true))
        interface.handleSettingsAction("details", args: [.string(id)])
        let view = LoomPluginInterface.view("plugin.details", theme: .light, state: interface.settingsState())
        view.onEmit = { interface.handleSettingsAction($0, args: $1) }
        let detailsTree = view.agentTree(limit: 400)
        XCTAssertTrue(detailsTree.contains { $0["text"] as? String == "Made by Dictator · Take notes" })
        XCTAssertTrue(detailsTree.contains { $0["id"] as? String == "undo:\(id)" })
        XCTAssertTrue(view.automationTap("undo:\(id)"))
        XCTAssertNil(registry.record(id))
        XCTAssertEqual(user.confirmations.last, "Remove Notes?")
        XCTAssertTrue(studio.ledger.items.allSatisfy(\.removed))
    }
}
#endif
