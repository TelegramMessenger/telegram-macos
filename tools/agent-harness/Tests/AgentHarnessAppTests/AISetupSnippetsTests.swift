import DictatorSetup
import XCTest
@testable import AgentHarnessApp

final class AISetupSnippetsTests: XCTestCase {
    func testTheCopiedCommandsUseTheRealToolInsideThisApp() throws {
        let app = URL(fileURLWithPath: "/Users/me/Apps/My Dictator.app")
        let executable = DictatorBundle.executable(appBundle: app, executableDirectory: app.appendingPathComponent("Contents/MacOS"), exists: { _ in false })
        XCTAssertEqual(executable, "/Users/me/Apps/My Dictator.app/Contents/Helpers/dictator")
        let snippets = AISetupSnippets(executable: executable)
        XCTAssertEqual(snippets.claudeCode, "claude mcp add dictator '/Users/me/Apps/My Dictator.app/Contents/Helpers/dictator' mcp")
        XCTAssertEqual(snippets.doctor, "'/Users/me/Apps/My Dictator.app/Contents/Helpers/dictator' doctor")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(snippets.mcpServers.utf8)) as? [String: Any])
        let server = try XCTUnwrap((object["mcpServers"] as? [String: Any])?["dictator"] as? [String: Any])
        XCTAssertEqual(server["command"] as? String, executable)
        XCTAssertEqual(server["args"] as? [String], ["mcp"])
        XCTAssertTrue(snippets.guide.contains(executable))
        let plain = AISetupSnippets(executable: "/Applications/Dictator.app/Contents/Helpers/dictator")
        XCTAssertEqual(plain.claudeCode, "claude mcp add dictator /Applications/Dictator.app/Contents/Helpers/dictator mcp")
    }

    func testADevelopmentBuildPointsAtTheToolBuiltNextToIt() {
        let build = URL(fileURLWithPath: "/tmp/build/debug")
        let path = DictatorBundle.executable(appBundle: build, executableDirectory: build, exists: { $0 == "/tmp/build/debug/dictator" })
        XCTAssertEqual(path, "/tmp/build/debug/dictator")
    }

    func testTheCurrentSnippetsNameAnExistingPath() {
        XCTAssertTrue(AISetupSnippets.current.executable.hasSuffix("dictator"))
    }
}
