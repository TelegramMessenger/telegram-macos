#if !APP_STORE
import AssistantStudio
import LoomCore
import LoomDeveloperBridge
@_spi(LoomPluginTools) import LoomPlugins
import LoomStore
import XCTest
@testable import SettingsUI

final class LoomDeveloperBridgeLibraryTests: XCTestCase {
    private final class Host: LoomDeveloperRunHost {
        var registry: LoomPluginRegistry?
        var reviews: [(String, Set<String>)] = []
        var hold = false
        init(root: URL) throws {
            let store = LoomStore(backend: LoomStoreMemoryBackend())
            registry = try LoomPluginRegistry(root: root, store: { store })
        }
        func install(_ plan: LoomPluginInstall, access: LoomDeveloperAccess, attribution: String, completion: @escaping (Result<Set<String>, Error>) -> Void) {
            if access == .user {
                reviews.append((attribution, plan.added))
                if hold { return }
                completion(Result { try XCTUnwrap(registry).install(plan, consent: plan.added); return plan.added })
            } else { completion(Result { try XCTUnwrap(registry).installDevelopment(plan, trust: plan.package.trust) }) }
        }
        func open(_ pluginID: String) -> [String] { [] }
        func close(_ pluginID: String) {}
    }

    private final class Workspace: LoomDeveloperBridgeWorkspace {
        let projects: LoomDeveloperProjects
        let runner: LoomDeveloperRunner
        let host: Host
        var key: String?
        var dirty = false
        var path = "plugin.json"
        var notice = ""
        var editingScreen: String?
        var selection: ((URL?) -> Void)?

        init(root: URL) throws {
            host = try Host(root: root.appendingPathComponent("installed"))
            projects = LoomDeveloperProjects(root: root)
            runner = LoomDeveloperRunner(projects: projects, compile: LoomPluginPackage.compileInProcess)
            runner.host = host
        }

        func publish() {}
        func load() {}
        func open(_ key: String, check: Bool) { self.key = key }
        func chooseToolFolder(_ url: URL, completion: @escaping (URL?) -> Void) throws -> () -> Void {
            selection = completion
            return { [weak self] in self?.selection = nil }
        }
    }

    private final class Clock {
        var now = 0.0
        var events: [(Double, () -> Void)] = []
        func schedule(_ delay: Double, _ action: @escaping () -> Void) { events.append((now + delay, action)) }
        func advance(_ seconds: Double) {
            now += seconds
            let ready = events.filter { $0.0 <= now }
            events.removeAll { $0.0 <= now }
            for event in ready { event.1() }
        }
    }

    private final class Reply {
        var rows: [[String: Any]] = []
        var code: String? { (rows.first?["error"] as? [String: String])?["code"] }
        var result: [String: Any]? { rows.first?["result"] as? [String: Any] }
    }

    private let clock = Clock()
    private let worker = DispatchQueue(label: "bridge.test.inspection")
    private var endpoint: URL!
    private var workspace: Workspace!
    private var bridge: LoomDeveloperBridgeLibrary!

    override func setUpWithError() throws {
        let root = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        endpoint = root.appendingPathComponent("bridge/s")
        LoomPluginMetadata.installDeveloperFixtureParser { try XCTUnwrap(JSONSerialization.jsonObject(with: $0) as? [String: Any]) }
        addTeardownBlock { LoomPluginMetadata.installDeveloperFixtureParser(nil) }
        workspace = try Workspace(root: root.appendingPathComponent("workspace"))
        try start()
    }

    override func tearDown() { bridge?.stop() }

    private func start(holdingRequests: Bool = false) throws {
        bridge?.stop()
        bridge = try LoomDeveloperBridgeLibrary(workspace: workspace, endpoint: endpoint, parse: { data, complete in
            guard !holdingRequests else { return }
            let request = try? JSONDecoder().decode(DeveloperRequest.self, from: data)
            complete(request?.id, request?.method, request?.token, request?.params)
        }, inspectionQueue: worker, uptime: { [clock] in clock.now }, schedule: clock.schedule)
    }

    private func drain() {
        let turn = expectation(description: "main queue")
        DispatchQueue.main.async { turn.fulfill() }
        wait(for: [turn], timeout: 2)
    }

