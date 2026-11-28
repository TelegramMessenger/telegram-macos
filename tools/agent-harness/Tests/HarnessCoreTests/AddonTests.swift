import XCTest
@testable import HarnessCore

final class AddonTests: XCTestCase {
    private func run(_ arguments: [String]) throws -> (Int32, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "")
    }

    private let addons = [HarnessPlugins.speechId, HarnessPlugins.officeId, HarnessPlugins.devkitId, HarnessPlugins.browserId, HarnessPlugins.searchId]

    func testEveryAddonIsListedWithAGuideAndMarker() throws {
        XCTAssertEqual(Set(HarnessPlugins.all.map(\.id)).count, HarnessPlugins.all.count)
        for id in addons {
            let plugin = try XCTUnwrap(HarnessPlugins.plugin(id: id))
            XCTAssertFalse(plugin.guide.isEmpty, id)
            XCTAssertNotEqual(plugin.capability, "voice", "voice means Whisper transcription")
            XCTAssertEqual(GuestFiles.file(named: "addon-\(id).md", config: .default), plugin.guide)
            XCTAssertTrue(HarnessPlugins.maintenanceScript(for: plugin).contains("touch \(HarnessPlugins.addonMarkers)/\(id)"))
            XCTAssertFalse(GuestFiles.soul(config: .default).contains(plugin.guide), "only VMs with the add-on hear about it")
        }
        XCTAssertNil(GuestFiles.file(named: "addon-toolbox.md", config: .default))
        XCTAssertNil(GuestFiles.file(named: "addon-nothing.md", config: .default))
    }

    func testMaintenanceScriptsAreValidBash() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("addons-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for plugin in HarnessPlugins.all {
            let script = folder.appendingPathComponent("\(plugin.id).sh")
            try HarnessPlugins.maintenanceScript(for: plugin).write(to: script, atomically: true, encoding: .utf8)
            let (status, output) = try run(["bash", "-n", script.path])
            XCTAssertEqual(status, 0, "\(plugin.id): \(output)")
        }
    }

    func testHelperCommandsAreValidPython() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("helpers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let speak = try XCTUnwrap(HarnessPlugins.plugin(id: HarnessPlugins.speechId)).installScript
        let helpers = [
            ("speak", try XCTUnwrap(speak.components(separatedBy: "<<'HARNESS_SPEAK'\n").last?.components(separatedBy: "\nHARNESS_SPEAK").first)),
            ("webpage", HarnessPlugins.webpageScript),
            ("docsearch", HarnessPlugins.docsearchScript)
        ]
        XCTAssertTrue(helpers[0].1.contains("\"ru\": \"ru_RU-irina-medium\""))
        for (name, source) in helpers {
            let file = folder.appendingPathComponent("\(name).py")
            try source.write(to: file, atomically: true, encoding: .utf8)
            let (status, output) = try run(["python3", "-m", "py_compile", file.path])
            XCTAssertEqual(status, 0, "\(name): \(output)")
        }
    }

    func testBootstrapAppendsGuidesAndTurnsOnBrowserTools() {
        let bootstrap = GuestScripts.bootstrap(config: .default, agentAPIKey: "k")
        XCTAssertTrue(bootstrap.contains("for addon in $(ls \(HarnessPlugins.addonMarkers) 2>/dev/null); do curl -fsS --max-time 10 \(GuestScripts.guestProxyURL)/harness/files/addon-$addon.md >> \"$HOME/.hermes/SOUL.md\""))
        XCTAssertTrue(bootstrap.contains("[ -f \(HarnessPlugins.browserToolMarker) ] && extra=\"$extra, browser\"; true"))
        let browser = HarnessPlugins.plugin(id: HarnessPlugins.browserId)!.installScript
        XCTAssertTrue(browser.contains("touch \(HarnessPlugins.browserToolMarker)"))
        XCTAssertTrue(browser.contains("hermes pm install chromium"))
    }

    func testVoiceFilesArriveAsVoiceMessages() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let lock = NSLock()
        var delivered: [[String: Any]] = []
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { true }, deliver: { params in
            lock.lock()
            delivered.append(params)
            lock.unlock()
            return true
        })
        let handler = WidgetToolHandler(tasks: tasks, library: nil, journal: Journal(url: nil))
        _ = try link.message(chat: "42", text: "say hello")
        let audio = Data("OggS".utf8)
        let waveform = Data([1, 2, 3, 4])
        let wrong = try JSONSerialization.data(withJSONObject: ["name": "hello.txt", "data": audio.base64EncodedString(), "voice": true])
        XCTAssertEqual(handler.call("send_file", body: wrong).body["ok"] as? Bool, false)
        let body = try JSONSerialization.data(withJSONObject: ["name": "hello.ogg", "data": audio.base64EncodedString(), "voice": true, "duration": 3, "waveform": waveform.base64EncodedString()])
        XCTAssertEqual(handler.call("send_file", body: body).body["ok"] as? Bool, true)
        lock.lock()
        let file = delivered.last?["file"] as? [String: Any]
        lock.unlock()
        XCTAssertEqual(file?["mime"] as? String, "audio/ogg")
        let voice = try XCTUnwrap(file?["voice"] as? [String: Any])
        XCTAssertEqual(voice["duration"] as? Int, 3)
        XCTAssertEqual((voice["waveform"] as? String).flatMap { Data(base64Encoded: $0) }, waveform)
        XCTAssertTrue(GuestFiles.harnessMCP.contains("def voice_info(path)"))
        XCTAssertTrue(ToolCatalog.widgets.tools.contains { ($0["name"] as? String) == "send_file" && String(describing: $0).contains("voice") })
    }
}
