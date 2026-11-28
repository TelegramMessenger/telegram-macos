import XCTest
@testable import HarnessCore

private final class FakeUpdateDriver: AgentUpdateDriver {
    var blocker: String?
    var busyPolls = 0
    var room = true
    var cloneFails = false
    var updateExit = "0"
    var smokeFails = false
    var installed = "v0.22.6"
    var servers = ["harness", "telegram"]
    var serversAfter: [String]?
    var logErrors = ""
    var reportsAfter: String?
    var silentProbesAfter = 0
    private(set) var events: [String] = []
    private(set) var launches: [String] = []
    private(set) var marks = 0
    private(set) var pauses = 0
    private var updated = false

    var isIdle: Bool {
        if busyPolls > 0 {
            busyPolls -= 1
            return false
        }
        return true
    }

    func hasRoom() -> Bool { room }

    func stopVM() -> Result<Void, HarnessFailure> {
        events.append("stop")
        return .success(())
    }

    func startVM() -> Result<Void, HarnessFailure> {
        events.append("start")
        return .success(())
    }

    func makeRestorePoint() -> Result<Void, HarnessFailure> {
        events.append("clone")
        return cloneFails ? .failure(HarnessFailure("no clone")) : .success(())
    }

    func restoreRestorePoint() -> Result<Void, HarnessFailure> {
        events.append("restore")
        updated = false
        return .success(())
    }

    func run(_ command: String, timeout: Int) -> Result<VMCommandResult, HarnessFailure> {
        if command == HermesInstaller.probeCommand {
            if updated, silentProbesAfter > 0 {
                silentProbesAfter -= 1
                return .failure(HarnessFailure("the VM didn't answer in time"))
            }
            let version = updated ? (reportsAfter ?? "v0.22.7") : installed
            let list = updated ? (serversAfter ?? servers) : servers
            return .success(VMCommandResult(code: 0, seconds: 0, output: "tag=\(version)\ncommit=\(String(repeating: "a", count: 40))\nline=Hermes Agent \(version)\nservers-begin\n\(list.joined(separator: "\n"))\nservers-end\n"))
        }
        if command == AgentUpdater.networkWait {
            events.append("network")
            return .success(VMCommandResult(code: 0, seconds: 0, output: ""))
        }
        if command.contains("setsid bash -c") {
            events.append("update")
            launches.append(command)
            return .success(VMCommandResult(code: 0, seconds: 0, output: "started"))
        }
        if command.hasPrefix("cat ") {
            updated = updateExit == "0"
            return .success(VMCommandResult(code: 0, seconds: 0, output: updateExit + "\n"))
        }
        if command == HermesInstaller.logMarkCommand {
            events.append("mark")
            marks += 1
            return .success(VMCommandResult(code: 0, seconds: 0, output: ""))
        }
        if command == HermesInstaller.logScanCommand {
            return .success(VMCommandResult(code: 0, seconds: 0, output: logErrors))
        }
        return .success(VMCommandResult(code: 0, seconds: 0, output: ""))
    }

    func smokeTurn() -> Result<Void, HarnessFailure> {
        events.append("smoke")
        return smokeFails && updated ? .failure(HarnessFailure("no reply")) : .success(())
    }

    func pause(_ seconds: TimeInterval) {
        pauses += 1
    }

    func log(_ text: String) {
    }

    func installReplaced() {
        events.append("replaced")
    }

    var reinstallsSameVersion = false
}

final class AgentUpdateTests: XCTestCase {
    private let release = HermesRelease(tag: "v0.22.7", commit: "b200f5bc60e31588ba2cb60e288029c4a54ba5fa", url: "https://github.com/NousResearch/hermes-agent/releases/tag/v0.22.7")

