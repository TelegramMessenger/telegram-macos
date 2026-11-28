import XCTest
@testable import HarnessCore

final class MacScriptsTests: XCTestCase {
    private func broker(_ permissions: MacPermissions?, approve: Bool = false, executor: RecordingExecutor = RecordingExecutor()) -> (MacScriptBroker, RecordingExecutor, () -> [MacConfirmation]) {
        var asked: [MacConfirmation] = []
        let broker = MacScriptBroker(permissions: { permissions }, executor: executor, journal: Journal(url: nil)) { confirmation in
            asked.append(confirmation)
            return approve
        }
        return (broker, executor, { asked })
    }

    private func params(_ object: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: object)
    }

    func testCatalogIsUniqueAndToolsAreValidSchemas() {
        XCTAssertEqual(Set(MacScripts.all.map(\.name)).count, MacScripts.all.count)
        for tool in MacScripts.tools {
            XCTAssertTrue(JSONSerialization.isValidJSONObject(tool))
            XCTAssertEqual((tool["inputSchema"] as? [String: Any])?["type"] as? String, "object")
            let description = (tool["description"] as? String ?? "").lowercased()
            XCTAssertFalse(description.contains("ignore") || description.contains("system:"), description)
        }
        XCTAssertEqual(MacScripts.all.filter { $0.defaultRule == "allow" }.map(\.name), ["show_notification", "set_volume"])
    }

    func testParameterValidation() {
        let volume = MacScripts.script(named: "set_volume")!
        XCTAssertEqual(volume.arguments(from: ["level": 40]), .success(["40"]))
        XCTAssertEqual(volume.arguments(from: ["level": "75"]), .success(["75"]))
        XCTAssertEqual(volume.arguments(from: ["level": 101]), .failure(.invalid("level must be a whole number from 0 to 100")))
        XCTAssertEqual(volume.arguments(from: [:]), .failure(.invalid("level is required")))
        let link = MacScripts.script(named: "open_link")!
        XCTAssertEqual(link.arguments(from: ["url": "https://telegram.org/faq"]), .success(["https://telegram.org/faq"]))
        for bad in ["http://telegram.org", "file:///etc/passwd", "javascript:alert(1)", "https://", "x-apple.systempreferences:"] {
            XCTAssertEqual(link.arguments(from: ["url": bad]), .failure(.invalid("url must be an https:// link")), bad)
        }
        let notification = MacScripts.script(named: "show_notification")!
        XCTAssertEqual(notification.arguments(from: ["title": String(repeating: "a", count: 81), "text": "x"]), .failure(.invalid("title is longer than 80 characters")))
        XCTAssertEqual(notification.arguments(from: ["title": 5, "text": "x"]), .failure(.invalid("title must be text")))
        let reminder = MacScripts.script(named: "add_reminder")!
        XCTAssertEqual(reminder.arguments(from: ["title": "Buy milk"]), .success(["Buy milk", ""]))
    }

    func testAllowedScriptRunsWithoutAsking() {
        let (broker, executor, asked) = broker(MacPermissions())
        XCTAssertEqual(broker.perform(name: "show_notification", paramsJSON: params(["title": "Hi", "text": "there"])), .success("done"))
        XCTAssertEqual(executor.calls.map(\.1), [["Hi", "there"]])
        XCTAssertTrue(asked().isEmpty)
    }

    func testConfirmedScriptAsksWithTheExactValues() {
        let (declining, executor, asked) = broker(MacPermissions())
        XCTAssertEqual(declining.perform(name: "add_reminder", paramsJSON: params(["title": "Call mom", "notes": "Sunday"])), .failure(.declined))
        XCTAssertTrue(executor.calls.isEmpty)
        XCTAssertEqual(asked().first?.title, "Add a reminder")
        XCTAssertEqual(asked().first?.text, "Add a reminder to the user's default list in Reminders.\ntitle: Call mom\nnotes: Sunday")

        let (approving, approvedExecutor, _) = broker(MacPermissions(), approve: true)
        XCTAssertEqual(approving.perform(name: "add_reminder", paramsJSON: params(["title": "Call mom"])), .success("done"))
        XCTAssertEqual(approvedExecutor.calls.map(\.1), [["Call mom", ""]])
    }

    func testDeniedDisabledUnknownAndBrokenPolicyNeverRun() {
        var permissions = MacPermissions()
        permissions.scripts["set_volume"] = "deny"
        let (denying, executor, _) = broker(permissions, approve: true)
        XCTAssertEqual(denying.perform(name: "set_volume", paramsJSON: params(["level": 10])), .failure(.notAllowed("set_volume")))
        XCTAssertEqual(denying.perform(name: "run_shell", paramsJSON: params([:])), .failure(.unknown("run_shell")))
        XCTAssertEqual(denying.perform(name: "show_notification", paramsJSON: Data("[1]".utf8)), .failure(.invalid("parameters must be a json object")))

        var disabled = MacPermissions()
        disabled.enabled = false
        let (off, offExecutor, _) = broker(disabled, approve: true)
        XCTAssertEqual(off.perform(name: "show_notification", paramsJSON: params(["title": "a", "text": "b"])), .failure(.disabled))

        let (broken, brokenExecutor, _) = broker(nil, approve: true)
        XCTAssertEqual(broken.perform(name: "show_notification", paramsJSON: params(["title": "a", "text": "b"])), .failure(.disabled))
        XCTAssertTrue(executor.calls.isEmpty && offExecutor.calls.isEmpty && brokenExecutor.calls.isEmpty)
    }

    func testUnknownRuleCountsAsDeny() {
        var permissions = MacPermissions()
        permissions.scripts["show_notification"] = "sometimes"
        XCTAssertEqual(permissions.rule(for: "show_notification"), "deny")
        XCTAssertEqual(permissions.rule(for: "missing"), "deny")
    }

    func testPermissionsFileRoundTripAndFailClosed() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("mac-permissions-\(getpid()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try MacPermissions.load(from: url), MacPermissions())
        var permissions = MacPermissions()
        try permissions.apply(["set", "open_link", "deny"])
        try permissions.apply(["disable"])
        XCTAssertThrowsError(try permissions.apply(["set", "run_shell", "allow"]))
        XCTAssertThrowsError(try permissions.apply(["set", "open_link", "always"]))
        try permissions.save(to: url)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(try MacPermissions.load(from: url), permissions)
        try Data("{\"scripts\":{\"run_shell\":\"allow\"}}".utf8).write(to: url)
        XCTAssertNil(try MacPermissions.load(from: url).scripts["run_shell"])
        try Data("not json".utf8).write(to: url)
        XCTAssertThrowsError(try MacPermissions.load(from: url))
        XCTAssertTrue(MacPermissions().summary.contains("create_note"))
    }

    func testOsascriptPassesArgumentsAsDataNotCode() {
        let executor = OsascriptExecutor()
        let source = "on run argv\nreturn (item 1 of argv) & \"|\" & (item 2 of argv)\nend run"
        let tricky = "\" & (do shell script \"echo pwned\") & \""
        XCTAssertEqual(executor.run(source: source, arguments: [tricky, "b"], timeout: 20), .success("\(tricky)|b"))
    }

    func testOsascriptReportsErrorsAndTimeouts() {
        let executor = OsascriptExecutor()
        guard case let .failure(.failed(message)) = executor.run(source: "error \"boom\"", arguments: [], timeout: 20) else {
            return XCTFail("expected a failure")
        }
        XCTAssertTrue(message.contains("boom"), message)
        XCTAssertEqual(executor.run(source: "delay 5", arguments: [], timeout: 1), .failure(.failed("timed out after 1s")))
    }

    func testEveryCatalogScriptCompiles() throws {
        for script in MacScripts.all {
            let output = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("\(script.name)-\(getpid()).scpt")
            defer { try? FileManager.default.removeItem(at: output) }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
            process.arguments = ["-e", script.source, "-o", output.path]
            process.standardError = Pipe()
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, script.name)
        }
    }

    func testAppReceivesTheTelegramPolicyWithEachAction() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("telegram-permissions-\(getpid()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var permissions = TelegramPermissions()
        try permissions.apply(["block", "@bank"])
        try permissions.apply(["set", "read_messages", "deny"])
        try permissions.save(to: url)

        let broker = ActionBroker(journal: Journal(url: nil), timeouts: ["unread_count": 3])
        broker.policy = { TelegramPermissions.policy(from: url) }
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: FakeHermes().connect)
        let client = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), link: link, model: "m", journal: Journal(url: nil), broker: broker)
        _ = exchange("GET /v1/actions/next?wait=0 HTTP/1.1\r\n\r\n", serve: client.serve)
        let caller = Thread { _ = broker.call(action: "unread_count", paramsJSON: Data("{}".utf8)) }
        caller.start()
        let next = exchange("GET /v1/actions/next?wait=3 HTTP/1.1\r\n\r\n", serve: client.serve)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(next.body.utf8)) as? [String: Any])
        let policy = try XCTUnwrap(object["permissions"] as? [String: Any])
        XCTAssertEqual(policy["blockedChats"] as? [String], ["@bank"])
        XCTAssertEqual((policy["actions"] as? [String: String])?["read_messages"], "deny")

        try Data("broken".utf8).write(to: url)
        XCTAssertEqual(TelegramPermissions.policy(from: url) as NSDictionary, ["enabled": false] as NSDictionary)
    }

    func testToolsRouteServesBothServices() throws {
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
        let telegram = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(exchange("GET /harness/tools/telegram HTTP/1.1\r\n\r\n", serve: proxy.serve).body.utf8)) as? [String: Any])
        XCTAssertEqual(Set((telegram["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []), Set(ActionBroker.actions.keys).union(["open_attachment"]))
        let mac = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(exchange("GET /harness/tools/mac HTTP/1.1\r\n\r\n", serve: proxy.serve).body.utf8)) as? [String: Any])
        XCTAssertEqual((mac["tools"] as? [[String: Any]])?.count, MacScripts.all.count)
        XCTAssertTrue(exchange("GET /harness/tools/shell HTTP/1.1\r\n\r\n", serve: proxy.serve).head.hasPrefix("HTTP/1.1 404"))
        XCTAssertTrue(exchange("POST /harness/mac/show_notification HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}", serve: proxy.serve).body.contains("not available in this mode"))
    }
}
