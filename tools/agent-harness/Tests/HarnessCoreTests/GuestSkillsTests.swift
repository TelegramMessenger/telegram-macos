import XCTest
@testable import HarnessCore

final class GuestSkillsTests: XCTestCase {
    func testStarterSkillsAreServedWithFrontMatterAndInstalledOnlyWhenMissing() throws {
        let script = GuestScripts.bootstrap(config: .default, agentAPIKey: "k")
        for name in GuestSkills.skills.keys {
            let skill = try XCTUnwrap(GuestFiles.file(named: "skills/\(name).md", config: .default))
            XCTAssertTrue(skill.hasPrefix("---\nname: \(name)\ndescription: "))
            XCTAssertTrue(script.contains(GuestSkills.installLine(name: name, retired: GuestSkills.retired[name] ?? [])))
            XCTAssertTrue(script.contains("[ -f \"$HOME/.hermes/skills/harness/\(name)/SKILL.md\" ]"))
        }
        XCTAssertNil(GuestFiles.file(named: "skills/unknown.md", config: .default))
    }

    func testAnUneditedOldVersionIsReplacedButTheUsersEditsStay() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("skills-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appendingPathComponent(".hermes/skills/harness/demo")
        let file = folder.appendingPathComponent("SKILL.md")
        let old = "old version\n"
        let oldHash = SHA256Hex(old)
        let line = GuestSkills.installLine(name: "demo", retired: [oldHash])
        func boot() throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-c", "fetch() { printf 'new version\\n' > \"$2\"; }; sha256sum() { shasum -a 256 \"$@\"; }; " + line]
            process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
            try process.run()
            process.waitUntilExit()
            return (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        }
        XCTAssertEqual(try boot(), "new version\n", "a missing skill is installed")
        try old.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try boot(), "new version\n", "the old shipped version is replaced")
        try "my own edits\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try boot(), "my own edits\n", "an edited skill is kept")
        XCTAssertEqual(GuestSkills.installLine(name: "demo", retired: []), "[ -f \"$HOME/.hermes/skills/harness/demo/SKILL.md\" ] || { mkdir -p \"$HOME/.hermes/skills/harness/demo\" && fetch skills/demo.md \"$HOME/.hermes/skills/harness/demo/SKILL.md\"; } || true")
    }

    private func SHA256Hex(_ text: String) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shasum")
        process.arguments = ["-a", "256"]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try? process.run()
        input.fileHandleForWriting.write(Data(text.utf8))
        input.fileHandleForWriting.closeFile()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).components(separatedBy: " ").first ?? ""
    }

    func testScheduledRunsSeeWhatThePreviousRunReported() {
        var automation = Automation(id: 3, kind: .schedule, title: "Follow-ups", chat: nil, instructions: "check", reportTo: "1", everyMinutes: 60, nextRun: Date(), paused: false, lastSeen: nil, lastRun: nil, lastResult: nil, runs: 0, created: Date())
        XCTAssertFalse(Automations.schedulePrompt(automation).contains("previous run"))
        automation.lastRun = Date()
        automation.lastResult = "Anna is waiting on the contract"
        automation.runs = 1
        let prompt = Automations.schedulePrompt(automation)
        XCTAssertTrue(prompt.contains("Anna is waiting on the contract"))
        XCTAssertTrue(prompt.contains("run 2"))
    }
}
