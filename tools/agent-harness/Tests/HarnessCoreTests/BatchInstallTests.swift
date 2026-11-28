import XCTest
@testable import HarnessCore

final class BatchInstallTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("batch-\(UUID().uuidString)", isDirectory: true)
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        for folder in ["bin", "log", "run", "addons"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder, isDirectory: true), withIntermediateDirectories: true)
        }
        let stubs = [
            "getent": "exit 0",
            "apt-get": "echo \"$*\" >> \"\(root.path)/apt.calls\"",
            "flock": "shift; exec \"$@\"",
            "sync": "exit 0",
            "poweroff": "exit 0",
            "systemctl": "exit 0",
            "harness-log": "cat >> \"\(root.path)/guest.log\"",
        ]
        for (name, body) in stubs {
            let file = bin.appendingPathComponent(name)
            try "#!/bin/bash\n\(body)\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func plugin(_ id: String, _ script: String, memory: UInt64 = 0) -> HarnessPlugin {
        return HarnessPlugin(id: id, name: id.uppercased(), summary: "", detail: "", capability: id, symbol: "", downloadMB: 0, version: 1, minimumMemoryMB: memory, installScript: script)
    }

    private func run(_ plugins: [HarnessPlugin], setup: Bool = false) throws -> String {
        let script = (setup ? HarnessPlugins.setupScript(together: plugins) : HarnessPlugins.maintenanceScript(together: plugins))
            .replacingOccurrences(of: "/usr/local/bin/harness-log", with: root.appendingPathComponent("bin/harness-log").path)
            .replacingOccurrences(of: "/var/log/", with: root.appendingPathComponent("log").path + "/")
            .replacingOccurrences(of: HarnessPlugins.addonMarkers, with: root.appendingPathComponent("addons").path)
            .replacingOccurrences(of: "/run/", with: root.appendingPathComponent("run").path + "/")
        let file = root.appendingPathComponent("batch.sh")
        try script.write(to: file, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [file.path]
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = root.appendingPathComponent("bin").path + ":" + (environment["PATH"] ?? "/usr/bin:/bin")
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        process.waitUntilExit()
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    private func marker(_ id: String) -> Bool {
        return FileManager.default.fileExists(atPath: root.appendingPathComponent("addons/\(id)").path)
    }

    func testPluginsInstallAtTheSameTimeInOneBoot() throws {
        func job(_ id: String, waitsFor other: String, package: String) -> HarnessPlugin {
            let flags = root.path
            return plugin(id, """
            report "plugin \(id): working"
            touch "\(flags)/\(id).started"
            for attempt in $(seq 1 100); do [ -f "\(flags)/\(other).started" ] && break; sleep 0.1; done
            [ -f "\(flags)/\(other).started" ] || fail "ran alone"
            apt-get install -y \(package) >>"$LOG" 2>&1 || fail "apt"
            report "plugin \(id): done"
            """)
        }
        let output = try run([job("first", waitsFor: "second", package: "one"), job("second", waitsFor: "first", package: "two")])
        XCTAssertTrue(output.contains("\(GuestScripts.provisionSucceeded) first second"), "each job saw the other one running: \(output)")
        XCTAssertTrue(marker("first"))
        XCTAssertTrue(marker("second"))
        let calls = try String(contentsOf: root.appendingPathComponent("apt.calls"), encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(calls.first, "update", "the package lists are refreshed once, before the jobs")
        XCTAssertEqual(Set(calls.dropFirst()), ["install -y one", "install -y two", "clean"])
        XCTAssertEqual(calls.filter { $0 == "update" }.count, 1)
    }

    func testOneFailedPluginFailsTheBootButTheOthersFinish() throws {
        let good = plugin("good", """
        sleep 1
        report "plugin good: done"
        """)
        let bad = plugin("bad", """
        fail "boom"
        report "plugin bad: never"
        """)
        let output = try run([good, bad])
        XCTAssertTrue(output.contains("plugin good: done"), output)
        XCTAssertTrue(output.contains("plugin bad: failed: boom"), output)
        XCTAssertFalse(output.contains("plugin bad: never"))
        XCTAssertTrue(output.contains("\(GuestScripts.provisionFailed) bad"), output)
        XCTAssertFalse(output.contains(GuestScripts.provisionSucceeded))
        XCTAssertFalse(marker("good"), "a failed boot is thrown away, so nothing is marked installed")
    }

    func testDefaultPluginsMakeValidBash() throws {
        let defaults = HarnessPlugins.defaults.compactMap { $0 == HarnessPlugins.toolboxId ? HarnessPlugins.toolbox() : HarnessPlugins.plugin(id: $0) }
        XCTAssertEqual(defaults.count, HarnessPlugins.defaults.count)
        let file = root.appendingPathComponent("defaults.sh")
        try HarnessPlugins.maintenanceScript(together: defaults).write(to: file, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-n", file.path]
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }

    func testDuringSetupEachPluginReportsItsOwnResultWithoutStoppingTheVM() throws {
        let good = plugin("toolbox", """
        apt-get install -y big >>"$LOG" 2>&1 || fail "apt"
        report "plugin toolbox: done"
        """)
        let bad = plugin("memory", """
        apt-get install -y small >>"$LOG" 2>&1 || fail "apt"
        fail "boom"
        """)
        let output = try run([good, bad], setup: true)
        XCTAssertTrue(output.contains("plugin toolbox: installed"), output)
        XCTAssertTrue(output.contains("plugin memory: failed: boom"), output)
        XCTAssertFalse(output.contains("plugin memory: installed"), output)
        XCTAssertFalse(output.contains(GuestScripts.provisionSucceeded), "the provision script reports the result, not this one")
        XCTAssertFalse(output.contains(GuestScripts.provisionFailed))
        XCTAssertTrue(marker("toolbox"))
        XCTAssertFalse(marker("memory"))
        let calls = try String(contentsOf: root.appendingPathComponent("apt.calls"), encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertFalse(calls.contains("update"), "cloud-init refreshed the package lists moments ago")
    }

    func testDuringSetupSmallAptStepsRunFirstAndEachPluginReportsWhenItEnds() throws {
        let flags = root.path
        var slow = plugin("memory", """
        apt-get install -y small >>"$LOG" 2>&1 || fail "apt"
        for attempt in $(seq 1 50); do [ -f "\(flags)/toolbox.done" ] && break; sleep 0.1; done
        report "plugin memory: done"
        """)
        slow.aptFirst = """
        apt-get install -y small >>"$LOG" 2>&1
        """
        let quick = plugin("toolbox", """
        apt-get install -y big >>"$LOG" 2>&1 || fail "apt"
        touch "\(flags)/toolbox.done"
        """)
        let output = try run([quick, slow], setup: true)
        let lines = output.split(separator: "\n").map(String.init)
        let toolbox = try XCTUnwrap(lines.firstIndex(of: "plugin toolbox: installed"), output)
        let memory = try XCTUnwrap(lines.firstIndex(of: "plugin memory: installed"), output)
        XCTAssertLessThan(toolbox, memory, "a plugin that ends first is reported first")
        let calls = try String(contentsOf: root.appendingPathComponent("apt.calls"), encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(Array(calls.prefix(2)), ["install -y small", "install -y small"], "the small apt step runs before any job, so no job waits behind the toolbox")
    }

    func testTheProvisionScriptIsValidBash() throws {
        let userData = GuestScripts.userData(config: .default)
        let start = try XCTUnwrap(userData.range(of: "- path: /usr/local/bin/harness-provision"))
        let end = try XCTUnwrap(userData.range(of: "runcmd:", range: start.upperBound ..< userData.endIndex))
        let lines = userData[start.upperBound ..< end.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).dropFirst(3)
        let body = lines.map { $0.hasPrefix("      ") ? String($0.dropFirst(6)) : String($0) }.joined(separator: "\n")
        XCTAssertTrue(body.hasPrefix("#!/bin/bash"), String(body.prefix(80)))
        let file = root.appendingPathComponent("provision.sh")
        try body.write(to: file, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-n", file.path]
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        let setup = root.appendingPathComponent("setup.sh")
        let defaults = HarnessPlugins.defaults.compactMap { $0 == HarnessPlugins.toolboxId ? HarnessPlugins.toolbox() : HarnessPlugins.plugin(id: $0) }
        try HarnessPlugins.setupScript(together: defaults).write(to: setup, atomically: true, encoding: .utf8)
        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/bin/bash")
        check.arguments = ["-n", setup.path]
        try check.run()
        check.waitUntilExit()
        XCTAssertEqual(check.terminationStatus, 0)
    }

    func testProgressLinesNameThePluginWhenSeveralInstall() {
        let pair = [plugin("toolbox", ""), plugin("memory", "")]
        XCTAssertEqual(Harness.guestDetail("plugin memory: downloading the search models", plugins: pair), "MEMORY: downloading the search models")
        XCTAssertEqual(Harness.guestDetail("plugins: waiting for the network", plugins: pair), "waiting for the network")
        XCTAssertEqual(Harness.guestDetail("plugin memory: downloading the search models", plugins: [pair[1]]), "downloading the search models")
        XCTAssertNil(Harness.guestDetail("plugins: waiting for the network", plugins: [pair[1]]))
        XCTAssertNil(Harness.guestDetail("plugin whisper: hi", plugins: pair))
    }
}
