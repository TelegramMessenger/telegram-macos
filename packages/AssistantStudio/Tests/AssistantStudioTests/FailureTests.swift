import AppKit
import LoomCompiler
import LoomCompilerXPC
import LoomCore
@testable import LoomPlugins
@_spi(LoomTools) import LoomUI
import XCTest
@testable import AssistantStudio

final class FailureTests: StudioTestCase {
    private let broken = #"""
    import telegram

    state context = [:]
    state chats = nil from telegram.chats.list(folder: "root", count: 50)

    VStack(spacing: 6, alignment: .leading) {
        Text("Unread chats").font(size: 13).id("title")
        Text("\(count(chats.items ?? [])").font(size: 34).id("value")
    }
    """#

    private let crowded = #"""
    state context = [:]

    VStack(spacing: 0, alignment: .leading) {
        Text("Numbers").id("title")
        for i in range(5000) key i {
            Text("\(i)").font(size: 9)
        }
    }.fillWidth()
    """#

    private let trimmed = #"""
    state context = [:]

    VStack(spacing: 0, alignment: .leading) {
        Text("Numbers").id("title")
        ScrollView {
            List {
                for i in slice(range(5000), 0, 50) key i {
                    Text("\(i)").font(size: 9)
                }
            }
        }.grow(1)
    }.fillWidth().fillHeight()
    """#

    func testF01DeclinedInstallChangesNothing() throws {
        let id = "assistant.unread"
        user.installs = [.decline]
        let script = Script([call("addon_new", ["kind": "widget", "name": "Unread", "id": id]), call("addon_test", ["id": id]),
                             call("addon_apply", ["id": id, "summary": "Unread widget"]),
                             when({ $0.last["kind"] as? String == "declined" }, reply("OK, I didn't add it."))])
        let answer = agent.run("widget with unread chats", script.next)
        XCTAssertEqual(agent.result("addon_apply")["kind"] as? String, "declined")
        XCTAssertEqual(answer, "OK, I didn't add it.")
        XCTAssertNil(registry.record(id))
        XCTAssertTrue(studio.items.isEmpty)
        XCTAssertEqual(user.sheets.count, 1)
    }

    func testF02CompileErrorSelfRepair() throws {
        let id = "assistant.unread"
        let script = Script([
            call("addon_new", ["kind": "widget", "name": "Unread", "id": id]),
            call("addon_write", ["id": id, "files": ["documents/main.loom": broken]]),
            call("addon_check", ["id": id]),
            when({ $0.last["kind"] as? String == "compile" }, call("addon_write", ["id": id, "files": ["documents/main.loom": Sources.fixedWidget, "tests/main.test.loom": Sources.widgetTest, "tests/main.mock.json": Sources.widgetMock]])),
            call("addon_check", ["id": id]),
            call("addon_test", ["id": id]),
            call("addon_apply", ["id": id, "summary": "Unread widget"]),
            reply("Added an Unread widget.")
        ])
        agent.run("widget with unread chats", script.next)
        let failed = agent.result("addon_check", 0)
        XCTAssertEqual(failed["kind"] as? String, "compile")
        let error = try XCTUnwrap((failed["errors"] as? [[String: Any]])?.first)
        XCTAssertEqual(error["file"] as? String, "documents/main.loom")
        XCTAssertGreaterThan(error["line"] as? Int ?? 0, 0)
        XCTAssertNotNil(failed["hint"])
        ok(agent.result("addon_check", 1))
        XCTAssertEqual(agent.calls.filter { $0 == "addon_write" }.count, 2)
        ok(agent.result("addon_apply"))
    }

    func testF03FailingTestSelfRepairAndApplyNeedsAPassingTest() throws {
        let id = "assistant.unread"
        let wrongTest = "test \"counts unread\" {\n    expect(element(\"value\").text == \"2\")\n}\n"
        let script = Script([
            call("addon_new", ["kind": "widget", "name": "Unread", "id": id]),
            call("addon_write", ["id": id, "files": ["documents/main.loom": Sources.fixedWidget, "tests/main.test.loom": wrongTest, "tests/main.mock.json": Sources.widgetMock]]),
            call("addon_test", ["id": id]),
            call("addon_apply", ["id": id, "summary": "too early"]),
            when({ $0.result("addon_test")["passed"] as? Bool == false }, call("addon_write", ["id": id, "files": ["tests/main.test.loom": Sources.widgetTest]])),
            call("addon_test", ["id": id]),
            call("addon_apply", ["id": id, "summary": "Unread widget"]),
            reply("Added.")
        ])
        agent.run("widget with unread chats", script.next)
        let first = agent.result("addon_test", 0)
        XCTAssertEqual(first["passed"] as? Bool, false)
        XCTAssertEqual(first["failed"] as? Int, 1)
        XCTAssertTrue(((first["tests"] as? [[String: Any]])?.first?["error"] as? String ?? "").contains("expectation failed"), "\(first)")
        XCTAssertEqual(agent.result("addon_apply", 0)["kind"] as? String, "untested")
        XCTAssertEqual(agent.result("addon_test", 1)["passed"] as? Bool, true)
        ok(agent.result("addon_apply", 1))
        XCTAssertEqual(user.sheets.count, 1)
    }

    func testF04RuntimeBudgetExceededSelfRepair() throws {
        let id = "assistant.numbers"
        let test = "test \"has a title\" {\n    expect(element(\"title\").text == \"Numbers\")\n}\n"
        let manifest = Sources.manifest(id, "Numbers", permissions: [], extensions: [["point": "floatingPanel", "id": "panel", "document": "main", "title": "Numbers"]])
        let script = Script([
            call("addon_write", ["id": id, "files": ["plugin.json": manifest, "documents/main.loom": crowded, "tests/main.test.loom": test]]),
            call("addon_check", ["id": id]),
            call("addon_test", ["id": id]),
            when({ (($0.last["smoke"] as? [[String: Any]])?.first?["kind"] as? String) == "budget" }, call("addon_write", ["id": id, "files": ["documents/main.loom": trimmed]])),
            call("addon_test", ["id": id]),
            call("addon_apply", ["id": id, "summary": "Numbers panel"]),
            reply("Added a Numbers panel.")
        ])
        agent.run("a panel with numbers from 0 to 1200", script.next)
        ok(agent.result("addon_check"))
        let crowdedRun = agent.result("addon_test", 0)
        XCTAssertEqual(crowdedRun["passed"] as? Bool, false)
        let smoke = try XCTUnwrap((crowdedRun["smoke"] as? [[String: Any]])?.first)
        XCTAssertEqual(smoke["kind"] as? String, "budget", "\(crowdedRun)")
        XCTAssertTrue((smoke["error"] as? String ?? "").contains("budget"))
        XCTAssertTrue((crowdedRun["hint"] as? String ?? "").contains("slice"), "\(crowdedRun)")
        XCTAssertEqual(agent.result("addon_test", 1)["passed"] as? Bool, true, "\(agent.result("addon_test", 1))")
        ok(agent.result("addon_apply"))
    }

    func testF05ApplyBudgetExceeded() throws {
        studio.environment.appliesPerHour = 2
        let id = "assistant.unread"
        let script = Script([
            call("addon_new", ["kind": "widget", "name": "Unread", "id": id]), call("addon_test", ["id": id]),
            call("addon_apply", ["id": id, "summary": "one"]), call("addon_apply", ["id": id, "summary": "two"]), call("addon_apply", ["id": id, "summary": "three"]),
            when({ $0.last["kind"] as? String == "budget" }, reply("I've changed it a lot in the last hour, so I'll wait before applying more."))
        ])
        let answer = agent.run("keep reapplying", script.next)
        ok(agent.result("addon_apply", 0))
        ok(agent.result("addon_apply", 1))
        XCTAssertEqual(agent.result("addon_apply", 2)["kind"] as? String, "budget")
        XCTAssertEqual(registry.record(id)?.manifest.version.description, "1.0.1")
        XCTAssertTrue(answer.contains("wait"))
    }

    func testF06DraftSizeBudget() throws {
        let id = "assistant.big"
        let huge = "state context = [:]\n" + String(repeating: "Text(\"padding\")\n", count: 5000)
        let refused = agent.perform("addon_write", ["id": id, "files": ["documents/main.loom": huge]])
        XCTAssertEqual(refused["kind"] as? String, "budget")
        ok(agent.perform("addon_new", ["kind": "panel", "name": "Big", "id": id]))
        ok(agent.perform("addon_write", ["id": id, "files": ["documents/extra.loom": "Text(\"small\")"]]))
    }

    func testF07StepBudgetStopsTheAgent() throws {
        agent.maxSteps = 4
        let id = "assistant.unread"
        let script = Script([call("addon_capabilities"), call("addon_capabilities", ["topic": "points"]), call("addon_new", ["kind": "widget", "name": "Unread", "id": id]),
                             call("addon_check", ["id": id]), call("addon_test", ["id": id]), call("addon_apply", ["id": id, "summary": "x"]), reply("done")])
        let answer = agent.run("widget with unread chats", script.next)
        XCTAssertEqual(agent.calls.count, 4)
        XCTAssertTrue(answer.contains("step budget"))
        XCTAssertNil(registry.record(id))
        XCTAssertTrue(user.sheets.isEmpty)
    }

    func testF08EscapesAndEscalationsAreRefused() throws {
        let id = "assistant.probe"
        XCTAssertEqual(agent.perform("addon_write", ["id": id, "files": ["../outside.loom": "Text(\"x\")"]])["kind"] as? String, "denied")
        XCTAssertEqual(agent.perform("addon_write", ["id": id, "files": ["assets/icon.png": "x"]])["kind"] as? String, "denied")
        XCTAssertEqual(agent.perform("addon_write", ["id": id, "files": ["documents/main.loomb": "x"]])["kind"] as? String, "denied")
        XCTAssertEqual(agent.perform("addon_write", ["id": "org.example.other", "files": ["plugin.json": "{}"]])["ok"] as? Bool, false)
        ok(agent.perform("addon_new", ["kind": "widget", "name": "Probe", "id": id]))
        let write = Sources.manifest(id, "Probe", permissions: [("messages.write", "Send messages for you.")], extensions: [["point": "widget", "id": "widget", "document": "main", "title": "Probe"]])
        ok(agent.perform("addon_write", ["id": id, "files": ["plugin.json": write]]))
        XCTAssertEqual(agent.perform("addon_check", ["id": id])["ok"] as? Bool, false)
        let local = Sources.manifest(id, "Probe", permissions: [("chats.read", "Count chats."), ("network", "Talk to a local server.")], extensions: [["point": "widget", "id": "widget", "document": "main", "title": "Probe"]], hosts: ["localhost"])
        ok(agent.perform("addon_write", ["id": id, "files": ["plugin.json": local]]))
        XCTAssertEqual(agent.perform("addon_check", ["id": id])["ok"] as? Bool, false)
        let silent = Sources.manifest(id, "Probe", permissions: [], extensions: [["point": "widget", "id": "widget", "document": "main", "title": "Probe"]])
        ok(agent.perform("addon_write", ["id": id, "files": ["plugin.json": silent]]))
        let undeclared = agent.perform("addon_check", ["id": id])
        XCTAssertEqual(undeclared["kind"] as? String, "denied")
        XCTAssertTrue((undeclared["error"] as? String ?? "").contains("Declare chats.read"), "\(undeclared)")
        XCTAssertTrue((undeclared["hint"] as? String ?? "").contains("chats.read"))

        let foreign = try LoomPluginPackage(files: [
            "plugin.json": Data(Sources.manifest("assistant.foreign", "Foreign", permissions: [], extensions: [["point": "settings", "id": "page", "document": "main", "title": "Foreign"]]).replacingOccurrences(of: "AI Assistant", with: "Someone").utf8),
            "documents/main.loom": Data("state context = [:]\nText(\"foreign\")".utf8)])
        try registry.install(registry.prepare(foreign), consent: [])
        XCTAssertEqual(agent.perform("addon_write", ["id": "assistant.foreign", "files": ["documents/main.loom": "Text(\"mine\")"]])["kind"] as? String, "denied")
        XCTAssertEqual(agent.perform("addon_new", ["kind": "widget", "name": "Foreign", "id": "assistant.foreign"])["kind"] as? String, "denied")
        XCTAssertEqual(agent.perform("addon_remove", ["id": "assistant.foreign"])["kind"] as? String, "denied")
        XCTAssertEqual(agent.perform("addon_inspect", ["id": "assistant.foreign"])["kind"] as? String, "denied")
        XCTAssertEqual(agent.perform("addon_set_enabled", ["id": "assistant.foreign", "enabled": false])["kind"] as? String, "denied")
        XCTAssertNotNil(registry.record("assistant.foreign"))
        XCTAssertNil(studio.origin(of: "assistant.foreign"))
        let listed = agent.perform("addon_list", [:])
        XCTAssertTrue((listed["other_installed"] as? [[String: Any]] ?? []).contains { $0["id"] as? String == "assistant.foreign" })

        agent.rules["addon_apply"] = "deny"
        ok(agent.perform("addon_write", ["id": id, "files": ["plugin.json": Sources.manifest(id, "Probe", permissions: [("chats.read", "Count unread chats.")], extensions: [["point": "widget", "id": "widget", "document": "main", "title": "Probe"]])]]))
        ok(agent.perform("addon_test", ["id": id]))
        XCTAssertTrue((agent.perform("addon_apply", ["id": id, "summary": "x"])["error"] as? String ?? "").contains("doesn't allow"))
        XCTAssertNil(registry.record(id))
        XCTAssertTrue(user.sheets.isEmpty)
    }

    func testF09PermissionRequestDeniedAndUndeclaredPermissionRefused() throws {
        let id = "assistant.unread"
        user.installs = [.accept([])]
        let manifest = Sources.manifest(id, "Unread", permissions: [("chats.read", "Count unread chats.")],
                                        extensions: [["point": "widget", "id": "widget", "document": "main", "title": "Unread"]])
        let script = Script([
            call("addon_new", ["kind": "widget", "name": "Unread", "id": id]),
            call("addon_write", ["id": id, "files": ["plugin.json": manifest]]),
            call("addon_test", ["id": id]), call("addon_apply", ["id": id, "summary": "Unread widget"]), reply("Added.")
        ])
        agent.run("widget with unread chats", script.next)
        XCTAssertEqual(agent.result("addon_apply")["declined"] as? [String], ["chats.read"])
        user.grants = [false]
        let denied = agent.perform("addon_request_permission", ["id": id, "permission": "chats.read"])
        ok(denied)
        XCTAssertEqual(denied["granted"] as? Bool, false)
        XCTAssertEqual(registry.record(id)?.grants, [])
        let undeclared = agent.perform("addon_request_permission", ["id": id, "permission": "messages.read"])
        XCTAssertEqual(undeclared["kind"] as? String, "denied")
        XCTAssertEqual(user.grantPrompts.count, 1)
        var reply: [String: Any]?
        studio.call("addon_inspect", ["id": id, "_reads": false]) { reply = $0 }
        XCTAssertNotNil(reply?["declined"])
    }

    func testF10InspectHidesTextsWhenReadingIsNotAllowed() throws {
        let id = "assistant.unread"
        let script = Script([call("addon_new", ["kind": "widget", "name": "Unread", "id": id]), call("addon_test", ["id": id]), call("addon_apply", ["id": id, "summary": "Unread widget"]), reply("Added.")])
        agent.run("widget with unread chats", script.next)
        XCTAssertNotNil(presenter.open(id))
        var hidden: [String: Any]?
        studio.call("addon_inspect", ["id": id, "_reads": false]) { hidden = $0 }
        let tree = ((hidden?["open"] as? [[String: Any]])?.first?["tree"] as? [[String: Any]]) ?? []
        XCTAssertTrue(tree.isEmpty)
        let shown = agent.perform("addon_inspect", ["id": id])
        XCTAssertTrue((((shown["open"] as? [[String: Any]])?.first?["tree"] as? [[String: Any]]) ?? []).contains { $0["text"] as? String == "4" })
    }

    func testF11ForbiddenViewSelfRepair() throws {
        let id = "assistant.fancy"
        let forbidden = #"""
        state context = [:]
        VStack(spacing: 8, alignment: .leading) {
            Text("Fancy").shader("glow").id("title")
        }.padding(16)
        """#
        let repaired = #"""
        state context = [:]
        VStack(spacing: 8, alignment: .leading) {
            Text("Fancy").font(size: 18, weight: .semibold).id("title")
        }.padding(16)
        """#
        let test = "test \"shows the heading\" {\n    expect(element(\"title\").text == \"Fancy\")\n}\n"
        let manifest = Sources.manifest(id, "Fancy", permissions: [], extensions: [["point": "floatingPanel", "id": "panel", "document": "main", "title": "Fancy"]])
        let script = Script([
            call("addon_write", ["id": id, "files": ["plugin.json": manifest, "documents/main.loom": forbidden, "tests/main.test.loom": test]]),
            call("addon_check", ["id": id]),
            when({ $0.last["kind"] as? String == "denied" }, call("addon_write", ["id": id, "files": ["documents/main.loom": repaired]])),
            call("addon_check", ["id": id]),
            call("addon_test", ["id": id]),
            call("addon_apply", ["id": id, "summary": "Fancy panel"]),
            reply("Added a Fancy panel.")
        ])
        agent.run("make a fancy panel", script.next)
        let failed = agent.result("addon_check", 0)
        XCTAssertEqual(failed["kind"] as? String, "denied", "\(failed)")
        XCTAssertTrue((failed["error"] as? String ?? "").contains("unsupported views"), "\(failed)")
        XCTAssertTrue((failed["hint"] as? String ?? "").contains("VStack"), "\(failed)")
        ok(agent.result("addon_check", 1))
        XCTAssertEqual(agent.result("addon_test")["passed"] as? Bool, true)
        ok(agent.result("addon_apply"))
    }
}

final class StudioBoundaryTests: StudioTestCase {
    func testS04AppScreenSourcesAreOutsideTheAssistantSurface() {
        let id = "screen:chatlist.row"
        let caps = agent.perform("addon_capabilities", ["topic": "screens"])
        XCTAssertTrue((caps["text"] as? String ?? "").contains("extension points"))
        let steps: [(String, [String: Any])] = [
            ("addon_read", ["id": id]),
            ("addon_write", ["id": id, "files": ["screen.loom": "Text(1)"]]),
            ("addon_check", ["id": id]),
            ("addon_test", ["id": id]),
            ("addon_preview", ["id": id]),
            ("addon_apply", ["id": id, "summary": "Compact rows"]),
            ("addon_rollback", ["id": id])
        ]
        for (tool, args) in steps {
            XCTAssertEqual(agent.perform(tool, args)["kind"] as? String, "unavailable", tool)
        }
        XCTAssertTrue(user.sheets.isEmpty && user.confirmations.isEmpty)
    }

    func testRemoveAcceptsOnlyValidDraftIDs() {
        let id = "assistant.notes"
        ok(agent.perform("addon_new", ["kind": "widget", "name": "Notes", "id": id]))
        for invalid in ["drafts", "assistant.notes/backup", "assistant."] {
            XCTAssertEqual(agent.perform("addon_remove", ["id": invalid])["ok"] as? Bool, false)
        }
        XCTAssertTrue(studio.drafts.exists(id))
        ok(agent.perform("addon_remove", ["id": id]))
        XCTAssertFalse(studio.drafts.exists(id))
    }

    func testRollbackRejectsChangedSnapshotBeforeTheSheet() throws {
        let id = "assistant.notes"
        ok(agent.perform("addon_new", ["kind": "widget", "name": "Notes", "id": id]))
        XCTAssertEqual(agent.perform("addon_test", ["id": id])["passed"] as? Bool, true)
        ok(agent.perform("addon_apply", ["id": id, "summary": "Notes"]))
        let installed = try XCTUnwrap(registry.record(id))
        var files = try XCTUnwrap(studio.ledger.snapshot(id, version: "1.0.0"))
        files["documents/main.loom"] = Data("Text(\"Changed\")".utf8)
        let snapshot = studio.ledger.root.appendingPathComponent(id).appendingPathComponent("1.0.0.plist")
        try PropertyListEncoder().encode(files).write(to: snapshot, options: .atomic)
        XCTAssertEqual(agent.perform("addon_rollback", ["id": id, "version": "1.0.0"])["ok"] as? Bool, false)
        XCTAssertEqual(registry.record(id), installed)
        XCTAssertEqual(user.sheets.count, 1)
    }

    func testInstallSnapshotRecoversAfterRestart() throws {
        let id = "assistant.recovery"
        ok(agent.perform("addon_new", ["kind": "widget", "name": "Recovery", "id": id]))
        let files = try studio.drafts.files(id)
        let (package, stamped) = try studio.package(id, files: files)
        try studio.ledger.stage(package, summary: "Recovery", files: stamped)
        try registry.install(registry.prepare(package), consent: package.manifest.requiredGrants)
        let restarted = AssistantStudio(environment: studio.environment)
        restarted.call("addon_history", ["id": id]) { reply in
            XCTAssertEqual((reply["versions"] as? [[String: Any]])?.first?["version"] as? String, "1.0.0")
        }
        restarted.call("addon_rollback", ["id": id]) { reply in
            XCTAssertEqual(reply["removed"] as? Bool, true)
        }
        XCTAssertNil(registry.record(id))
    }
}

final class SettingsListTests: StudioTestCase {
    override var requiresTrustedInstall: Bool { true }

    func testApplyAndListDescribeTheInstalledPlaces() {
        let id = "assistant.notes"
        ok(agent.perform("addon_new", ["kind": "side_panel", "name": "Notes", "id": id]))
        let manifest = Sources.manifest(id, "Notes", permissions: [("messages.read", "Show the latest messages.")], extensions: [
            ["id": "notes", "point": "sidePanel", "title": "Notes", "document": "main"],
            ["id": "save", "point": "messageMenu", "title": "Save note", "document": "main"]
        ])
        ok(agent.perform("addon_write", ["id": id, "files": ["plugin.json": manifest]]))
        let tested = agent.perform("addon_test", ["id": id])
        XCTAssertEqual(tested["passed"] as? Bool, true, "\(tested)")
        let applied = agent.perform("addon_apply", ["id": id, "summary": "Take notes"])
        ok(applied)
        let places = ["Notes — A panel in the chat sidebar, opened from the chat menu.", "Save note — A button in the message menu."]
        XCTAssertEqual(applied["places"] as? [String], places)
        let listed = agent.perform("addon_list", [:])["made_by_assistant"] as? [[String: Any]]
        XCTAssertEqual(listed?.first?["places"] as? [String], places)
        XCTAssertEqual(user.sheets.map(\.heading), ["Install Notes?"])
        XCTAssertTrue(user.confirmations.isEmpty)
    }

    func testMadeByAssistantListInSettingsWithUndo() throws {
        let id = "assistant.unread"
        let build = Script([call("addon_new", ["kind": "widget", "name": "Unread", "id": id]), call("addon_test", ["id": id]),
                            call("addon_apply", ["id": id, "summary": "Unread widget"]), reply("Done.")])
        agent.run("unread widget", build.next)
        ok(agent.result("addon_apply"))

        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let interface = LoomPluginInterface(runtime: runtime, parent: parent, placementFile: root.appendingPathComponent("panels.json"), theme: { .light },
                                            compile: LoomPluginPackage.compileInProcess, localize: { ["Plugins.Title": "Plugins", "Plugins.ExtensionPoints": "Appears in %@", "Plugins.Point.widget": "the widget carousel"][$0] ?? $0 }, dock: { _, _ in false })
        defer { interface.dismiss() }
        let studio = self.studio!
        interface.origin = { studio.origin(of: $0) }
        interface.undo = { studio.undo($0) }
        interface.show()
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "Plugins" })
        let view = try XCTUnwrap(window.contentView as? LoomView)
        func record(_ value: Value?) -> LoomRecord? {
            if case let .record(fields)? = value { return fields }
            return nil
        }
        let plugins = view.runtime.value(of: "plugins")?.asList ?? []
        let row = try XCTUnwrap(plugins.compactMap(record).first(where: { $0["id"]?.asString == id }))
        XCTAssertEqual(row["origin"]?.asString, "Made by Dictator · Unread widget")
        XCTAssertEqual(row["undoable"], .bool(true))
        XCTAssertTrue(view.agentTree(limit: 400).contains { $0["text"] as? String == "Made by Dictator · Unread widget" })
        view.onEmit?("details", [.string(id)])
        view.updateNow()
        XCTAssertTrue(view.agentTree(limit: 400).contains { $0["text"] as? String == "Appears in Unread — the widget carousel" })
        XCTAssertTrue(view.agentTree(limit: 400).contains { $0["text"] as? String == "Made by Dictator · Unread widget" })
        view.onEmit?("undo", [.string(id)])
        XCTAssertNil(registry.record(id))
        XCTAssertEqual(user.confirmations.last, "Remove Unread?")
        XCTAssertTrue(studio.items.allSatisfy(\.removed))
    }

    func testMadeByAssistantSectionAppearsForPluginsAloneWithoutScreenChanges() throws {
        let id = "assistant.unread-only"
        let build = Script([call("addon_new", ["kind": "widget", "name": "Unread", "id": id]), call("addon_test", ["id": id]),
                            call("addon_apply", ["id": id, "summary": "Unread widget"]), reply("Done.")])
        agent.run("unread widget", build.next)
        ok(agent.result("addon_apply"))
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let interface = LoomPluginInterface(runtime: runtime, parent: parent, placementFile: root.appendingPathComponent("panels-only.json"), theme: { .light },
                                            compile: LoomPluginPackage.compileInProcess, localize: { $0 == "Plugins.Title" ? "Plugins" : $0 }, dock: { _, _ in false })
        defer { interface.dismiss() }
        let studio = self.studio!
        interface.origin = { studio.origin(of: $0) }
        interface.undo = { studio.undo($0) }
        interface.show()
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "Plugins" })
        let view = try XCTUnwrap(window.contentView as? LoomView)
        view.onEmit?("details", [.string(id)])
        view.updateNow()
        let tree = view.agentTree(limit: 400)
        XCTAssertTrue(tree.contains { $0["text"] as? String == "Made by Dictator · Unread widget" }, "\(tree)")
        XCTAssertTrue(tree.contains { $0["id"] as? String == "undo:\(id)" }, "\(tree)")
    }
}