    private func send(_ method: String, _ params: [String: String] = [:], token: String? = nil) throws -> Reply {
        let reply = Reply()
        let bytes = try JSONEncoder().encode(DeveloperRequest(method: method, token: token, params: params))
        bridge.receive(bytes) { reply.rows.append($0) }
        drain()
        return reply
    }

    private func field(_ key: String) -> Value? {
        guard case let .record(state) = bridge.state else { return nil }
        return state[key]
    }

    private func pair(_ name: String) throws -> String {
        let reply = try send("pair", ["name": name])
        let ticket = try XCTUnwrap(field("ticket")?.asString)
        clock.advance(1)
        bridge.decidePairing(ticket: ticket, allowed: true)
        return try XCTUnwrap(reply.result?["token"] as? String)
    }

    func testPendingLimitAndRequestDeadlineReplyOnlyOnce() throws {
        try start(holdingRequests: true)
        let pending = try (0..<4).map { _ in try send("hello") }
        XCTAssertEqual(try send("hello").code, "busy")
        clock.advance(119)
        XCTAssertTrue(pending.allSatisfy { $0.rows.isEmpty })
        clock.advance(1)
        XCTAssertEqual(pending.compactMap(\.code), Array(repeating: "timeout", count: 4))
        let next = try send("hello")
        XCTAssertTrue(next.rows.isEmpty)
        bridge.stop()
        clock.advance(120)
        XCTAssertEqual(next.code, "closed")
        XCTAssertTrue((pending + [next]).allSatisfy { $0.rows.count == 1 })
    }

    func testPairingDelayCooldownWindowResetAndReplacement() throws {
        let first = try pair("Tool")
        for denial in 1...3 {
            let prompt = try send("pair", ["name": "Tool"])
            let ticket = try XCTUnwrap(field("ticket")?.asString)
            XCTAssertEqual(field("replacing"), .bool(true))
            XCTAssertEqual(field("allowReady"), .bool(false))
            bridge.decidePairing(ticket: ticket, allowed: true)
            XCTAssertTrue(prompt.rows.isEmpty)
            XCTAssertEqual(try send("pair", ["name": "Other"]).code, "busy")
            bridge.decidePairing(ticket: ticket, allowed: false)
            XCTAssertEqual(prompt.code, "denied")
            clock.advance(59)
            XCTAssertEqual(try send("pair", ["name": "Other"]).code, "cooldown")
            clock.advance(1)
            if denial == 3 { XCTAssertEqual(try send("pair", ["name": "Other"]).code, "cooldown") }
        }
        try start()
        let abandoned = try send("pair", ["name": "Tool"])
        let ticket = try XCTUnwrap(field("ticket")?.asString)
        clock.advance(110)
        bridge.decidePairing(ticket: ticket, allowed: true)
        XCTAssertEqual(abandoned.code, "timeout")
        XCTAssertEqual(abandoned.rows.count, 1)
        let replacement = try pair("Tool")
        XCTAssertNotEqual(first, replacement)
        XCTAssertEqual(try send("list_projects", token: first).code, "unauthorized")
    }

    func testRevocationWhileFolderSelectionAndInspectionArePending() throws {
        let token = try pair("Reviewer")
        let created = try send("create_project", ["kind": "plugin", "name": "Example"], token: token)
        let key = try XCTUnwrap(created.result?["project"] as? String)
        let project = try workspace.projects.create(kind: "empty", name: "Manual")
        let folder = try send("open_folder", ["path": project.key], token: token)
        XCTAssertEqual(try send("pair", ["name": "Other"]).code, "busy")
        worker.suspend()
        let inspection = try send("diagnostics", ["project": key], token: token)
        let busy = try send("tree", ["project": key], token: token)
        bridge.remove("Reviewer")
        workspace.selection?(project.folder)
        worker.resume()
        XCTAssertEqual(busy.code, "busy")
        XCTAssertEqual(folder.code, "unauthorized")
        XCTAssertFalse(workspace.projects.runSettings(project.key).toolManaged)
        worker.sync {}
        drain()
        XCTAssertEqual(inspection.code, "unauthorized")
        XCTAssertEqual(inspection.rows.count, 1)
    }

