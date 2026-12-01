import XCTest
@testable import HarnessCore

final class IntegrationsTests: XCTestCase {
    private func run(_ arguments: [String], input: String? = nil) throws -> (Int32, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        let stdin = Pipe()
        process.standardInput = stdin
        try process.run()
        if let input {
            stdin.fileHandleForWriting.write(Data(input.utf8))
        }
        stdin.fileHandleForWriting.closeFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "")
    }

    func testBuiltInSetupsAreValidBashAndWriteValidPython() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("plugins-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        for plugin in Integrations.builtIn {
            let (syntax, message) = try run(["bash", "-n"], input: plugin.setup)
            XCTAssertEqual(syntax, 0, "\(plugin.id): \(message)")
            XCTAssertFalse(plugin.guide.isEmpty)
            let helperOnly = plugin.setup.components(separatedBy: "\n").filter { !$0.contains("venv") && !$0.contains("pip") && !$0.hasPrefix("git config") && !$0.hasPrefix("npm ") && !$0.contains("nodejs.org") && !$0.contains("cloudflared") && !$0.contains("fly.io/install.sh") && !$0.contains("flyctl\" version") && !$0.contains("github.com/cli/cli/releases") && !$0.contains("gh/bin/gh\" --version") }.joined(separator: "\n")
            let (status, output) = try run(["env", "HOME=\(home.path)", "bash", "-e"], input: helperOnly)
            XCTAssertEqual(status, 0, "\(plugin.id): \(output)")
        }
        let bin = home.appendingPathComponent(".local/bin")
        for name in ["gmail", "slack"] {
            let (status, output) = try run(["python3", "-m", "py_compile", bin.appendingPathComponent(name).path])
            XCTAssertEqual(status, 0, "\(name): \(output)")
        }
        let (slackStatus, slackOutput) = try run(["env", "HOME=\(home.path)", "SLACK_BOT_TOKEN=", "python3", bin.appendingPathComponent("slack").path])
        XCTAssertNotEqual(slackStatus, 0)
        XCTAssertTrue(slackOutput.contains("request_secret"), slackOutput)
        let mkpdf = try String(contentsOf: bin.appendingPathComponent("mkpdf"))
        let python = mkpdf.components(separatedBy: "<<'PY'\n").last?.components(separatedBy: "\nPY").first ?? ""
        let script = home.appendingPathComponent("mkpdf.py")
        try python.write(to: script, atomically: true, encoding: .utf8)
        XCTAssertEqual(try run(["python3", "-m", "py_compile", script.path]).0, 0)
        let (githubStatus, githubOutput) = try run(["env", "HOME=\(home.path)", "GITHUB_TOKEN=", "sh", bin.appendingPathComponent("github-api").path, "GET", "/user"])
        XCTAssertNotEqual(githubStatus, 0)
        XCTAssertTrue(githubOutput.contains("GITHUB_TOKEN"), githubOutput)
    }

    func testXHelperWaitsOutAShortRateLimitAndReportsALongOne() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("x-plugin-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let x = try XCTUnwrap(Integrations.builtIn.first { $0.id == "x" })
        XCTAssertEqual(try run(["env", "HOME=\(home.path)", "bash", "-e"], input: x.setup).0, 0)
        let helper = home.appendingPathComponent(".local/bin/x").path
        let check = """
        import email.message, io, json, runpy, sys, time, urllib.error, urllib.request
        reset_in, calls, slept = int(sys.argv[2]), [], []
        def urlopen(request, timeout=0):
            calls.append(request.full_url)
            if len(calls) == 1:
                headers = email.message.Message()
                headers["x-rate-limit-reset"] = str(int(time.time()) + reset_in)
                raise urllib.error.HTTPError(request.full_url, 429, "Too Many Requests", headers, io.BytesIO(b"{}"))
            return io.BytesIO(json.dumps({"data": {"id": "1", "username": "me"}}).encode())
        urllib.request.urlopen = urlopen
        time.sleep = slept.append
        sys.argv = [SCRIPT, "me"]
        try:
            runpy.run_path(SCRIPT, run_name="__main__")
        except SystemExit as stop:
            print("EXIT", stop.code)
        print("CALLS", len(calls), "SLEPT", len(slept))
        """.replacingOccurrences(of: "SCRIPT", with: "'\(helper)'")
        let keys = ["X_API_KEY=k", "X_API_SECRET=s", "X_ACCESS_TOKEN=t", "X_ACCESS_SECRET=a"]
        let (shortStatus, short) = try run(["env", "HOME=\(home.path)"] + keys + ["python3", "-c", check, helper, "5"])
        XCTAssertEqual(shortStatus, 0, short)
        XCTAssertTrue(short.contains("\"username\": \"me\""), short)
        XCTAssertTrue(short.contains("CALLS 2 SLEPT 1"), short)
        let (_, long) = try run(["env", "HOME=\(home.path)"] + keys + ["python3", "-c", check, helper, "3600"])
        XCTAssertTrue(long.contains("rate limited by X until"), long)
        XCTAssertTrue(long.contains("CALLS 1 SLEPT 0"), long)
    }

    func testAPluginRemovedWhileItInstallsStaysRemoved() throws {
        let integrations = Integrations(url: nil, journal: Journal(url: nil))
        let id = try XCTUnwrap(integrations.all.first?.id)
        let started = Date()
        integrations.markInstalled(id, true)
        Thread.sleep(forTimeInterval: 0.01)
        integrations.remove(id)
        XCTAssertFalse(integrations.markInstalled(id, true, startedAt: started), "the install reports that it didn't take, so the app doesn't say it's installed")
        XCTAssertNil(integrations.installedAt(id), "the install that was still running when the user removed the plugin doesn't bring it back")
        Thread.sleep(forTimeInterval: 0.01)
        integrations.markInstalled(id, true, startedAt: Date())
        XCTAssertNotNil(integrations.installedAt(id), "a later install does")
    }

    func testCustomPluginsAreValidatedPersistedAndRemoved() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("integrations-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let integrations = Integrations(url: url, journal: Journal(url: nil))
        XCTAssertThrowsError(try integrations.create(id: "Bad Id", name: "x", summary: "", secrets: [], setup: "", guide: "g").get())
        XCTAssertThrowsError(try integrations.create(id: "gmail", name: "x", summary: "", secrets: [], setup: "", guide: "g").get())
        XCTAssertThrowsError(try integrations.create(id: "coda", name: "Coda", summary: "", secrets: [.init(name: "lower", reason: "")], setup: "", guide: "g").get())
        XCTAssertThrowsError(try integrations.create(id: "coda", name: "Coda", summary: "", secrets: [], setup: "", guide: " ").get())
        let coda = try integrations.create(id: "coda", name: "Coda", summary: "Pages", secrets: [.init(name: "CODA_TOKEN", reason: "integration token")], setup: "echo ok", guide: "coda search").get()
        XCTAssertTrue(coda.custom)
        integrations.markInstalled("coda", true)
        let reloaded = Integrations(url: url, journal: Journal(url: nil))
        XCTAssertEqual(reloaded.find("Coda")?.id, "coda")
        XCTAssertNotNil(reloaded.installedAt("coda"))
        let json = coda.json(installed: reloaded.installedAt("coda"), storedSecrets: ["CODA_TOKEN"])
        XCTAssertEqual(json["installed"] as? Bool, true)
        XCTAssertEqual((json["secrets"] as? [[String: Any]])?.first?["stored"] as? Bool, true)
        XCTAssertTrue(reloaded.remove("coda"))
        XCTAssertNil(Integrations(url: url, journal: Journal(url: nil)).find("coda"))
        XCTAssertEqual(Set(reloaded.all.map(\.id)), ["pdf", "gmail", "github", "slack", "vercel", "render", "railway", "fly", "supabase", "tunnel", "notion", "linear", "calendar", "todoist", "weather", "x", "bluesky", "mastodon", "reddit", "youtube", "discord", "hackernews", "telegram-miniapp"])
    }

    func testBridgeScriptCompilesAndKnowsThePluginsService() throws {
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("harness_mcp-\(UUID().uuidString).py")
        defer { try? FileManager.default.removeItem(at: script) }
        try GuestFiles.harnessMCP.write(to: script, atomically: true, encoding: .utf8)
        let (status, output) = try run(["python3", "-m", "py_compile", script.path])
        XCTAssertEqual(status, 0, output)
        XCTAssertTrue(GuestFiles.mcpServices.contains("plugins"))
        XCTAssertEqual(GuestFiles.tools(for: "plugins")?.compactMap { $0["name"] as? String }, ["connect", "list_plugins", "install_plugin", "create_plugin", "export_plugin", "remove_plugin"])
    }

    func testWidgetRunnerInstallsAPluginInUserSpace() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("runner-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let script = home.appendingPathComponent("runner.py")
        try GuestWidgets.server.write(to: script, atomically: true, encoding: .utf8)
        let check = """
        import importlib.util, json, sys
        spec = importlib.util.spec_from_file_location("runner", sys.argv[1])
        runner = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(runner)
        print(json.dumps([runner.setup_plugin({"id": "demo", "setup": "echo installed-ok", "guide": "use demo"}), runner.setup_plugin({"id": "bad", "setup": "exit 3"}), runner.setup_plugin({"id": "../x"})]))
        """
        let (status, output) = try run(["env", "HOME=\(home.path)", "python3", "-c", check, script.path])
        XCTAssertEqual(status, 0, output)
        let replies = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(output.utf8)) as? [[String: Any]])
        XCTAssertEqual(replies[0]["ok"] as? Bool, true)
        XCTAssertEqual(replies[0]["result"] as? String, "installed-ok")
        XCTAssertEqual(try String(contentsOf: home.appendingPathComponent(".harness/plugins/demo/GUIDE.md")), "use demo")
        XCTAssertEqual(replies[1]["ok"] as? Bool, false)
        XCTAssertEqual(replies[2]["ok"] as? Bool, false)
    }
}

final class TelegramCoverageDocTests: XCTestCase {
    func testCoverageMapListsEveryTelegramAction() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = try XCTUnwrap(["../../packages/LocalAgent/Sources/LocalAgent/Resources/telegram-tools.json", "Resources/telegram-tools.json"].map { root.appendingPathComponent($0) }.first { FileManager.default.fileExists(atPath: $0.path) })
        let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let names = try XCTUnwrap(catalog?["tools"] as? [[String: Any]]).compactMap { $0["name"] as? String }
        let map = try String(contentsOf: root.appendingPathComponent("TELEGRAM-COVERAGE.md"), encoding: .utf8)
        let missing = names.filter { !map.contains("| `\($0)` |") }
        XCTAssertEqual(missing, [], "add these to TELEGRAM-COVERAGE.md")
    }
}
