import XCTest
@testable import HarnessCore

final class GuestHealthTests: XCTestCase {
    func testDiskReportsAndOOMKillsAreParsed() {
        XCTAssertEqual(GuestHealth.diskReport("diskguard: before=91 after=88 freed_mb=1200"), GuestHealth.DiskReport(before: 91, after: 88, freedMB: 1200))
        XCTAssertNil(GuestHealth.diskReport("disk: EXT4-fs warning"))
        XCTAssertEqual(GuestHealth.oomKill("disk: [ 812.1] Out of memory: Killed process 4242 (python3) total-vm:8123kB"), "python3")
        XCTAssertEqual(GuestHealth.oomKill("disk: Memory cgroup out of memory: Killed process 77 (ffmpeg) anon-rss:1kB"), "ffmpeg")
        XCTAssertNil(GuestHealth.oomKill("disk: oom-kill:constraint=CONSTRAINT_MEMCG,task=python3,pid=4242"))
    }

    func testDiskGrowsOnlyWithRoomOnTheMacAndUpToTheCap() {
        XCTAssertEqual(GuestHealth.grownDiskGB(currentGB: 16, hostFreeGB: 200), 24)
        XCTAssertNil(GuestHealth.grownDiskGB(currentGB: 16, hostFreeGB: 30))
        XCTAssertNil(GuestHealth.grownDiskGB(currentGB: 124, hostFreeGB: 500))
    }

    func testBootScriptCleansCachesAndCapsTaskMemory() {
        let script = HarnessPlugins.bootScript(internet: false, whisper: false) ?? ""
        XCTAssertTrue(script.contains("[ \"${before:-0}\" -ge 85 ] || exit 0"))
        XCTAssertTrue(script.contains("apt-get clean"))
        XCTAssertTrue(script.contains("! -name huggingface"))
        XCTAssertTrue(script.contains("-mtime +7 -delete"))
        XCTAssertTrue(script.contains("echo \"diskguard: before=$before after=$after freed_mb=$freed\""))
        XCTAssertTrue(script.contains("OnUnitActiveSec=10min"))
        XCTAssertTrue(script.contains("OOMPolicy=continue"))
        XCTAssertTrue(script.contains("MemoryMax=92%"))
        XCTAssertTrue(script.contains("echo 500 > /proc/$pid/oom_score_adj"))
        XCTAssertTrue(script.contains("*harness_mcp.py*|*harness_widgets.py*"))
        XCTAssertFalse(script.contains("\n    apt-get"))
    }

    func testSkillRepairAddsFrontMatterOnlyWhereMissing() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("skills-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let broken = root.appendingPathComponent("devops/github")
        let fine = root.appendingPathComponent("video")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fine, withIntermediateDirectories: true)
        try "\n# GitHub\n\nUse gh to open pull requests.\n".write(to: broken.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        let good = "---\nname: video\ndescription: Burn subtitles\n---\n\nSteps\n"
        try good.write(to: fine.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        let script = root.appendingPathComponent("repair_skills.py")
        try GuestHealth.repairSkills.write(to: script, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-I", script.path, root.path]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let printed = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertEqual(printed, "skills: added the missing front matter to github\n")
        let repaired = try String(contentsOf: broken.appendingPathComponent("SKILL.md"), encoding: .utf8)
        XCTAssertEqual(repaired, "---\nname: github\ndescription: \"GitHub\"\n---\n\n# GitHub\n\nUse gh to open pull requests.\n")
        XCTAssertEqual(try String(contentsOf: fine.appendingPathComponent("SKILL.md"), encoding: .utf8), good)
    }

    func testBootstrapRepairsSkillsAndSoulAsksToSaveThem() {
        let script = GuestScripts.bootstrap(config: .default, agentAPIKey: "k")
        XCTAssertTrue(script.contains("fetch repair_skills.py"))
        XCTAssertEqual(GuestFiles.file(named: "repair_skills.py", config: .default), GuestHealth.repairSkills)
        XCTAssertTrue(GuestFiles.soul(config: .default).contains("save what worked as a skill with skill_manage"))
    }
}