    func testToolReloadOfSensitiveCodeRequiresAttributedConsent() throws {
        let token = try pair("Reviewer")
        let project = try workspace.projects.create(kind: "panel", name: "Reviewed")
        let open = try send("open_folder", ["path": project.key], token: token)
        workspace.selection?(project.folder)
        XCTAssertNotNil(open.result)
        let installed = expectation(description: "tool plugin installed")
        workspace.runner.onChange = { [weak workspace] in
            if workspace?.runner.phase == .running { installed.fulfill() }
        }
        _ = try send("run", ["project": project.key], token: token)
        wait(for: [installed], timeout: 5)
        workspace.runner.onChange = nil
        let first = try XCTUnwrap(workspace.host.registry?.record(project.pluginID))
        XCTAssertTrue(first.grants.contains("chats.read"))
        XCTAssertEqual(workspace.host.reviews.first?.0, "Reviewer via Loom Developer")
        workspace.host.hold = true
        let path = "documents/main.loom"
        let source = try workspace.projects.read(project.key, path: path)
        let write = try send("write_file", ["project": project.key, "path": path, "text": source.replacingOccurrences(of: "Header(text:", with: "Header(text: \"Updated \" +")], token: token)
        XCTAssertNotNil(write.result)
        let deadline = Date().addingTimeInterval(5)
        while workspace.host.reviews.count < 2 && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertEqual(workspace.host.reviews.count, 2)
        XCTAssertEqual(workspace.host.reviews.last?.0, "Reviewer via Loom Developer")
        XCTAssertTrue(workspace.host.reviews.last?.1.contains("chats.read") == true)
        XCTAssertEqual(workspace.host.registry?.record(project.pluginID)?.digest, first.digest)
        workspace.runner.stop()
    }

    func testScreenToolsReachTheSharedScreenActionsAfterPairing() throws {
        var calls: [(String, [String: Any])] = []
        var results: [String: [String: Any]] = [:]
        LoomDeveloperHooks.screenTool = { name, params, completion in
            calls.append((name, params))
            DispatchQueue.main.async { completion(results[name] ?? ["ok": true]) }
        }
        defer { LoomDeveloperHooks.screenTool = nil }
        XCTAssertEqual(try send("list_screens").code, "unauthorized")
        XCTAssertEqual(try send("edit_screen", ["id": "main.tabbar", "edits": "[]"]).code, "unauthorized")
        XCTAssertTrue(calls.isEmpty)
        let token = try pair("Claude")

        results["loom_list_screens"] = ["ok": true, "screens": [["id": "main.tabbar", "origin": "bundled"]]]
        let listed = try send("list_screens", token: token)
        drain()
        XCTAssertEqual((listed.result?["screens"] as? [[String: String]])?.first?["id"], "main.tabbar")
        XCTAssertNil(listed.result?["ok"])

        results["loom_edit_screen"] = ["ok": true, "diff": "-a\n+b", "version": 1, "versions": 2, "canUndo": true, "canRedo": false]
        let edits = #"[{"old":"func shownTabs(items) = items","new":"func shownTabs(items) = filter(items, tab => tab.id != \"contacts\")"}]"#
        let edited = try send("edit_screen", ["id": "main.tabbar", "edits": edits, "request": "hide contacts", "dry_run": "false"], token: token)
        drain()
        XCTAssertEqual(edited.result?["version"] as? Int, 1)
        XCTAssertEqual(edited.result?["canUndo"] as? Bool, true)
        let editCall = try XCTUnwrap(calls.last)
        XCTAssertEqual(editCall.0, "loom_edit_screen")
        XCTAssertEqual(editCall.1["apply"] as? Bool, true)
        XCTAssertEqual(editCall.1["dry_run"] as? Bool, false)
        XCTAssertEqual(editCall.1["request"] as? String, "hide contacts")
        let sent = try XCTUnwrap(editCall.1["edits"] as? [[String: Any]])
        XCTAssertEqual(sent.first?["old"] as? String, "func shownTabs(items) = items")
        XCTAssertEqual(sent.first?["new"] as? String, "func shownTabs(items) = filter(items, tab => tab.id != \"contacts\")")

        _ = try send("undo", ["id": "main.tabbar", "steps": "2"], token: token)
        _ = try send("goto", ["id": "components", "version": "0"], token: token)
        drain()
        XCTAssertEqual(calls.suffix(2).map(\.0), ["loom_undo", "loom_goto"])
        XCTAssertEqual(calls.suffix(2).first?.1["steps"] as? Int, 2)
        XCTAssertEqual(calls.last?.1["version"] as? Int, 0)
        XCTAssertNil(calls.last?.1["apply"])

        results["loom_write_screen"] = ["ok": false, "error": "auth.phone is a locked screen"]
        let refused = try send("write_screen", ["id": "auth.phone", "source": "Text(\"x\")"], token: token)
        drain()
        XCTAssertEqual(refused.code, "screen_refused")

        for bad in [#"{"old":"a"}"#, #"[{"old":1}]"#, #"[{"old":"a","new":"b","extra":"c"}]"#, "[]", "nope"] {
            let count = calls.count
            XCTAssertEqual(try send("edit_screen", ["id": "main.tabbar", "edits": bad], token: token).code, "invalid_params", bad)
            XCTAssertEqual(calls.count, count)
        }

        workspace.editingScreen = "main.tabbar"
        workspace.dirty = true
        XCTAssertEqual(try send("revert_screen", ["id": "main.tabbar"], token: token).code, "unsaved_changes")
        XCTAssertNotEqual(try send("read_screen", ["id": "main.tabbar"], token: token).code, "unsaved_changes")
        workspace.dirty = false
        drain()

        let pendingRevert = try send("revert_screen", ["id": "main.tabbar"], token: token)
        bridge.remove("Claude")
        drain()
        XCTAssertEqual(pendingRevert.code, "unauthorized")
        XCTAssertEqual(try send("list_screens", token: token).code, "unauthorized")

        LoomDeveloperHooks.screenTool = nil
        let other = try pair("Codex")
        XCTAssertEqual(try send("current_screen", token: other).code, "unavailable")
        XCTAssertEqual((try send("docs", ["query": "start"], token: other).rows.first?["result"] as? String)?.isEmpty, false)
    }

