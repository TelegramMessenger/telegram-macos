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
        var editingScreen: String?
        var selection: ((URL?) -> Void)?
        var closes = 0
        var changes: [(written: [String], before: [String: Data], after: [String: Data])] = []

        init(root: URL) throws {
            host = try Host(root: root.appendingPathComponent("installed"))
            projects = LoomDeveloperProjects(root: root)
            runner = LoomDeveloperRunner(projects: projects, compile: LoomPluginPackage.compileInProcess)
            runner.host = host
        }

        func publish() {}
        func load() {}
        func closeWindow() { closes += 1 }
        func recordAssistantChange(_ written: [String], before: [String: Data], after: [String: Data], key: String) { changes.append((written, before, after)) }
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
        let root = URL(fileURLWithPath: FileManager.default.fileExists(atPath: "/private/tmp") ? "/private/tmp" : "/tmp").appendingPathComponent(UUID().uuidString)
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
        bridge = try LoomDeveloperBridgeLibrary(workspace: { [unowned self] _ in self.workspace }, endpoint: endpoint, parse: { data, complete in
            guard !holdingRequests else { return }
            let request = try? JSONDecoder().decode(DeveloperRequest.self, from: data)
            complete(request?.id, request?.method, request?.token, request?.params)
        }, inspectionQueue: worker, compile: LoomPluginPackage.compileInProcess, uptime: { [clock] in clock.now }, schedule: clock.schedule)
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

    private func answered(_ method: String, _ params: [String: String], token: String) throws -> Reply {
        let reply = try send(method, params, token: token)
        worker.sync {}
        drain()
        return reply
    }

    private func pair(_ name: String) throws -> String {
        let reply = try send("pair", ["name": name])
        let ticket = try XCTUnwrap(bridge.pairingRequest?.ticket)
        clock.advance(1)
        bridge.decidePairing(ticket: ticket, decision: .always)
        return try XCTUnwrap(reply.result?["token"] as? String)
    }

    func testSkinToolsRejectLockedUnpairedAndRevokedRequests() throws {
        let token = try pair("Designer")
        XCTAssertEqual(DeveloperMethod.skinMethods.count, 18)
        bridge.isLocked = { true }
        for method in DeveloperMethod.skinMethods {
            var params = Dictionary(uniqueKeysWithValues: method.required.map { ($0, $0 == "version" ? "1" : "example") })
            if method == .skin_set_tokens { params["style"] = "{}" }
            if method == .skin_create { params["brief"] = "example" }
            if method == .skin_import { params = ["source": "example"] }
            XCTAssertEqual(try send(method.rawValue, params, token: token).code, "locked", method.rawValue)
        }
        bridge.isLocked = { false }
        try bridge.remove("Designer")
        for method in DeveloperMethod.skinMethods {
            XCTAssertEqual(try send(method.rawValue).code, "unauthorized")
            XCTAssertEqual(try send(method.rawValue, token: token).code, "unauthorized")
        }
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
            let ticket = try XCTUnwrap(bridge.pairingRequest?.ticket)
            XCTAssertEqual(bridge.pairingRequest?.replacing, true)
            XCTAssertEqual(bridge.pairingRequest?.allowReady, false)
            bridge.decidePairing(ticket: ticket, decision: .allow)
            bridge.decidePairing(ticket: ticket, decision: .always)
            XCTAssertTrue(prompt.rows.isEmpty)
            XCTAssertEqual(try send("pair", ["name": "Other"]).code, "busy")
            bridge.decidePairing(ticket: ticket, decision: .deny)
            XCTAssertEqual(prompt.code, "denied")
            clock.advance(59)
            XCTAssertEqual(try send("pair", ["name": "Other"]).code, "cooldown")
            clock.advance(1)
            if denial == 3 { XCTAssertEqual(try send("pair", ["name": "Other"]).code, "cooldown") }
        }
        bridge.resetDenials()
        let afterReset = try send("pair", ["name": "Other"])
        XCTAssertTrue(afterReset.rows.isEmpty)
        bridge.decidePairing(ticket: try XCTUnwrap(bridge.pairingRequest?.ticket), decision: .deny)
        XCTAssertEqual(afterReset.code, "denied")
        try start()
        let abandoned = try send("pair", ["name": "Tool"])
        let ticket = try XCTUnwrap(bridge.pairingRequest?.ticket)
        clock.advance(110)
        bridge.decidePairing(ticket: ticket, decision: .always)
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
        try bridge.remove("Reviewer")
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
            guard let runner = workspace?.runner else { return }
            if runner.phase == .running || runner.phase == .failed { installed.fulfill() }
        }
        _ = try send("run", ["project": project.key], token: token)
        wait(for: [installed], timeout: 30)
        XCTAssertEqual(workspace.runner.phase, .running, workspace.runner.log.map(\.text).joined(separator: "\n"))
        workspace.runner.onChange = nil
        let first = try XCTUnwrap(workspace.host.registry?.record(project.pluginID))
        XCTAssertTrue(first.grants.contains("chats.read"))
        XCTAssertEqual(workspace.host.reviews.first?.0, "Reviewer via Loom Developer")
        workspace.host.hold = true
        let path = "documents/main.loom"
        let source = try workspace.projects.read(project.key, path: path)
        let write = try answered("write_file", ["project": project.key, "path": path, "text": source.replacingOccurrences(of: "Header(text:", with: "Header(text: \"Updated \" +")], token: token)
        XCTAssertNotNil(write.result)
        let deadline = Date().addingTimeInterval(5)
        while workspace.host.reviews.count < 2 && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertEqual(workspace.host.reviews.count, 2)
        XCTAssertEqual(workspace.host.reviews.last?.0, "Reviewer via Loom Developer")
        XCTAssertTrue(workspace.host.reviews.last?.1.contains("chats.read") == true)
        XCTAssertEqual(workspace.host.registry?.record(project.pluginID)?.digest, first.digest)
        workspace.runner.stop()
    }

    func testCheckRepairsAProjectOnlyWhenAskedAndEveryWriteAnswersWithFindings() throws {
        let token = try pair("Reviewer"), path = "documents/main.loom"
        let key = try XCTUnwrap(send("create_project", ["kind": "plugin", "name": "Checked"], token: token).result?["project"] as? String)
        func answer(_ method: String, _ params: [String: String]) throws -> Reply { try answered(method, params.merging(["project": key]) { own, _ in own }, token: token) }
        let source = try workspace.projects.read(key, path: path) + "\ncomponent Unused() { Text(\"u\") }\n", fading = "VStack { Text(\"a\").keyframes(opacity: [1, 0], duration: 0.2) }\n"
        XCTAssertEqual((try answer("write_file", ["path": path, "text": source]).result?["findings"] as? [Any])?.count, 0)
        let finding = try XCTUnwrap((answer("write_file", ["path": path, "text": fading]).result?["findings"] as? [[String: Any]])?.first)
        XCTAssertEqual([finding["file"] as? String, finding["severity"] as? String], [path, "warning"])
        XCTAssertEqual(finding["repairable"] as? Bool, true)
        XCTAssertEqual(try answer("check", [:]).result?["repairable"] as? Int, 1)
        let shown = try XCTUnwrap(answer("check", ["fix": "true", "dry_run": "true"]).result)
        XCTAssertTrue((shown["diff"] as? String)?.contains("+VStack { Text(\"a\").opacity(0).keyframes") == true, "\(shown)")
        XCTAssertEqual(try workspace.projects.read(key, path: path), fading)
        XCTAssertTrue(workspace.changes.isEmpty)
        XCTAssertEqual((try answer("check", ["fix": "true"]).result?["repaired"] as? [Any])?.count, 1)
        XCTAssertEqual(try workspace.projects.read(key, path: path), fading.replacingOccurrences(of: ".keyframes", with: ".opacity(0).keyframes"))
        XCTAssertEqual(workspace.changes.map(\.written), [[path]])
        XCTAssertEqual(workspace.changes.first?.before[path], Data(fading.utf8))
        XCTAssertEqual(try send("check", ["project": key], token: pair("Other")).code, "scope")
        let broken = try answer("write_file", ["path": path, "text": "VStack {\n    Nope()\n}\n"])
        XCTAssertEqual((broken.result?["findings"] as? [[String: Any]])?.first?["severity"] as? String, "error")
    }

    func testARepairedScreenGoesThroughTheWriteToolWithItsHistory() throws {
        var calls: [(String, [String: Any])] = []
        LoomDeveloperHooks.screenTool = { name, params, completion in
            calls.append((name, params))
            completion(name == "loom_check" ? ["ok": true, "findings": [], "repaired": [["line": 1]], "source": "Text(\"b\")", "diff": "-a\n+b"] : ["ok": true, "version": 2, "canUndo": true])
        }
        defer { LoomDeveloperHooks.screenTool = nil }
        let token = try pair("Claude")
        let shown = try XCTUnwrap(send("check", ["screen": "main.tabbar", "fix": "true", "dry_run": "true"], token: token).result)
        XCTAssertNil(shown["source"])
        XCTAssertEqual(calls.map(\.0), ["loom_check"])
        let repaired = try XCTUnwrap(send("check", ["screen": "main.tabbar", "fix": "true"], token: token).result)
        XCTAssertEqual([repaired["diff"] as? String, (repaired["version"] as? Int).map(String.init)], ["-a\n+b", "2"])
        XCTAssertEqual(calls.last?.0, "loom_write_screen")
        XCTAssertEqual([calls.last?.1["id"] as? String, calls.last?.1["source"] as? String], ["main.tabbar", "Text(\"b\")"])
        (workspace.editingScreen, workspace.dirty) = ("main.tabbar", true)
        XCTAssertEqual(try send("check", ["screen": "main.tabbar", "fix": "true"], token: token).code, "unsaved_changes")
        XCTAssertEqual(calls.last?.0, "loom_check")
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
        try bridge.remove("Claude")
        drain()
        XCTAssertEqual(pendingRevert.code, "unauthorized")
        XCTAssertEqual(try send("list_screens", token: token).code, "unauthorized")

        LoomDeveloperHooks.screenTool = nil
        let other = try pair("Codex")
        XCTAssertEqual(try send("current_screen", token: other).code, "unavailable")
        XCTAssertEqual((try send("docs", ["query": "start"], token: other).rows.first?["result"] as? String)?.isEmpty, false)
    }

    func testLookupsAnswerOffTheMainThreadAndDesignReviewGoesThroughTheScreenHook() throws {
        var calls: [(String, [String: Any])] = []
        LoomDeveloperHooks.screenTool = { name, params, completion in
            calls.append((name, params))
            DispatchQueue.main.async { completion(["ok": true, "id": params["id"] ?? "", "findings": [] as [Any], "images": [["theme": "Day", "width": 380, "base64": "iVBORw=="]]]) }
        }
        defer { LoomDeveloperHooks.screenTool = nil }
        XCTAssertEqual(try send("component", ["name": "EmptyState"]).code, "unauthorized")
        let token = try pair("Claude")
        let component = try answered("component", ["name": "EmptyState"], token: token)
        XCTAssertEqual(component.result?["name"] as? String, "EmptyState")
        XCTAssertTrue((component.result?["signature"] as? String)?.hasPrefix("EmptyState(text: ") == true)
        let kit = try answered("component", ["name": "SettingsPage"], token: token)
        XCTAssertEqual(kit.result?["name"] as? String, "SettingsPage")
        let missing = try answered("component", ["name": "SettingsPag"], token: token)
        XCTAssertTrue((missing.result?["didYouMean"] as? [String])?.contains("SettingsPage") == true)
        let skins = try answered("examples", ["query": "skins"], token: token)
        let recipes = try XCTUnwrap(skins.result?["examples"] as? [[String: String]])
        XCTAssertEqual(recipes.map { $0["title"] ?? "" }, ["Compact desktop", "Airy rounded", "High contrast", "Square bubbles"])
        XCTAssertTrue(recipes.allSatisfy { $0["source"]?.hasPrefix("loom_skin_create ") == true })
        let api = try answered("api", ["query": "navigate.chat", "limit": "3"], token: token)
        XCTAssertEqual((api.result?["functions"] as? [[String: Any]])?.first?["name"] as? String, "navigate.chat")
        let examples = try answered("examples", ["query": ".counter()"], token: token)
        XCTAssertNotNil(examples.result?["examples"] as? [Any])
        XCTAssertTrue(calls.isEmpty)
        let review = try answered("design_review", ["id": "settings.main"], token: token)
        XCTAssertEqual(calls.map(\.0), ["loom_design_review"])
        XCTAssertEqual(calls.first?.1["id"] as? String, "settings.main")
        XCTAssertEqual((review.result?["images"] as? [[String: Any]])?.count, 1)
        XCTAssertNil(review.result?["ok"])
        XCTAssertEqual(try send("design_review", ["id": "../auth.phone"], token: token).code, "invalid_params")
        XCTAssertEqual(calls.count, 1)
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
        XCTAssertNotNil(try answered("write_file", args, token: token).result)
        XCTAssertNil(workspace.runner.runningKey)
        XCTAssertEqual(workspace.host.registry?.record(manual.pluginID)?.enabled, false)
        XCTAssertTrue(workspace.projects.runSettings(manual.key).toolManaged)
        XCTAssertEqual(workspace.projects.access(manual.key), .user)
        XCTAssertEqual(try workspace.projects.read(manual.key, path: "documents/main.loom"), args["text"])
        try workspace.projects.returnToManual(manual.key)
        XCTAssertEqual(try send("read_file", ["project": manual.key, "path": "plugin.json"], token: token).code, "scope")
    }

    private final class Prompt: LoomDeveloperPairingPrompt {
        var request: LoomDeveloperPairingRequest
        let decide: (LoomDeveloperPairingDecision) -> Void
        var dismissed = false
        init(_ request: LoomDeveloperPairingRequest, decide: @escaping (LoomDeveloperPairingDecision) -> Void) {
            self.request = request
            self.decide = decide
        }
        func update(_ request: LoomDeveloperPairingRequest) { self.request = request }
        func dismiss() { dismissed = true }
    }

    private final class AccountHost: LoomDeveloperToolsHost {
        let account = NSObject()
        let workspace: Workspace
        var made = 0
        var prompts: [Prompt] = []
        init(_ workspace: Workspace) { self.workspace = workspace }
        var context: AnyObject? { account }
        func makeWorkspace() -> LoomDeveloperBridgeWorkspace? {
            made += 1
            return workspace
        }
        func presentPairing(_ request: LoomDeveloperPairingRequest, decide: @escaping (LoomDeveloperPairingDecision) -> Void) -> LoomDeveloperPairingPrompt? {
            let prompt = Prompt(request, decide: decide)
            prompts.append(prompt)
            return prompt
        }
    }

    private func makeTools(_ suite: String = UUID().uuidString) -> LoomDeveloperTools {
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let factory = LoomDeveloperTools.BridgeFactory(endpoint: { [endpoint] in endpoint! }, make: { [clock, worker] endpoint, pairings, workspace in
            try LoomDeveloperBridgeLibrary(workspace: workspace, pairings: pairings, endpoint: endpoint, parse: { data, complete in
                let request = try? JSONDecoder().decode(DeveloperRequest.self, from: data)
                complete(request?.id, request?.method, request?.token, request?.params)
            }, inspectionQueue: worker, uptime: { clock.now }, schedule: clock.schedule)
        })
        let tools = LoomDeveloperTools(defaults: defaults, settingKey: "aiTools", factory: factory, available: { true })
        addTeardownBlock { tools.activate(nil) }
        return tools
    }

    private func call(_ method: String, _ params: [String: String] = [:], token: String? = nil, on tools: LoomDeveloperTools) throws -> Reply {
        let reply = Reply()
        let bridge = try XCTUnwrap(tools.bridge)
        bridge.receive(try JSONEncoder().encode(DeveloperRequest(method: method, token: token, params: params))) { reply.rows.append($0) }
        drain()
        return reply
    }

    private func overSocket(_ method: String) -> Result<Any, Error> {
        let done = expectation(description: method)
        var result: Result<Any, Error> = .failure(DeveloperBridgeError("none", ""))
        DispatchQueue.global().async { [endpoint] in
            result = Result { try DeveloperConnection.call(DeveloperRequest(method: method), endpoints: [endpoint!]) }
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return result
    }

    private var socketExists: Bool {
        var info = stat()
        return lstat(endpoint.path, &info) == 0
    }

    func testOpeningTheEditorWithARememberedSkinToolDoesNotStartAListenerWhenDisabled() throws {
        _ = try pair("Designer")
        bridge.stop()
        bridge = nil
        let tools = makeTools()
        tools.activate(AccountHost(workspace))
        XCTAssertEqual(tools.tools.map(\.name), ["Designer"])
        tools.windowOpened(try XCTUnwrap(tools.workspace(create: true)))
        XCTAssertTrue(tools.windowOpen)
        XCTAssertFalse(tools.enabled)
        XCTAssertFalse(socketExists)
        XCTAssertEqual((overSocket("skin_reset").failed as? DeveloperBridgeError)?.code, "unavailable")
        tools.windowClosed(workspace)
        XCTAssertFalse(socketExists)
        XCTAssertEqual((overSocket("skin_list").failed as? DeveloperBridgeError)?.code, "unavailable")
    }

    func testSettingOffMeansNoListener() throws {
        bridge.stop()
        bridge = nil
        let tools = makeTools()
        tools.activate(AccountHost(workspace))
        XCTAssertFalse(tools.enabled)
        XCTAssertNil(tools.bridge)
        XCTAssertFalse(socketExists)
        XCTAssertEqual((overSocket("hello").failed as? DeveloperBridgeError)?.code, "unavailable")
        tools.setEnabled(true)
        XCTAssertTrue(socketExists)
        XCTAssertEqual((try overSocket("hello").get() as? [String: Any])?["version"] as? Int, 1)
        tools.setEnabled(false)
        XCTAssertNil(tools.bridge)
        XCTAssertFalse(socketExists)
        XCTAssertEqual((overSocket("hello").failed as? DeveloperBridgeError)?.code, "unavailable")
        tools.setEnabled(true)
        tools.activate(nil)
        XCTAssertNil(tools.bridge)
        XCTAssertFalse(socketExists)
    }

    func testBridgeRunsWithNoWindowAndPairingAsksThroughTheAppPrompt() throws {
        bridge.stop()
        bridge = nil
        let tools = makeTools()
        let host = AccountHost(workspace)
        tools.setEnabled(true)
        tools.activate(host)
        XCTAssertFalse(tools.windowOpen)
        XCTAssertEqual(host.made, 0)

        let pairing = try call("pair", ["name": "Claude Code"], on: tools)
        let prompt = try XCTUnwrap(host.prompts.last)
        XCTAssertEqual(prompt.request.name, "Claude Code")
        XCTAssertFalse(prompt.request.allowReady)
        prompt.decide(.allow)
        XCTAssertTrue(pairing.rows.isEmpty)
        clock.advance(1)
        XCTAssertTrue(prompt.request.allowReady)
        prompt.decide(.allow)
        let session = try XCTUnwrap(pairing.result?["token"] as? String)
        XCTAssertTrue(prompt.dismissed)
        XCTAssertEqual(tools.tools.map(\.name), ["Claude Code"])
        XCTAssertEqual(tools.tools.first?.remembered, false)

        let created = try call("create_project", ["kind": "plugin", "name": "Headless"], token: session, on: tools)
        XCTAssertNotNil(created.result?["project"] as? String)
        XCTAssertEqual(host.made, 1)
        XCTAssertFalse(tools.windowOpen)

        let always = try call("pair", ["name": "Codex"], on: tools)
        clock.advance(1)
        try XCTUnwrap(host.prompts.last).decide(.always)
        let remembered = try XCTUnwrap(always.result?["token"] as? String)

        let denied = try call("pair", ["name": "Other"], on: tools)
        try XCTUnwrap(host.prompts.last).decide(.deny)
        XCTAssertEqual(denied.code, "denied")
        XCTAssertTrue(try XCTUnwrap(host.prompts.last).dismissed)

        tools.setEnabled(false)
        tools.setEnabled(true)
        XCTAssertEqual(tools.tools.map(\.name), ["Codex"])
        XCTAssertEqual(try call("list_projects", token: session, on: tools).code, "unauthorized")
        XCTAssertNotNil(try call("list_projects", token: remembered, on: tools).rows.first?["result"])
    }

    func testLockRefusesRequestsAndCancelsAPendingPrompt() throws {
        bridge.stop()
        bridge = nil
        let tools = makeTools()
        let host = AccountHost(workspace)
        tools.setEnabled(true)
        tools.activate(host)
        let pending = try call("pair", ["name": "Claude"], on: tools)
        tools.locked = true
        XCTAssertEqual(pending.code, "locked")
        XCTAssertTrue(try XCTUnwrap(host.prompts.last).dismissed)
        XCTAssertEqual(try call("pair", ["name": "Claude"], on: tools).code, "locked")
        XCTAssertEqual(host.prompts.count, 1)
        XCTAssertNotNil(try call("hello", on: tools).rows.first?["result"])
        tools.locked = false
        XCTAssertNil(try call("pair", ["name": "Claude"], on: tools).code)
        XCTAssertEqual(host.prompts.count, 2)
    }

    func testOpeningAndClosingTheWindowKeepsTheSameBridgeAndPairings() throws {
        bridge.stop()
        bridge = nil
        let tools = makeTools()
        let host = AccountHost(workspace)
        tools.setEnabled(true)
        tools.activate(host)
        let running = try XCTUnwrap(tools.bridge)
        let pairing = try call("pair", ["name": "Claude"], on: tools)
        clock.advance(1)
        try XCTUnwrap(host.prompts.last).decide(.allow)
        let token = try XCTUnwrap(pairing.result?["token"] as? String)

        let shown = try XCTUnwrap(tools.workspace(for: host.account))
        XCTAssertTrue(shown === workspace)
        XCTAssertNil(tools.workspace(for: NSObject()))
        tools.windowOpened(shown)
        XCTAssertTrue(tools.windowOpen)
        XCTAssertNotNil(try call("list_projects", token: token, on: tools).rows.first?["result"])
        tools.windowClosed(shown)
        XCTAssertFalse(tools.windowOpen)
        XCTAssertTrue(tools.bridge === running)
        XCTAssertTrue(tools.workspace(create: false) === workspace)
        XCTAssertEqual(host.made, 1)
        tools.windowOpened(shown)
        tools.windowClosed(shown)
        XCTAssertTrue(tools.bridge === running)
        XCTAssertEqual(tools.tools.map(\.name), ["Claude"])
        XCTAssertNotNil(try call("list_projects", token: token, on: tools).rows.first?["result"])

        tools.setEnabled(false)
        XCTAssertNil(tools.workspace(create: false))
        let manual = try XCTUnwrap(tools.workspace(for: host.account))
        tools.windowOpened(manual)
        tools.windowClosed(manual)
        XCTAssertNil(tools.workspace(create: false))
        XCTAssertNil(tools.bridge)
    }

    func testAccountChangeStopsTheBridgeAndDropsTheWorkspace() throws {
        bridge.stop()
        bridge = nil
        let tools = makeTools()
        let first = AccountHost(workspace)
        tools.setEnabled(true)
        tools.activate(first)
        let running = try XCTUnwrap(tools.bridge)
        _ = tools.workspace(create: true)
        let pending = try call("pair", ["name": "Claude"], on: tools)
        tools.activate(first)
        XCTAssertTrue(tools.bridge === running)
        let second = AccountHost(try Workspace(root: endpoint.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("second")))
        tools.activate(second)
        XCTAssertEqual(pending.code, "closed")
        XCTAssertTrue(try XCTUnwrap(first.prompts.last).dismissed)
        XCTAssertNotNil(tools.bridge)
        XCTAssertFalse(tools.bridge === running)
        XCTAssertNil(tools.workspace(create: false))
        XCTAssertNil(tools.workspace(for: first.account))
        XCTAssertTrue(tools.workspace(for: second.account) === second.workspace)
    }

    func testAccountChangeClosesTheWindowOnlyWithoutUnsavedChanges() throws {
        let tools = makeTools()
        for dirty in [true, false] {
            tools.activate(AccountHost(workspace))
            tools.windowOpened(try XCTUnwrap(tools.workspace(create: true)))
            workspace.dirty = dirty
            tools.activate(AccountHost(workspace))
            XCTAssertEqual(workspace.closes, dirty ? 0 : 1)
            XCTAssertFalse(tools.windowOpen)
        }
    }
}

private extension Result {
    var failed: Failure? {
        if case let .failure(error) = self { return error }
        return nil
    }
}
#endif