    func testVersionsParseAndCompareLikeReleases() {
        XCTAssertEqual(AgentVersion("v0.22.7"), AgentVersion(major: 0, minor: 22, patch: 7))
        XCTAssertEqual(AgentVersion("0.22.7"), AgentVersion("v0.22.7"))
        XCTAssertEqual(AgentVersion("Hermes Agent v0.22.7 (b200f5b)")?.description, "v0.22.7")
        XCTAssertEqual(AgentVersion("v1.2")?.description, "v1.2.0")
        XCTAssertNil(AgentVersion("unknown"))
        XCTAssertLessThan(AgentVersion("v0.22.6")!, AgentVersion("v0.22.7")!)
        XCTAssertLessThan(AgentVersion("v0.9.9")!, AgentVersion("v0.10.0")!)
        XCTAssertLessThan(AgentVersion("v1.0.0-rc.1")!, AgentVersion("v1.0.0")!)
        XCTAssertLessThan(AgentVersion("v1.0.0-rc.2")!, AgentVersion("v1.0.0-rc.10")!)
        XCTAssertLessThan(AgentVersion("v1.0.0-alpha")!, AgentVersion("v1.0.0-beta")!)
        XCTAssertTrue(AgentVersion("v1.0.0-rc.1")!.isPrerelease)
        XCTAssertTrue(HermesCompatibility.isTested(AgentVersion("v0.22.7")!))
        XCTAssertFalse(HermesCompatibility.isTested(AgentVersion("v0.23.0")!))
    }