    func testManualRunRequiresFolderApprovalBeforeToolMutation() throws {
        let token = try pair("Editor")
        let other = try pair("Other")
        let manual = try workspace.projects.create(kind: "empty", name: "Manual")
        let args = ["project": manual.key, "path": "documents/main.loom", "text": "Text(\"ok\")"]
        let started = expectation(description: "manual plugin running")
        workspace.runner.onChange = { [weak workspace] in
            if workspace?.runner.phase == .running { started.fulfill() }
        }
        workspace.runner.run(manual.key)
        wait(for: [started], timeout: 5)
        workspace.runner.onChange = nil
        XCTAssertEqual(workspace.host.registry?.record(manual.pluginID)?.enabled, true)
        XCTAssertEqual(try send("write_file", args, token: token).code, "scope")
        XCTAssertEqual(workspace.runner.runningKey, manual.key)
        let folder = try send("open_folder", ["path": manual.key], token: token)
        workspace.selection?(manual.folder)
        XCTAssertEqual(folder.result?["project"] as? String, manual.key)
        XCTAssertEqual(workspace.runner.runningKey, manual.key)
        XCTAssertEqual(try send("write_file", args, token: other).code, "scope")
        XCTAssertNotNil(try send("write_file", args, token: token).result)
        XCTAssertNil(workspace.runner.runningKey)
        XCTAssertEqual(workspace.host.registry?.record(manual.pluginID)?.enabled, false)
        XCTAssertTrue(workspace.projects.runSettings(manual.key).toolManaged)
        XCTAssertEqual(workspace.projects.access(manual.key), .user)
        XCTAssertEqual(try workspace.projects.read(manual.key, path: "documents/main.loom"), args["text"])
        try workspace.projects.returnToManual(manual.key)
        XCTAssertEqual(try send("read_file", ["project": manual.key, "path": "plugin.json"], token: token).code, "scope")
    }
}
#endif
