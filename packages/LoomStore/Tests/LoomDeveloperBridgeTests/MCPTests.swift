import DeveloperSocket
import Foundation
import XCTest
import LoomDeveloperBridge
@testable import LoomDeveloperClient

private final class BridgeHarness {
    let root: URL = {
        #if os(macOS)
        return URL(fileURLWithPath: "/private/tmp").appendingPathComponent("loom-" + UUID().uuidString)
        #else
        return FileManager.default.temporaryDirectory.appendingPathComponent("loom-" + UUID().uuidString)
        #endif
    }()
    let url: URL, cli: URL, pairs: DeveloperPairings, mcp: DeveloperMCP
    var calls: [String] = [], received: [(String, [String: String])] = []
    private var listener: DeveloperListener!

    init(remember: Bool = true, clientName: String? = "Test MCP", failWith: String? = nil,
         handle: @escaping (DeveloperMethod, DeveloperRequest) throws -> Any = { method, _ in method == .list_projects ? [["project": "example"]] : [] }) throws {
        url = root.appendingPathComponent("bridge/s"); cli = root.appendingPathComponent("cli")
        pairs = try DeveloperPairings(folder: DeveloperDirectory.privateFolder(url.deletingLastPathComponent()))
        mcp = DeveloperMCP(client: DeveloperClient(directory: cli, endpoints: [url]))
        listener = try DeveloperListener(url: url) { [weak self] bytes, reply in
            guard let self else { return }
            if let failWith {
                self.calls.append(failWith)
                return reply(DeveloperWire.failure(id: nil, DeveloperBridgeError(failWith, "Pairing refused.")))
            }
            do {
                let req = try JSONDecoder().decode(DeveloperRequest.self, from: bytes)
                self.calls.append(req.method)
                let method = try self.pairs.authorize(req)
                if method == .pair { return reply(DeveloperWire.response(id: req.id, result: ["token": try self.pairs.allow(req.params["name"]!, remember: remember)])) }
                self.received.append((req.method, req.params))
                reply(DeveloperWire.response(id: req.id, result: try handle(method, req)))
            } catch { reply(DeveloperWire.failure(id: nil, error)) }
        }
        if let clientName {
            _ = mcp.respond(Data(#"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-11-25","clientInfo":{"name":"\#(clientName)"}}}"#.utf8))
        }
    }

    deinit { listener?.stop(); try? FileManager.default.removeItem(at: root) }

    func tools() -> [String: [String: Any]] {
        let list = (mcp.respond(Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#.utf8))?["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
        return Dictionary(uniqueKeysWithValues: list.compactMap { t in (t["name"] as? String).map { ($0, t) } })
    }

    func call(_ test: XCTestCase, _ name: String, _ arguments: String = "{}") -> [String: Any]? {
        let done = test.expectation(description: name)
        var reply: [String: Any]?
        DispatchQueue.global().async {
            reply = self.mcp.respond(Data(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"\#(name)","arguments":\#(arguments)}}"#.utf8))
            done.fulfill()
        }
        test.wait(for: [done], timeout: 5)
        return reply
    }

    static func content(_ reply: [String: Any]?) -> [[String: Any]] { (reply?["result"] as? [String: Any])?["content"] as? [[String: Any]] ?? [] }
}

final class MCPTests: XCTestCase {
    func testMalformedRequestsDoNotReachTools() {
        let mcp = DeveloperMCP()
        func code(_ json: String) -> Int? { (mcp.respond(Data(json.utf8))?["error"] as? [String: Any])?["code"] as? Int }
        XCTAssertEqual(code("{"), -32700); XCTAssertEqual(code("[]"), -32600)
        for id in ["null", "false", "{}"] { XCTAssertEqual(code(#"{"jsonrpc":"2.0","id":\#(id),"method":"ping"}"#), -32600) }
        XCTAssertEqual(code(#"{"jsonrpc":"2.0","id":0,"method":"tools/list"}"#), -32601)
        let initReq = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}"#
        XCTAssertNil(code(initReq)); XCTAssertEqual(code(initReq), -32602)
        for (name, args) in [("loom_pair", "{}"), ("loom_logs", #"{"project":"p","since":true}"#), ("loom_read_file", #"{"path":1}"#)] {
            XCTAssertEqual(code(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"\#(name)","arguments":\#(args)}}"#), -32602)
        }
    }

    func testPairingDenialSessionRenewalAndCLIBoundary() throws {
        for code in ["denied", "timeout", "cooldown"] {
            let h = try BridgeHarness(failWith: code)
            for _ in 0..<2 { XCTAssertTrue((BridgeHarness.content(h.call(self, "loom_list_projects")).first?["text"] as? String)?.contains("loom dev pair") == true) }
            XCTAssertEqual(h.calls.count, 1)
        }
        let session = try BridgeHarness(remember: false, clientName: "Claude Code")
        let text = { BridgeHarness.content(session.call(self, "loom_list_projects")).first?["text"] as? String }
        XCTAssertEqual(text(), "[{\"project\":\"example\"}]"); XCTAssertEqual(text(), "[{\"project\":\"example\"}]")
        session.pairs.endSession()
        XCTAssertEqual(text(), "[{\"project\":\"example\"}]")
        XCTAssertEqual(session.calls, ["pair", "list_projects", "list_projects", "list_projects", "pair", "list_projects"])
        XCTAssertEqual(session.pairs.tools.map(\.name), ["Claude Code"])

        let cliH = try BridgeHarness(remember: false, clientName: nil), done = expectation(description: "cli")
        let client = DeveloperClient(name: "CLI", directory: cliH.cli, endpoints: [cliH.url])
        var outcome: [String] = []
        DispatchQueue.global().async {
            do {
                _ = try client.pair("CLI"); _ = try client.call(.list_projects, params: [:]); outcome.append("listed")
                DispatchQueue.main.sync { cliH.pairs.endSession() }
                _ = try client.call(.list_projects, params: [:]); outcome.append("listed")
            } catch { outcome.append((error as? DeveloperBridgeError)?.code ?? "\(error)") }
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(outcome, ["listed", "unauthorized"]); XCTAssertEqual(cliH.calls, ["pair", "list_projects", "list_projects"])
    }

    func testScreenLookupAndDesignReviewToolsRoundTrip() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]).base64EncodedString()
        let h = try BridgeHarness(clientName: "Tools Test") { method, req in
            switch method {
            case .design_review:
                return ["id": req.params["id"]!, "rendered": [["layout": [["rule": "alignment"]]]], "findings": [["rule": "bounce", "line": 3]],
                        "images": [["theme": "Day", "width": 380, "base64": png], ["theme": "Night", "width": 380, "base64": png]]] as [String: Any]
            case .component: return ["name": req.params["name"]!, "signature": "EmptyState(text: \"\")"]
            case .examples, .api: return ["query": req.params["query"]!, "examples": [] as [Any]] as [String: Any]
            default: return ["transaction": ["passed": true], "version": 1, "versions": 2, "canUndo": true, "canRedo": false, "diff": "-a\n+b"] as [String: Any]
            }
        }
        let tools = h.tools()
        for method in DeveloperMethod.screenMethods { XCTAssertNotNil(tools["loom_" + method.rawValue], method.rawValue) }
        func schema(_ name: String) -> [String: Any]? { tools[name]?["inputSchema"] as? [String: Any] }
        let edit = schema("loom_edit_screen")?["properties"] as? [String: Any]
        XCTAssertEqual((edit?["edits"] as? [String: Any])?["type"] as? String, "array")
        XCTAssertEqual((edit?["dry_run"] as? [String: Any])?["type"] as? String, "boolean")
        XCTAssertTrue((tools["loom_docs"]?["description"] as? String)?.contains("pageInset") == true)
        for (name, req) in [("loom_examples", ["query"]), ("loom_api", ["query"]), ("loom_component", ["name"]), ("loom_design_review", ["id"])] {
            XCTAssertEqual(schema(name)?["required"] as? [String], req, name)
            XCTAssertGreaterThan((tools[name]?["description"] as? String)?.count ?? 0, 80, name)
        }
        let limit = (schema("loom_examples")?["properties"] as? [String: Any])?["limit"] as? [String: Any]
        XCTAssertEqual(limit?["type"] as? String, "integer"); XCTAssertEqual(limit?["maximum"] as? Int, 40)

        let installed = h.call(self, "loom_edit_screen", #"{"id":"main.tabbar","edits":[{"old":"a","new":"b"}],"request":"hide contacts","dry_run":false}"#)
        for flag in ["canUndo", "passed"] { XCTAssertTrue((BridgeHarness.content(installed).first?["text"] as? String)?.contains("\"\(flag)\":true") == true) }
        _ = h.call(self, "loom_undo", #"{"id":"main.tabbar","steps":2}"#); _ = h.call(self, "loom_goto", #"{"id":"components","version":0}"#)
        _ = h.call(self, "loom_list_screens")
        XCTAssertTrue((BridgeHarness.content(h.call(self, "loom_examples", #"{"query":".counter()","limit":5}"#)).first?["text"] as? String)?.contains("\".counter()\"") == true)
        _ = h.call(self, "loom_component", #"{"name":"EmptyState"}"#); _ = h.call(self, "loom_api", #"{"query":"open a chat"}"#)
        let review = BridgeHarness.content(h.call(self, "loom_design_review", #"{"id":"settings.main"}"#))
        XCTAssertEqual(review.map { $0["type"] as? String ?? "" }, ["text", "image", "image"])
        XCTAssertFalse((review.first?["text"] as? String)?.contains("base64") ?? true)
        for rule in ["alignment", "bounce"] { XCTAssertTrue((review.first?["text"] as? String)?.contains("\"rule\":\"\(rule)\"") == true) }
        XCTAssertEqual(review.last?["mimeType"] as? String, "image/png"); XCTAssertEqual(review.last?["data"] as? String, png)
        XCTAssertEqual(h.received.map(\.0), ["edit_screen", "undo", "goto", "list_screens", "examples", "component", "api", "design_review"])
        XCTAssertEqual(h.received[0].1, ["id": "main.tabbar", "edits": #"[{"new":"b","old":"a"}]"#, "request": "hide contacts", "dry_run": "false"])
        XCTAssertEqual(h.received[1].1, ["id": "main.tabbar", "steps": "2"]); XCTAssertEqual(h.received[2].1, ["id": "components", "version": "0"])
        XCTAssertEqual(h.received[4].1, ["query": ".counter()", "limit": "5"]); XCTAssertEqual(h.received[5].1, ["name": "EmptyState"])
        XCTAssertEqual(h.received[7].1, ["id": "settings.main"])
        for (name, args) in [("loom_undo", #"{"id":"main.tabbar","steps":1.5}"#), ("loom_undo", #"{"id":"main.tabbar","steps":true}"#),
                             ("loom_edit_screen", #"{"id":"main.tabbar","edits":[{"old":1}]}"#), ("loom_edit_screen", #"{"id":"x","edits":"[]","dry_run":"yes"}"#),
                             ("loom_undo", #"{"id":"main.tabbar","steps":2000000}"#), ("loom_examples", #"{"query":"x","limit":1.5}"#)] {
            XCTAssertEqual((h.call(self, name, args)?["error"] as? [String: Any])?["code"] as? Int, -32602, args)
        }
        for (name, args) in [("loom_read_screen", #"{"id":"../auth.phone"}"#), ("loom_goto", #"{"id":"main.tabbar"}"#), ("loom_write_components", #"{"source":""}"#),
                             ("loom_examples", #"{"query":"x","limit":41}"#), ("loom_design_review", #"{"id":"../auth.phone"}"#), ("loom_component", #"{}"#)] {
            XCTAssertEqual((h.call(self, name, args)?["result"] as? [String: Any])?["isError"] as? Bool, true, args)
        }
        XCTAssertEqual(h.received.count, 8)
        for (name, args) in [("loom_skin_history", #"{"skin":"desk"}"#), ("loom_skin_undo", #"{"skin":"desk","steps":2}"#), ("loom_skin_redo", #"{"skin":"desk"}"#), ("loom_skin_goto", #"{"skin":"desk","version":0}"#), ("loom_task", #"{"screen":"s","goal":"fix spacing","budget":2,"tokens":1000,"dry_run":true}"#), ("loom_contract_test", #"{"component":"PromptFieldFrame","skin":"builtin"}"#), ("loom_previews", #"{"screen":"s","variants":[{"theme":"both","width":340}]}"#), ("loom_ast", #"{"id":"s","edits":[{"op":"wrap","element":"name","container":"VStack"}],"dry_run":true}"#), ("loom_record_start", #"{"screen":"s","mode":"mock","seconds":2}"#), ("loom_record_stop", #"{"screen":"s","discard":true}"#), ("loom_replay", #"{"screen":"s","step":0,"anonymize":true}"#), ("loom_step", #"{"screen":"s","direction":"back"}"#), ("loom_graph", #"{"query":"input.text","offset":0}"#), ("loom_budget", #"{"screen":"s"}"#), ("loom_query", #"{"screen":"s","selector":"truncated"}"#), ("loom_diff", #"{"id":"s","version":0,"to":1,"points":2}"#), ("loom_goto", #"{"id":"s","version":0,"element":"title","property":"frame"}"#), ("loom_why", #"{"screen":"s","element":"title","question":"why here","tokens":600}"#), ("loom_tree", #"{"screen":"s","width":360}"#), ("loom_inspect_app", #"{"app":"demo","element":"title"}"#), ("loom_check", #"{"screen":"s","fix":true,"dry_run":true}"#)] {
            _ = h.call(self, name, args)
            XCTAssertEqual(h.received.last?.0, String(name.dropFirst(5)))
        }
    }

    func testCommandFieldsAndWireParameterValidation() throws {
        let (method, params) = try DeveloperCLI.arguments(["screen", "undo", "s", "2"], flags: [])
        XCTAssertEqual(method, .undo); XCTAssertEqual(params, ["id": "s", "steps": "2"])
        XCTAssertEqual(try DeveloperCLI.arguments(["screen", "review", "s", "dir"], flags: []).1, ["id": "s"])
        for command in ["edit", "undo"] { XCTAssertThrowsError(try DeveloperCLI.arguments(["screen", command, "s"], flags: ["--dry-run"])) }
        for (words, target) in [("check p", "project"), ("check screen s", "screen"), ("check app a", "app"), ("check skin d", "skin")] {
            let words = words.split(separator: " ").map(String.init), (method, params) = try DeveloperCLI.arguments(words, flags: ["--fix", "--dry-run"])
            XCTAssertEqual(method, .check); XCTAssertEqual(params, [target: words.last, "fix": "true", "dry_run": "true"].compactMapValues { $0 })
        }
        let valid: [(DeveloperMethod, [String: String])] = [
            (.edit_screen, ["id": "main.tabbar", "edits": "[]", "request": "r", "dry_run": "true"]), (.history, ["id": "components"]), (.list_screens, [:]),
            (.write_screen, ["id": "settings.main", "source": String(repeating: "a", count: 300_000)]), (.component, ["name": ".Card()"]),
            (.examples, ["query": "transition(\"softGrow", "limit": "40"]), (.list_apps, [:]),
            (.create_app, ["app": "chats-glance", "title": "Chats Glance", "permissions": "chats.read"]), (.write_app, ["app": "my.app2", "source": "Text(\"Hi\")"]),
            (.create_app, ["app": "abc", "title": "A", "icon": String(repeating: "A", count: DeveloperMethod.appIconLimit)]),
            (.skin_create, ["brief": "airy mint"]), (.skin_create, ["skin": "violet", "template": "desktop-base"]),
            (.skin_create, ["template": "empty", "brief": "violet"]), (.skin_screenshot, ["skin": "desk", "screens": "settings.root,drawer"]),
            (.skin_override, ["skin": "desk", "component": "Row", "source": ""]), (.skin_set_tokens, ["skin": "desk", "theme": #"{"icons":{}}"#]),
            (.skin_contracts, [:]), (.skin_contracts, ["query": "bubble", "skin": "desk"]), (.skin_delete, ["skin": "desk"]),
            (.check, ["project": "/p", "fix": "true", "dry_run": "true"]), (.check, ["screen": "main.tabbar"]), (.skin_import, ["files": "{\"manifest.json\":\"{}\"}"]), (.skin_import, ["source": "{}"]),
        ]
        for (method, params) in valid { XCTAssertNoThrow(try method.validate(params), "\(method) \(params)") }
        let invalid: [(DeveloperMethod, [String: String])] = [
            (.task, ["goal": "fix spacing", "screen": "s", "budget": "13"]), (.tree, ["project": "x", "screen": "s"]), (.why, ["screen": "s", "element": "title", "question": "why", "tokens": "0"]),
            (.edit_screen, ["id": "main.tabbar"]), (.read_screen, ["id": "a/b"]), (.read_screen, ["id": ".hidden"]), (.goto, ["id": "a", "version": "-1"]),
            (.undo, ["id": "a", "steps": "+1"]), (.write_screen, ["id": "a", "source": String(repeating: "a", count: DeveloperWire.screenLimit + 1)]),
            (.edit_screen, ["id": "a", "edits": "[]", "dry_run": "1"]), (.list_screens, ["project": "p"]), (.current_screen, ["id": "a"]),
            (.examples, ["query": "x", "limit": "0"]), (.api, ["query": ""]), (.component, ["name": "a\u{1}"]), (.component, ["name": String(repeating: "a", count: 97)]),
            (.design_review, ["id": "a/b"]), (.design_review, ["id": "a", "project": "p"]), (.run_app, [:]), (.run_app, ["app": "Chats"]),
            (.run_app, ["app": "ab"]), (.run_app, ["app": "../x"]), (.run_app, ["app": "a--b"]), (.run_app, ["app": "app-"]), (.run_app, ["app": "1app"]),
            (.create_app, ["app": "abc"]), (.create_app, ["app": "abc", "title": "A", "icon": String(repeating: "A", count: DeveloperMethod.appIconLimit + 1)]),
            (.write_app, ["app": "abc", "source": ""]), (.stop_app, ["app": "abc", "project": "p"]), (.skin_read, ["skin": "../file"]),
            (.skin_add_screen, ["skin": "desk", "screen": "drawer", "source": "Text(1)", "slot": "passcode"]), (.skin_screenshot, ["skin": "desk", "screens": "a,b,c,d,e"]),
            (.skin_override, ["skin": "desk", "component": "Row", "source": String(repeating: "a", count: (128 << 10) + 1)]),
            (.skin_export, ["skin": "desk", "path": "/tmp/example"]), (.skin_create, [:]), (.skin_create, ["template": "Desktop-Base"]),
            (.skin_create, ["template": "builtin"]), (.skin_set_tokens, ["skin": "desk"]), (.skin_contracts, ["skin": "../desk"]),
            (.check, [:]), (.check, ["project": "/p", "screen": "s"]), (.check, ["app": "abc", "fix": "yes"]), (.skin_delete, [:]), (.skin_delete, ["skin": "builtin"]), (.skin_import, [:]), (.skin_import, ["files": "{}", "source": "{}"]),
        ]
        for (method, params) in invalid { XCTAssertThrowsError(try method.validate(params), "\(method) \(params)") }
        XCTAssertTrue(DeveloperMethod.screenMethods.contains(.design_review) && DeveloperMethod.lookupMethods.isDisjoint(with: DeveloperMethod.screenMethods))
        XCTAssertTrue(DeveloperMethod.screenMethods.allSatisfy { !$0.required.contains("project") })
        XCTAssertEqual(DeveloperMethod.allCases.filter(\.changesScreen).count, 9)
        XCTAssertTrue(DeveloperMethod.appMethods.allSatisfy { !$0.required.contains("project") && $0.required.count + $0.optional.count <= 4 })
        XCTAssertEqual(DeveloperMCP.wireValue("theme", ["icons": ["a": "accent"]]), #"{"icons":{"a":"accent"}}"#)
        XCTAssertNil(DeveloperMCP.wireValue("theme", "accent"))

        let validPNG = Data([137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3])
        let reviewFolder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-review-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: reviewFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: reviewFolder) }
        let summary = try DeveloperCLI.savedReview(["id": "s", "images": [["theme": "Day", "width": 360, "base64": validPNG.base64EncodedString()]]], id: "s", folder: nil) as? [String: Any]
        XCTAssertEqual(summary?["images"] as? Int, 1)
        let saved = try DeveloperCLI.savedReview(["id": "s", "images": [["theme": "Night!", "width": 360, "base64": validPNG.base64EncodedString()]]], id: "s", folder: reviewFolder.path) as? [String: Any]
        let savedPath = try XCTUnwrap((saved?["images"] as? [String])?.first)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: savedPath)), validPNG)
        XCTAssertThrowsError(try DeveloperCLI.savedReview(["id": "s", "images": [["theme": "Day", "width": 360, "base64": Data("not-png".utf8).base64EncodedString()]]], id: "s", folder: reviewFolder.path))
        XCTAssertThrowsError(try DeveloperCLI.savedReview(["id": "s", "images": [["theme": "!!!", "width": 360, "base64": validPNG.base64EncodedString()]]], id: "s", folder: reviewFolder.path))
    }

    func testStdioToolListPairAndCallThroughSocket() throws {
        let h = try BridgeHarness(clientName: nil), input = Pipe(), output = Pipe()
        let done = expectation(description: "stdio"), replies = expectation(description: "replies")
        DispatchQueue.global().async { h.mcp.serve(input: input.fileHandleForReading, output: output.fileHandleForWriting); output.fileHandleForWriting.closeFile(); done.fulfill() }
        DispatchQueue.global().async {
            let rows = output.fileHandleForReading.readDataToEndOfFile().split(separator: 10).compactMap { (try? JSONSerialization.jsonObject(with: Data($0))) as? [String: Any] }
            XCTAssertEqual(rows.compactMap { $0["id"] as? Int }, [1, 2, 3])
            let tools = (rows.dropFirst().first?["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
            let names = Set(tools.compactMap { $0["name"] as? String })
            XCTAssertEqual(names, Set(DeveloperMethod.allCases.filter { $0 != .hello && $0 != .pair }.map { "loom_" + $0.rawValue }))
            XCTAssertTrue(DeveloperMethod.skinMethods.allSatisfy { names.contains("loom_" + $0.rawValue) })
            XCTAssertTrue(tools.allSatisfy { $0["inputSchema"] is [String: Any] } && names.contains("loom_docs"))
            XCTAssertEqual(BridgeHarness.content(rows.last).first?["text"] as? String, "[{\"project\":\"example\"}]")
            replies.fulfill()
        }
        let requests = [#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","clientInfo":{"name":"Test MCP","version":"1"}}}"#,
                        #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#, #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
                        #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"loom_list_projects","arguments":{}}}"#].joined(separator: "\n") + "\n"
        input.fileHandleForWriting.write(Data(requests.utf8)); input.fileHandleForWriting.closeFile()
        wait(for: [done, replies], timeout: 5)
        XCTAssertEqual(h.calls, ["pair", "list_projects"]); XCTAssertEqual(h.pairs.tools.first?.name, "Test MCP")
        #if os(Windows)
        var tokenInfo = LoomFileInfo()
        XCTAssertTrue(loom_file_info_at(-1, h.cli.appendingPathComponent("token").path, &tokenInfo))
        XCTAssertEqual(tokenInfo.permissions, 0o600)
        #else
        let token = try FileManager.default.attributesOfItem(atPath: h.cli.appendingPathComponent("token").path)
        XCTAssertEqual(token[.posixPermissions] as? Int, 0o600)
        #endif
    }

    func testNonblockingInputSurvivesAGapBetweenRequests() throws {
        let h = try BridgeHarness(clientName: nil), output = Pipe(), done = expectation(description: "stdio")
        let replies = output.fileHandleForReading
        #if os(Windows)
        let client = Pipe(), reading = client.fileHandleForReading, writing = client.fileHandleForWriting
        #else
        let path = h.root.appendingPathComponent("stdio").path, server = try XCTUnwrap(DeveloperSocket(path: path, listening: true))
        XCTAssertTrue(server.listen())
        let client = try XCTUnwrap(DeveloperSocket(path: path, listening: false)), reading = FileHandle(fileDescriptor: client.descriptor)
        let writing = FileHandle(fileDescriptor: loom_developer_socket_accept(server.descriptor), closeOnDealloc: true)
        #endif
        DispatchQueue.global().async { h.mcp.serve(input: reading, output: output.fileHandleForWriting); output.fileHandleForWriting.closeFile(); done.fulfill() }
        for id in 1...3 {
            writing.write(Data("{\"jsonrpc\":\"2.0\",\"id\":\(id),\"meth".utf8))
            Thread.sleep(forTimeInterval: 0.05)
            writing.write(Data("od\":\"ping\"}\n".utf8))
            let reply = try JSONSerialization.jsonObject(with: replies.availableData) as? [String: Any]
            XCTAssertEqual(reply?["id"] as? Int, id)
        }
        writing.closeFile()
        withExtendedLifetime(client) { wait(for: [done], timeout: 5) }
    }
}