    func testTheLatestReleaseIsCheckedDailyWithAnETagAndFallsBackToTheRedirect() {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var requests: [URLRequest] = []
        var answer: (Int, [String: String], Data, URL?)? = (200, ["ETag": "\"abc\""], Data(#"{"tag_name":"v0.22.7","target_commitish":"b200f5bc60e31588ba2cb60e288029c4a54ba5fa","html_url":"https://github.com/NousResearch/hermes-agent/releases/tag/v0.22.7","published_at":"2026-11-03T21:53:16Z","prerelease":false,"draft":false}"#.utf8), nil)
        let cache = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("hermes-release-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: cache) }
        let releases = HermesReleases(cacheURL: cache, fetch: { request in
            requests.append(request)
            if request.httpMethod == "HEAD" {
                return (200, [:], Data(), URL(string: "https://github.com/NousResearch/hermes-agent/releases/tag/v0.22.8"))
            }
            return answer
        }, now: { now })

        let first = releases.latest()
        XCTAssertEqual(first?.tag, "v0.22.7")
        XCTAssertEqual(first?.commit, release.commit)
        XCTAssertNotNil(first?.publishedAt)
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(releases.latest(), first, "a second look the same day uses the cache")
        XCTAssertEqual(requests.count, 1)

        now = now.addingTimeInterval(HermesReleases.checkInterval + 1)
        answer = (304, [:], Data(), nil)
        XCTAssertEqual(releases.latest(), first)
        XCTAssertEqual(requests.last?.value(forHTTPHeaderField: "If-None-Match"), "\"abc\"")
        XCTAssertEqual(HermesReleases(cacheURL: cache, fetch: { _ in nil }).cached, first, "the cache survives a restart")

        answer = (403, [:], Data("rate limited".utf8), nil)
        let fallback = releases.latest(force: true)
        XCTAssertEqual(fallback?.tag, "v0.22.8")
        XCTAssertNil(fallback?.commit, "a redirect doesn't tell the commit")
        XCTAssertEqual(requests.last?.httpMethod, "HEAD")

        XCTAssertNil(HermesReleases.parse(api: Data(#"{"tag_name":"v0.23.0-rc.1","prerelease":true}"#.utf8)))
        XCTAssertNil(HermesReleases.parse(api: Data(#"{"tag_name":"v1; rm -rf /"}"#.utf8)))
    }

    func testSetupsAndUpdatesUseTheReleaseInstallerPinnedToItsCommit() {
        XCTAssertEqual(HermesInstaller.scriptURL(release), "https://raw.githubusercontent.com/NousResearch/hermes-agent/v0.22.7/scripts/install.sh")
        XCTAssertEqual(HermesInstaller.scriptURL(nil), HermesInstaller.mainScript)
        XCTAssertEqual(HermesInstaller.arguments(channel: "stable", release: release), "--non-interactive --skip-browser --skip-computer-use --channel stable --commit b200f5bc60e31588ba2cb60e288029c4a54ba5fa")
        XCTAssertEqual(HermesInstaller.arguments(channel: "stable", release: nil), "--non-interactive --skip-browser --skip-computer-use --channel stable")
        XCTAssertEqual(HermesInstaller.arguments(channel: "main", release: release), "--non-interactive --skip-browser --skip-computer-use --channel main", "main follows the branch tip, never a pin")
        XCTAssertEqual(HermesInstaller.arguments(channel: "$(reboot)", release: nil), "--non-interactive --skip-browser --skip-computer-use --channel stable")
        XCTAssertNil(HermesRelease(tag: "v0.22.7", commit: "main", url: "").commit, "a branch name isn't a commit")

        let userData = GuestScripts.userData(config: .default, hermes: release)
        XCTAssertTrue(userData.contains("hermes-agent/v0.22.7/scripts/install.sh -o /tmp/hermes-install.sh"))
        XCTAssertTrue(userData.contains("--commit b200f5bc60e31588ba2cb60e288029c4a54ba5fa"))
        XCTAssertTrue(GuestScripts.userData(config: .default).contains("hermes-agent/main/scripts/install.sh"), "without a release lookup the setup falls back to main")

        let script = HermesInstaller.updateScript(release, channel: "stable")
        XCTAssertTrue(script.contains("fetch --force --tags origin main"))
        XCTAssertTrue(script.contains("v0.22.7/scripts/install.sh"))
        XCTAssertTrue(script.contains("--commit b200f5bc60e31588ba2cb60e288029c4a54ba5fa"))
        XCTAssertTrue(HermesInstaller.updateScript(HermesRelease(tag: "v0.22.8", commit: nil, url: ""), channel: "stable").contains("hermes\" update"))
    }

    func testTheInstalledVersionIsReadFromTheProbe() {
        let install = AgentInstall.parse("tag=v0.22.6\ncommit=\(String(repeating: "b", count: 40))\nline=Hermes Agent v0.22.6\nservers-begin\nharness\ntelegram\nservers-end\n")
        XCTAssertEqual(install.version, AgentVersion("v0.22.6"))
        XCTAssertEqual(install.servers, ["harness", "telegram"])
        XCTAssertEqual(AgentInstall.parse("tag=\ncommit=\nline=hermes 0.21.0\nservers-begin\nservers-end").version, AgentVersion("v0.21.0"), "an untagged checkout falls back to hermes --version")
        XCTAssertEqual(AgentInstall.parse("line=").label, "unknown")
    }

    func testAnUpdateMakesARestorePointUpdatesRestartsAndChecks() {
        let driver = FakeUpdateDriver()
        var steps: [AgentUpdateStep] = []
        let outcome = AgentUpdater(driver: driver).run(target: release) { steps.append($0) }
        XCTAssertEqual(outcome, .updated(from: "v0.22.6", to: "v0.22.7"))
        XCTAssertEqual(steps, [.waitingForIdle, .restorePoint, .updating, .restarting, .checking])
        XCTAssertEqual(driver.events, ["stop", "clone", "start", "network", "update", "mark", "replaced", "stop", "start", "smoke"], "a gateway blocked by the integrity check opens once the new install is in place, before the restart and the test reply")
    }

    func testABlockedAgentOnTheTargetVersionIsReinstalledInsteadOfCalledUpToDate() {
        let driver = FakeUpdateDriver()
        driver.installed = "v0.22.7"
        XCTAssertEqual(AgentUpdater(driver: driver).run(target: release), .upToDate("v0.22.7"))
        let blocked = FakeUpdateDriver()
        blocked.installed = "v0.22.7"
        blocked.reinstallsSameVersion = true
        _ = AgentUpdater(driver: blocked).run(target: release)
        XCTAssertTrue(blocked.events.contains("update"), "a gateway blocked by the integrity check needs the reinstall even when the version already matches")
        XCTAssertTrue(blocked.events.contains("replaced"))
    }

    func testAFailedCheckPutsTheOldDiskBack() {
        let driver = FakeUpdateDriver()
        driver.smokeFails = true
        var steps: [AgentUpdateStep] = []
        let outcome = AgentUpdater(driver: driver).run(target: release) { steps.append($0) }
        XCTAssertEqual(outcome, .rolledBack(failed: "v0.22.7", check: "a test reply (no reply)", kept: "v0.22.6", blamesRelease: true))
        XCTAssertEqual(steps.last, .rollingBack)
        XCTAssertEqual(Array(driver.events.suffix(4)), ["stop", "restore", "start", "smoke"])
        XCTAssertTrue(outcome.message.contains("kept v0.22.6"))

        let wrongVersion = FakeUpdateDriver()
        wrongVersion.reportsAfter = "v0.22.6"
        guard case let .rolledBack(_, check, _, blamed) = AgentUpdater(driver: wrongVersion).run(target: release) else {
            return XCTFail("a version that didn't move rolls back")
        }
        XCTAssertTrue(check.contains("version check"))
        XCTAssertTrue(blamed)

        let lostServer = FakeUpdateDriver()
        lostServer.serversAfter = ["harness"]
        guard case let .rolledBack(_, toolCheck, _, _) = AgentUpdater(driver: lostServer).run(target: release) else {
            return XCTFail("a missing MCP server rolls back")
        }
        XCTAssertTrue(toolCheck.contains("telegram"))

        let logged = FakeUpdateDriver()
        logged.logErrors = "MCP server telegram failed to start"
        guard case .rolledBack = AgentUpdater(driver: logged).run(target: release) else {
            return XCTFail("tool load errors in the logs roll back")
        }

        let failedCommand = FakeUpdateDriver()
        failedCommand.updateExit = "11"
        guard case let .rolledBack(_, commandCheck, _, offline) = AgentUpdater(driver: failedCommand).run(target: release) else {
            return XCTFail("a failed update command rolls back")
        }
        XCTAssertEqual(commandCheck, "the update command (exit 11)")
        XCTAssertFalse(offline, "a download that failed isn't the release's fault")
        XCTAssertTrue(failedCommand.events.contains("restore"))
        XCTAssertEqual(failedCommand.marks, 0)

        let brokenInstaller = FakeUpdateDriver()
        brokenInstaller.updateExit = "3"
        guard case let .rolledBack(_, _, _, broken) = AgentUpdater(driver: brokenInstaller).run(target: release) else {
            return XCTFail("a failed installer rolls back")
        }
        XCTAssertTrue(broken, "the release's own installer failing is the release's fault")
    }

    func testAVersionCheckRightAfterTheRestartIsAskedAgainBeforeRollingBack() {
        let slow = FakeUpdateDriver()
        slow.silentProbesAfter = AgentUpdater.probeAttempts - 1
        let outcome = AgentUpdater(driver: slow).run(target: release)
        XCTAssertFalse(slow.events.contains("restore"), "\(outcome)")
        XCTAssertEqual(slow.silentProbesAfter, 0)
        XCTAssertGreaterThanOrEqual(slow.pauses, AgentUpdater.probeAttempts - 1)

        let silent = FakeUpdateDriver()
        silent.silentProbesAfter = AgentUpdater.probeAttempts
        guard case let .rolledBack(_, check, _, _) = AgentUpdater(driver: silent).run(target: release) else {
            return XCTFail("a Hermes that never answers rolls back")
        }
        XCTAssertTrue(check.contains("version check"))
        XCTAssertTrue(silent.events.contains("restore"))
    }

    func testTheLogCheckOnlyReadsWhatHermesLoggedSinceTheUpdateStarted() throws {
        let driver = FakeUpdateDriver()
        _ = AgentUpdater(driver: driver).run(target: release)
        let launch = try XCTUnwrap(driver.launches.first)
        let mark = try XCTUnwrap(launch.range(of: HermesInstaller.logMarkCommand))
        let start = try XCTUnwrap(launch.range(of: "setsid bash -c"))
        XCTAssertLessThan(mark.lowerBound, start.lowerBound, "the log sizes are written down before the update starts")
        XCTAssertEqual(driver.marks, 1, "and again once it finished, so what the old agent logged while it ran doesn't count")

        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("log-scan-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        let logs = root.appendingPathComponent("home/.hermes/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("home/.harness", isDirectory: true), withIntermediateDirectories: true)
        let shim = bin.appendingPathComponent("stat")
        try "#!/bin/bash\n[ \"$1\" = \"-c\" ] || exec /usr/bin/stat \"$@\"\nformat=${2//%s/%z}\nformat=${format//%n/%N}\nshift 2\nexec /usr/bin/stat -f \"$format\" \"$@\"\n".write(to: shim, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shim.path)

        func guest(_ command: String) throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-c", command]
            var environment = ProcessInfo.processInfo.environment
            environment["HOME"] = root.appendingPathComponent("home").path
            environment["PATH"] = bin.path + ":/usr/bin:/bin"
            process.environment = environment
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            let output = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: output, as: UTF8.self)
        }
        func append(_ text: String, to name: String) throws {
            let file = logs.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: file.path) {
                FileManager.default.createFile(atPath: file.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: file)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
            try handle.close()
        }

        try append("2026-11-06 09:49:47 WARNING agent.tool_executor: Tool execute_code returned error Traceback\nTraceback (most recent call last):\n", to: "agent.log")
        try append("MCP server telegram failed to start\n", to: "errors.log")
        try append("started\n", to: "gateway.log")
        XCTAssertNoThrow(try guest(HermesInstaller.logMarkCommand))
        XCTAssertEqual(try guest(HermesInstaller.logScanCommand), "", "errors from before the update don't fail it")

        try append("2026-11-13 WARNING agent.tool_executor: Tool execute_code returned error Traceback\n", to: "agent.log")
        try append("ready\n", to: "errors.log")
        XCTAssertEqual(try guest(HermesInstaller.logScanCommand), "", "a user's code failing in a tool isn't a tool that failed to load")

        try append("Traceback (most recent call last):\n", to: "agent.log")
        try FileManager.default.moveItem(at: logs.appendingPathComponent("gateway.log"), to: logs.appendingPathComponent("gateway.log.1"))
        try append("MCP server harness failed to start\n", to: "gateway.log")
        try append("Traceback in a new log\n", to: "mcp.log")
        let found = try guest(HermesInstaller.logScanCommand).split(separator: "\n").map(String.init).sorted()
        XCTAssertEqual(found, ["MCP server harness failed to start", "Traceback (most recent call last):", "Traceback in a new log"], "new lines, a rotated log and a new log are all read")

        try FileManager.default.removeItem(at: logs.appendingPathComponent("mcp.log"))
        XCTAssertNoThrow(try guest(HermesInstaller.logMarkCommand))
        let locked = logs.appendingPathComponent("locked.log")
        try append("Traceback hidden\n", to: "locked.log")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path) }
        XCTAssertEqual(try guest(HermesInstaller.logScanCommand), "", "a log that can't be read doesn't fail the update with its error message")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path)
        try FileManager.default.removeItem(at: locked)

        XCTAssertNoThrow(try guest(HermesInstaller.logMarkCommand))
        let gateway = logs.appendingPathComponent("gateway.log")
        let handle = try FileHandle(forWritingTo: gateway)
        try handle.truncate(atOffset: 0)
        try handle.close()
        try append("MCP server telegram failed to start, logged again from the top\n", to: "gateway.log")
        XCTAssertEqual(try guest(HermesInstaller.logScanCommand), "MCP server telegram failed to start, logged again from the top\n", "a log emptied in place and grown past its old size is read from the start")
    }

    func testAVersionThatFailedIsNotTriedAgainOnItsOwn() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("agent-update-\(UUID().uuidString)/AgentHarness", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let paths = HarnessPaths(root: root)
        let harness = try Harness(paths: paths, secrets: SecretStore(service: "org.telegram.agent-harness.tests.update-failed.\(getpid())"))
        harness.handlesSignals = false
        try HarnessConfig.default.save(to: paths.config)
        let newer = HermesRelease(tag: "v0.22.8", commit: nil, url: "")
        XCTAssertTrue(harness.updatesAutomatically(to: release))
        harness.recordAgentUpdateFailure(release)
        XCTAssertFalse(harness.updatesAutomatically(to: release), "the night after a rollback doesn't try the same version every hour")
        XCTAssertTrue(harness.updatesAutomatically(to: newer), "a newer release is tried")
        harness.recordAgentUpdate(HermesRelease(tag: "v0.22.6", commit: nil, url: ""))
        XCTAssertFalse(harness.updatesAutomatically(to: release), "bringing back an older version after a VM reset doesn't forget the failure")
        harness.recordAgentUpdate(newer)
        XCTAssertTrue(harness.updatesAutomatically(to: release))
        XCTAssertEqual(try harness.loadConfig().agentFailedVersion, "")
    }

    func testNothingChangesWhenTheRestorePointCantBeMade() {
        let driver = FakeUpdateDriver()
        driver.cloneFails = true
        guard case let .aborted(reason) = AgentUpdater(driver: driver).run(target: release) else {
            return XCTFail("no restore point, no update")
        }
        XCTAssertTrue(reason.contains("restore point"))
        XCTAssertEqual(driver.events, ["stop", "clone", "start"])
    }

    func testTheUpdateWaitsForIdleAndRefusesBlockedOrCurrentAgents() {
        let busy = FakeUpdateDriver()
        busy.busyPolls = 3
        XCTAssertEqual(AgentUpdater(driver: busy).run(target: release), .updated(from: "v0.22.6", to: "v0.22.7"))
        XCTAssertGreaterThanOrEqual(busy.pauses, 3)

        let alwaysBusy = FakeUpdateDriver()
        alwaysBusy.busyPolls = Int.max
        guard case .aborted = AgentUpdater(driver: alwaysBusy).run(target: release) else {
            return XCTFail("a busy agent is never interrupted")
        }
        XCTAssertTrue(alwaysBusy.events.isEmpty)

        let unplugged = FakeUpdateDriver()
        unplugged.blocker = VMStorage.missingMessage(volume: "T7")
        XCTAssertEqual(AgentUpdater(driver: unplugged).run(target: release), .aborted(VMStorage.missingMessage(volume: "T7")))
        XCTAssertTrue(unplugged.events.isEmpty)

        let current = FakeUpdateDriver()
        current.installed = "v0.22.7"
        XCTAssertEqual(AgentUpdater(driver: current).run(target: release), .upToDate("v0.22.7"))
        XCTAssertTrue(current.events.isEmpty)

        let full = FakeUpdateDriver()
        full.room = false
        guard case .aborted = AgentUpdater(driver: full).run(target: release) else {
            return XCTFail("no room, no update")
        }
        XCTAssertTrue(full.events.isEmpty)
    }

    func testAnUpdateSaysWhyItCantRunYet() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("agent-update-\(UUID().uuidString)/AgentHarness", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let paths = HarnessPaths(root: root)
        let harness = try Harness(paths: paths, secrets: SecretStore(service: "org.telegram.agent-harness.tests.update-blocker.\(getpid())"))
        harness.handlesSignals = false
        try HarnessConfig.default.save(to: paths.config)
        XCTAssertEqual(harness.updateBlocker, "set up the VM first")
        try FileManager.default.createDirectory(at: paths.baseDisk.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 16).write(to: paths.baseDisk)
        let expected: [(HarnessPhase, String?)] = [(.provisioning, "the VM is being set up"), (.installingPlugin, "a plugin is being installed"), (.stopped, "start the agent first"), (.starting, "start the agent first"), (.failed, "start the agent first"), (.ready, nil)]
        for (phase, blocker) in expected {
            harness.setPhase(phase)
            XCTAssertEqual(harness.updateBlocker, blocker, phase.rawValue)
        }
    }

    func testTheUpdatedVersionIsRememberedForAResetVM() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("agent-update-\(UUID().uuidString)/AgentHarness", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let paths = HarnessPaths(root: root)
        let harness = try Harness(paths: paths, secrets: SecretStore(service: "org.telegram.agent-harness.tests.update.\(getpid())"))
        harness.handlesSignals = false
        try HarnessConfig.default.save(to: paths.config)
        XCTAssertNil(harness.desiredAgent)
        harness.recordAgentUpdate(release)
        XCTAssertEqual(harness.desiredAgent, release)
        XCTAssertEqual(try harness.loadConfig().agentVersion, "v0.22.7")
        XCTAssertFalse(try harness.loadConfig().autoUpdateAgent)
        try harness.setAutoUpdateAgent(true)
        XCTAssertTrue(try harness.loadConfig().autoUpdateAgent)

        try FileManager.default.createDirectory(at: paths.vm, withIntermediateDirectories: true)
        try Data(repeating: 3, count: 8192).write(to: paths.disk)
        XCTAssertNoThrow(try harness.makeUpdateRestorePoint().get())
        try Data(repeating: 9, count: 8192).write(to: paths.disk)
        XCTAssertNoThrow(try harness.restoreUpdateRestorePoint().get())
        XCTAssertEqual(try Data(contentsOf: paths.disk), Data(repeating: 3, count: 8192), "the disk from before the update is back")
        XCTAssertFalse(harness.hasUpdateRestorePoint)

        XCTAssertNoThrow(try harness.makeUpdateRestorePoint().get())
        harness.settleUpdateRestorePoint(realTurn: false)
        XCTAssertTrue(harness.hasUpdateRestorePoint, "a fresh restore point is kept")
        harness.settleUpdateRestorePoint(realTurn: false, now: Date().addingTimeInterval(Harness.restorePointLifetime + 60))
        XCTAssertFalse(harness.hasUpdateRestorePoint, "a day old restore point is removed")
        XCTAssertNoThrow(try harness.makeUpdateRestorePoint().get())
        harness.settleUpdateRestorePoint(realTurn: true)
        XCTAssertFalse(harness.hasUpdateRestorePoint, "the first real answer removes it")

        let tenDaysAgo = Date().addingTimeInterval(-10 * 86_400)
        try FileManager.default.setAttributes([.creationDate: tenDaysAgo], ofItemAtPath: paths.disk.path)
        XCTAssertNoThrow(try harness.makeUpdateRestorePoint().get())
        harness.settleUpdateRestorePoint(realTurn: false)
        XCTAssertTrue(harness.hasUpdateRestorePoint, "a copy of an old disk is still a fresh restore point, not one to delete minutes later")

        try Data(repeating: 3, count: 8192).write(to: paths.disk)
        XCTAssertNoThrow(try harness.makeUpdateRestorePoint().get())
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.updateInProgress.path))
        try Data(repeating: 9, count: 8192).write(to: paths.disk)
        harness.recoverInterruptedUpdate()
        XCTAssertEqual(try Data(contentsOf: paths.disk), Data(repeating: 3, count: 8192), "an update cut off by a quit or power loss is undone at the next start")
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.updateInProgress.path))
        XCTAssertFalse(harness.hasUpdateRestorePoint)
        harness.recoverInterruptedUpdate()
        XCTAssertEqual(try Data(contentsOf: paths.disk), Data(repeating: 3, count: 8192))

        XCTAssertTrue(harness.beginUpdate())
        XCTAssertNoThrow(try harness.makeUpdateRestorePoint().get())
        try Data(repeating: 5, count: 8192).write(to: paths.disk)
        harness.recoverInterruptedUpdate()
        XCTAssertEqual(try Data(contentsOf: paths.disk), Data(repeating: 5, count: 8192), "an update that is still running isn't undone by its own restart")
        harness.endUpdate()
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.updateInProgress.path), "a finished update leaves no marker")
    }
}
