import XCTest
@testable import HarnessCore

final class VMServerSecretsTests: XCTestCase {
    private func run(_ launcher: String, home: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", launcher, "mcp-test", "/bin/bash", "-c", "echo \"gh=${GITHUB_TOKEN:-} openai=${OPENAI_API_KEY:-} notion=${NOTION_TOKEN:-}\""]
        process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func testAVMServerGetsOnlyTheSecretsItDeclares() throws {
        let home = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("vm-secrets-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".harness"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try "export GITHUB_TOKEN='gh-1'\nexport NOTION_TOKEN='it'\\''s'\nexport OPENAI_API_KEY='sk-2'\n".write(to: home.appendingPathComponent(".harness/secrets.env"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try run(GuestScripts.launcher(secrets: ["GITHUB_TOKEN", "NOTION_TOKEN"]), home: home), "gh=gh-1 openai= notion=it's")
        XCTAssertEqual(try run(GuestScripts.launcher(secrets: []), home: home), "gh=gh-1 openai=sk-2 notion=it's", "a server that declares nothing keeps every secret, as before")
        XCTAssertEqual(GuestScripts.launcher(secrets: ["A); rm -rf ~; ("]), GuestScripts.vmServerLauncher, "a name that isn't a plain variable never reaches the shell")
        var config = HarnessConfig.default
        config.vmServers = [HarnessConfig.VMServer(id: "gh", command: "gh-mcp", secrets: ["GITHUB_TOKEN"])]
        let lines = GuestScripts.vmServerLines(config)
        XCTAssertTrue(lines.contains { $0.contains("GITHUB_TOKEN") && !$0.contains("set -a") })
    }
}
