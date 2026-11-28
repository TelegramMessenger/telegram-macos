@testable import HarnessCore
import XCTest

final class MacMCPImportTests: XCTestCase {
    private func parse(_ text: String) -> MacMCPImport? {
        return try? MacMCPImport.parse(text).get()
    }

    func testPlainCommand() {
        let parsed = parse("xcrun mcpbridge")
        XCTAssertEqual(parsed?.command, "xcrun")
        XCTAssertEqual(parsed?.args, ["mcpbridge"])
        XCTAssertEqual(parsed?.suggestedName, "Xcode")
    }

    func testCommandWithEnvironmentAndPrompt() {
        let parsed = parse("$ API_KEY=abc npx -y @acme/crm-mcp@1.2")
        XCTAssertEqual(parsed?.env, ["API_KEY": "abc"])
        XCTAssertEqual(parsed?.command, "npx")
        XCTAssertEqual(parsed?.args, ["-y", "@acme/crm-mcp@1.2"])
        XCTAssertEqual(parsed?.suggestedName, "crm")
    }

    func testURL() {
        let parsed = parse("https://mcp.linear.app/sse")
        XCTAssertEqual(parsed?.url, "https://mcp.linear.app/sse")
        XCTAssertEqual(parsed?.suggestedName, "linear")
    }

    func testSlashCommandWithCommand() {
        let parsed = parse("/mcp add xcode Xcode xcrun mcpbridge")
        XCTAssertEqual(parsed?.name, "Xcode")
        XCTAssertEqual(parsed?.command, "xcrun")
        XCTAssertEqual(parsed?.args, ["mcpbridge"])
    }

    func testSlashCommandPreset() {
        XCTAssertEqual(parse("/mcp add blender")?.presetId, "blender")
    }

    func testClaudeStdio() {
        let parsed = parse("claude mcp add --transport stdio -s user -e TOKEN=1 xcode -- xcrun mcpbridge --verbose")
        XCTAssertEqual(parsed?.name, "xcode")
        XCTAssertEqual(parsed?.command, "xcrun")
        XCTAssertEqual(parsed?.args, ["mcpbridge", "--verbose"])
        XCTAssertEqual(parsed?.env, ["TOKEN": "1"])
    }

    func testClaudeWithoutSeparatorKeepsCommandFlags() {
        let parsed = parse("claude mcp add files npx -y @modelcontextprotocol/server-filesystem ~/Projects")
        XCTAssertEqual(parsed?.name, "files")
        XCTAssertEqual(parsed?.command, "npx")
        XCTAssertEqual(parsed?.args, ["-y", "@modelcontextprotocol/server-filesystem", "~/Projects"])
    }

    func testClaudeHTTP() {
        let parsed = parse("claude mcp add --transport http notion https://mcp.notion.com/mcp")
        XCTAssertEqual(parsed?.name, "notion")
        XCTAssertEqual(parsed?.url, "https://mcp.notion.com/mcp")
    }

    func testCodexURL() {
        let parsed = parse("codex mcp add figma --url https://mcp.figma.com/mcp")
        XCTAssertEqual(parsed?.name, "figma")
        XCTAssertEqual(parsed?.url, "https://mcp.figma.com/mcp")
    }

    func testClaudeAddJSON() {
        let parsed = parse("claude mcp add-json xcode '{\"type\":\"stdio\",\"command\":\"xcrun\",\"args\":[\"mcpbridge\"]}'")
        XCTAssertEqual(parsed?.name, "xcode")
        XCTAssertEqual(parsed?.command, "xcrun")
        XCTAssertEqual(parsed?.args, ["mcpbridge"])
    }

    func testMCPServersJSON() {
        let parsed = parse("""
        {
          "mcpServers": {
            "xcode": { "command": "xcrun", "args": ["mcpbridge"], "env": { "DEBUG": "1" } }
          }
        }
        """)
        XCTAssertEqual(parsed?.name, "xcode")
        XCTAssertEqual(parsed?.command, "xcrun")
        XCTAssertEqual(parsed?.args, ["mcpbridge"])
        XCTAssertEqual(parsed?.env, ["DEBUG": "1"])
    }

    func testVSCodeServersAndFragment() {
        XCTAssertEqual(parse("{\"servers\": {\"linear\": {\"type\": \"http\", \"url\": \"https://mcp.linear.app/mcp\"}}}")?.url, "https://mcp.linear.app/mcp")
        let fragment = parse("\"xcode\": { \"command\": \"xcrun mcpbridge\" },")
        XCTAssertEqual(fragment?.name, "xcode")
        XCTAssertEqual(fragment?.command, "xcrun")
        XCTAssertEqual(fragment?.args, ["mcpbridge"])
    }

    func testRejectsGarbage() {
        XCTAssertThrowsError(try MacMCPImport.parse("{\"foo\": 1}").get())
        XCTAssertThrowsError(try MacMCPImport.parse("/mcp remove xcode").get())
        XCTAssertThrowsError(try MacMCPImport.parse("  ").get())
    }
}
