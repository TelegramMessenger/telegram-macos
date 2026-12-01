import XCTest
@testable import HarnessCore

final class PluginInstallProgressTests: XCTestCase {
    func testMarkerParsing() {
        let marker = PluginInstallProgress.marker(in: "plugin whisper: HARNESS_PROGRESS stage=model bytes=42000000 total=148000000")
        XCTAssertEqual(marker, PluginInstallProgress.Marker(stage: .model, bytes: 42_000_000, total: 148_000_000))
        XCTAssertEqual(PluginInstallProgress.marker(in: "plugin whisper: HARNESS_PROGRESS stage=pip"), PluginInstallProgress.Marker(stage: .pip, bytes: nil, total: nil))
        XCTAssertNil(PluginInstallProgress.marker(in: "plugin whisper: downloading the speech model"))
        XCTAssertNil(PluginInstallProgress.marker(in: "plugin whisper: HARNESS_PROGRESS stage=unknown bytes=1"))
        XCTAssertNil(PluginInstallProgress.marker(in: "plugin whisper: HARNESS_PROGRESS bytes=1"))
    }

    func testWhisperInstallRunsThroughEveryStageToDone() {
        let start = Date(timeIntervalSince1970: 1000)
        var progress = PluginInstallProgress(plugin: "whisper", name: "Whisper", startedAt: start, stage: .stopping)
        XCTAssertEqual(progress.label, "Stopping the agent…")
        progress.apply(.preparing(disk: 1, disks: 2))
        XCTAssertEqual(progress.stage, .preparing)
        XCTAssertEqual(progress.step, "Step 1 of 2: the clean VM snapshot")
        progress.apply(.booting)
        progress.apply(.guest("plugin whisper: waiting for the network"))
        XCTAssertEqual(progress.stage, .network)
        progress.apply(.guest("plugin whisper: installing python packages"))
        XCTAssertEqual(progress.stage, .installing)
        XCTAssertEqual(progress.label, "Installing python packages…")
        progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=environment"))
        XCTAssertEqual(progress.stage, .environment)
        progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=pip"))
        progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=pip bytes=120000000"))
        XCTAssertEqual(progress.label, "Installing faster-whisper (120 MB so far)…")
        XCTAssertNil(progress.fraction)
        progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=model bytes=0 total=148000000"))
        XCTAssertEqual(progress.bytes, 0)
        progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=model bytes=74000000 total=148000000"))
        XCTAssertEqual(progress.fraction ?? 0, 0.5, accuracy: 0.001)
        XCTAssertEqual(progress.label, "Downloading the speech model (74 of 148 MB)…")
        progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=model bytes=60000000 total=148000000"))
        XCTAssertEqual(progress.bytes, 74_000_000)
        progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=model bytes=160000000 total=148000000"))
        XCTAssertEqual(progress.fraction ?? 0, 0.99, accuracy: 0.001)
        progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=service"))
        XCTAssertNil(progress.bytes)
        progress.apply(.preparing(disk: 2, disks: 2))
        XCTAssertEqual(progress.step, "Step 2 of 2: the agent's current disk")
        progress.apply(.finished, at: start.addingTimeInterval(95))
        XCTAssertEqual(progress.stage, .done)
        XCTAssertFalse(progress.isActive)
        XCTAssertEqual(progress.elapsed(at: start.addingTimeInterval(500)), 95)
        XCTAssertFalse(progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=pip")))
        XCTAssertEqual(progress.stage, .done)
    }

    func testFailureKeepsTheGuestLogForShowLog() {
        var progress = PluginInstallProgress(plugin: "whisper", name: "Whisper")
        progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=pip"))
        progress.apply(.guest("ERROR: Could not find a version that satisfies the requirement ctranslate2"))
        progress.apply(.guest("plugin whisper: failed: pip install faster-whisper"))
        progress.apply(.failed("The guest stopped without reporting a result"))
        XCTAssertEqual(progress.stage, .failed)
        XCTAssertEqual(progress.label, "The guest stopped without reporting a result")
        XCTAssertEqual(progress.log.first, "ERROR: Could not find a version that satisfies the requirement ctranslate2")
        XCTAssertFalse(progress.log.contains { $0.contains(PluginInstallProgress.marker) })
        XCTAssertFalse(progress.canCancel)
        XCTAssertFalse(progress.apply(.finished))
    }

    func testLateBootingDoesNotMoveBack() {
        var progress = PluginInstallProgress(plugin: "whisper", name: "Whisper")
        progress.apply(.guest("plugin whisper: waiting for the network"))
        progress.apply(.booting)
        XCTAssertEqual(progress.stage, .network)
    }

    func testLogIsBounded() {
        var progress = PluginInstallProgress(plugin: "whisper", name: "Whisper")
        for index in 0..<100 {
            progress.apply(.guest("line \(index)"))
        }
        XCTAssertEqual(progress.log.count, PluginInstallProgress.logLimit)
        XCTAssertEqual(progress.log.last, "line 99")
    }

    func testCancelFromWaitingAndOtherPluginsLinesAreIgnored() {
        var progress = PluginInstallProgress(plugin: "whisper", name: "Whisper", stage: .waiting)
        XCTAssertTrue(progress.canCancel)
        progress.apply(.guest("plugin memory: installing"))
        XCTAssertEqual(progress.stage, .waiting)
        progress.apply(.cancelled)
        XCTAssertEqual(progress.stage, .cancelled)
        XCTAssertEqual(progress.label, "Install cancelled")
        XCTAssertFalse(progress.apply(.booting))
    }

    func testRestartingCannotBeCancelledAndMarkersCannotFakeTerminalStages() {
        var progress = PluginInstallProgress(plugin: "whisper", name: "Whisper")
        progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=done"))
        XCTAssertTrue(progress.isActive)
        progress.apply(.restarting)
        XCTAssertFalse(progress.canCancel)
    }

    func testWhisperScriptReportsEveryStageAndStopsItsWatchers() {
        let script = HarnessPlugins.plugin(id: "whisper")!.installScript
        for stage in ["environment", "pip", "model", "service"] {
            XCTAssertTrue(script.contains("stage=\(stage)"), stage)
        }
        XCTAssertTrue(script.contains("total=\(HarnessPlugins.whisperModelBytes)"))
        XCTAssertEqual(script.components(separatedBy: "watch_size ").count - 1, 2)
        XCTAssertGreaterThanOrEqual(script.components(separatedBy: "stop_watch").count - 1, 5)
    }

    func testWhisperMaintenanceScriptIsValidBash() throws {
        let plugin = HarnessPlugins.plugin(id: "whisper")!
        for script in [HarnessPlugins.maintenanceScript(for: plugin), HarnessPlugins.maintenanceScript(together: [plugin, HarnessPlugins.plugin(id: HarnessPlugins.memoryId)!])] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("whisper-\(UUID().uuidString).sh")
            try script.write(to: url, atomically: true, encoding: .utf8)
            defer { try? FileManager.default.removeItem(at: url) }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-n", url.path]
            let errors = Pipe()
            process.standardError = errors
            try process.run()
            process.waitUntilExit()
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            XCTAssertEqual(process.terminationStatus, 0, message)
        }
    }

    func testProgressMarkersStayOutOfTheJournal() {
        XCTAssertNil(ProxyServer.guestLogLine("plugin whisper: HARNESS_PROGRESS stage=model bytes=1 total=2"))
        XCTAssertEqual(ProxyServer.guestLogLine("plugin whisper: downloading the speech model"), "plugin whisper: downloading the speech model")
    }
}
