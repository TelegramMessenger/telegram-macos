import XCTest
@testable import SettingsUI

final class ClaudeDesktopConfigTests: XCTestCase {
    func testAnotherServerNamedTelegramIsKept() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = folder.appendingPathComponent("claude_desktop_config.json")
        try Data(#"{"mcpServers":{"telegram":{"command":"uvx","args":["other-telegram"],"env":{"KEY":"value"}}}}"#.utf8).write(to: config)

        func servers() throws -> [String: NSDictionary] {
            let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: config)) as? [String: Any])
            return try XCTUnwrap(root["mcpServers"] as? [String: NSDictionary])
        }

        XCTAssertEqual(LoomDeveloperMCPLaunch.addToClaudeDesktop(config: config), .added)
        XCTAssertEqual(try servers()["telegram"], ["command": "uvx", "args": ["other-telegram"], "env": ["KEY": "value"]])
        XCTAssertEqual(try servers()["telegram-loom"]?["args"] as? [String], ["--loom-mcp"])
        XCTAssertEqual(LoomDeveloperMCPLaunch.addToClaudeDesktop(config: config), .alreadyAdded)
    }
}
