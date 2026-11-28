import XCTest
@testable import HarnessCore

final class MacControlTests: XCTestCase {
    func testThePluginStartsTeleharnessItself() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("plugins/mac-apps.md"), encoding: .utf8)
        let server = try XCTUnwrap(PluginManifest.parse(text).get().mcpServer)
        XCTAssertEqual(server.command, MacControl.selfCommand)
        XCTAssertEqual(server.args, [MacControl.serveArgument])
    }

    func testLookingIsAllowedAndActingAsks() {
        let tools = MacControl.tools.map { MCPResults.tools(["tools": [$0]])[0] }
        XCTAssertEqual(tools.map(\.name), ["get_mac_guide", "inspect_mac_apps", "operate_mac_apps"])
        XCTAssertEqual(tools.map(\.readOnly), [true, true, false])
        XCTAssertTrue(Set(MacControl.observeCommands).isDisjoint(with: MacControl.actCommands))
    }

    func testCommandsStayInsideTheirTool() {
        XCTAssertEqual(try MacControl.command(name: "inspect_mac_apps", arguments: ["command": "snapshot", "args": ["--app", "Notes", "-i"]]).get(), ["snapshot", "--app", "Notes", "-i"])
        XCTAssertEqual(try MacControl.command(name: "operate_mac_apps", arguments: ["command": "click", "args": ["@s1:e2"]]).get(), ["click", "@s1:e2"])
        XCTAssertThrowsError(try MacControl.command(name: "inspect_mac_apps", arguments: ["command": "click"]).get())
        XCTAssertThrowsError(try MacControl.command(name: "operate_mac_apps", arguments: ["command": "session"]).get())
        XCTAssertThrowsError(try MacControl.command(name: "operate_mac_apps", arguments: ["command": "click", "args": ["--headed", "@s1:e2"]]).get())
        XCTAssertThrowsError(try MacControl.command(name: "inspect_mac_apps", arguments: ["command": "snapshot", "args": ["--trace=/tmp/x"]]).get())
        XCTAssertThrowsError(try MacControl.command(name: "get_mac_guide", arguments: ["topic": "../x"]).get())
        XCTAssertEqual(try MacControl.command(name: "get_mac_guide", arguments: [:]).get(), ["skills", "get", "desktop"])
        XCTAssertEqual(try MacControl.command(name: "operate_mac_apps", arguments: ["command": "open-system-surface", "args": ["--surface", "dock"]]).get(), ["open-system-surface", "--surface", "dock"])
        XCTAssertThrowsError(try MacControl.command(name: "inspect_mac_apps", arguments: ["command": "open-system-surface", "args": ["--surface", "dock"]]).get())
        XCTAssertThrowsError(try MacControl.command(name: "operate_mac_apps", arguments: ["command": "sandbox"]).get())
        XCTAssertThrowsError(try MacControl.command(name: "operate_mac_apps", arguments: ["command": "mcp"]).get())
    }

    func testPrivateTextGoesThroughStdin() throws {
        func properties(_ tool: String) -> [String: Any] {
            let schema = MacControl.tools.first { $0["name"] as? String == tool }?["inputSchema"] as? [String: Any]
            return schema?["properties"] as? [String: Any] ?? [:]
        }
        XCTAssertNotNil(properties("operate_mac_apps")["stdin"])
        XCTAssertNil(properties("inspect_mac_apps")["stdin"])
        XCTAssertEqual(try MacControl.command(name: "operate_mac_apps", arguments: ["command": "type", "args": ["@s1:e2"], "stdin": "secret"]).get(), ["type", "@s1:e2", "--stdin"])
        XCTAssertEqual(try MacControl.command(name: "operate_mac_apps", arguments: ["command": "set-value", "args": ["--stdin", "@s1:e2"], "stdin": ""]).get(), ["set-value", "@s1:e2", "--stdin"])
        XCTAssertEqual(try MacControl.command(name: "operate_mac_apps", arguments: ["command": "clipboard-set", "stdin": "x"]).get(), ["clipboard-set", "--stdin"])
        XCTAssertEqual(try MacControl.command(name: "operate_mac_apps", arguments: ["command": "type", "args": ["@s1:e2", "--", "--stdin"]]).get(), ["type", "@s1:e2", "--", "--stdin"])
        XCTAssertThrowsError(try MacControl.command(name: "operate_mac_apps", arguments: ["command": "type", "args": ["@s1:e2", "--stdin"]]).get(), "--stdin without the text would type nothing")
        XCTAssertThrowsError(try MacControl.command(name: "operate_mac_apps", arguments: ["command": "click", "args": ["@s1:e2"], "stdin": "x"]).get())
        let echoed = MacControl.run(URL(fileURLWithPath: "/bin/cat"), [], input: "héllo\n")
        XCTAssertEqual(echoed.text, "héllo")
        XCTAssertFalse(echoed.isError)
        XCTAssertFalse(MacControl.run(URL(fileURLWithPath: "/usr/bin/true"), [], input: String(repeating: "x", count: 200_000)).isError, "a command that never reads its input still finishes")
    }

    func testOnlyTheBinaryBuiltIntoTeleharnessRuns() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("mac-control-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func place(_ name: String) throws {
            let file = directory.appendingPathComponent(name)
            try Data("#!/bin/sh\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        XCTAssertThrowsError(try MacControl.binary(in: directory).get())
        try place("agent-desktop")
        XCTAssertThrowsError(try MacControl.binary(in: directory).get(), "the helper must sit beside the binary")
        try place("agent-desktop-macos-helper")
        XCTAssertEqual(try MacControl.binary(in: directory).get(), directory.appendingPathComponent("agent-desktop"))
        XCTAssertThrowsError(try MacControl.binary(in: nil).get())
    }

    func testMacAppsIsOnByDefaultOnceAndStaysRemoved() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mac-apps-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("mcp.json")
        let servers = MacMCPServers(url: url, journal: Journal(url: nil))
        servers.addBuiltIns()
        let server = try XCTUnwrap(servers.find("mac-apps"))
        XCTAssertEqual(servers.all.map(\.id), ["mac-apps"])
        XCTAssertTrue(server.enabled)
        XCTAssertEqual(server.rule(for: "operate_mac_apps"), "confirm")
        servers.addBuiltIns()
        XCTAssertEqual(servers.all.count, 1)
        XCTAssertTrue(servers.remove("mac-apps"))
        let reloaded = MacMCPServers(url: url, journal: Journal(url: nil))
        reloaded.addBuiltIns()
        XCTAssertTrue(reloaded.all.isEmpty, "a removed built-in stays removed")
    }

    func testMacAppsAsksForAccessibilityBeforeTouchingApps() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mac-access-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let servers = MacMCPServers(url: root.appendingPathComponent("mcp.json"), journal: Journal(url: nil))
        servers.addBuiltIns()
        let server = try XCTUnwrap(servers.find("mac-apps"))
        XCTAssertTrue(MacMCPServers.needsAccessibility(server, tool: "inspect_mac_apps"))
        XCTAssertTrue(MacMCPServers.needsAccessibility(server, tool: "operate_mac_apps"))
        XCTAssertFalse(MacMCPServers.needsAccessibility(server, tool: "get_mac_guide"), "reading the guide needs no permission")
        XCTAssertFalse(MacMCPServers.needsAccessibility(MacMCPServer(id: "files", name: "Files", command: "x", args: []), tool: "inspect_mac_apps"))

        var asked = 0
        servers.hasAccessibility = { false }
        servers.requestAccessibility = {
            asked += 1
            return false
        }
        guard case let .failure(error) = servers.call(server: "mac-apps", tool: "inspect_mac_apps", arguments: ["command": "list-apps"]) else {
            return XCTFail("nothing runs without Accessibility")
        }
        XCTAssertTrue(error.message.contains("Privacy & Security → Accessibility"), error.message)
        XCTAssertEqual(asked, 1)

        var denied = server
        denied.rules["operate_mac_apps"] = "deny"
        _ = servers.save(denied)
        guard case .failure = servers.call(server: "mac-apps", tool: "operate_mac_apps", arguments: ["command": "click"]) else {
            return XCTFail("a denied tool stays denied")
        }
        XCTAssertEqual(asked, 1, "a tool the user denied never asks for the permission")
    }

    func testWaitingForAccessibilityEndsWhenItIsOn() {
        var checks = 0
        XCTAssertTrue(MacAccess.wait(timeout: 5, interval: 0.01) {
            checks += 1
            return checks >= 3
        })
        XCTAssertEqual(checks, 3)
        XCTAssertFalse(MacAccess.wait(timeout: 0.05, interval: 0.01) { false })
    }

    func testTeleharnessOwnsTheSessionAndTheCursorIsOnByDefault() {
        XCTAssertThrowsError(try MacControl.command(name: "operate_mac_apps", arguments: ["command": "click", "args": ["--session", "other", "@s1:e2"]]).get())
        XCTAssertThrowsError(try MacControl.command(name: "inspect_mac_apps", arguments: ["command": "snapshot", "args": ["--agent-id=x"]]).get())
        XCTAssertThrowsError(try MacControl.command(name: "inspect_mac_apps", arguments: ["command": "snapshot", "args": ["--multi-agent"]]).get())
        XCTAssertTrue(MacControl.cursorEnabled([:]))
        XCTAssertTrue(MacControl.cursorEnabled([MacControl.cursorEnvironment: "1"]))
        XCTAssertFalse(MacControl.cursorEnabled([MacControl.cursorEnvironment: "0"]))
        XCTAssertEqual((MacControl.envelope(#"{"ok": true, "data": {"session_id": "run-1-2-0"}}"#)?["data"] as? [String: Any])?["session_id"] as? String, "run-1-2-0")
        XCTAssertNil(MacControl.envelope("not json"))
    }
}

