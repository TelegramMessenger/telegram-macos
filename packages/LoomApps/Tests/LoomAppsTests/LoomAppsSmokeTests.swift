import Darwin
@testable import LoomAppsBridge
import LoomAppsCore
import LoomCompilerServer
import LoomCompilerXPC
import LoomCore
import LoomTelegramAPI
import LoomUI
import PlatformServices
import XCTest
#if compiler(>=6.2)
import Testing
#endif

final class LoomAppsSmokeTests: XCTestCase {
    private final class Recorder {
        var opened: [String] = []
        var consents: [Set<String>] = []
    }

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("loomapps-smoke-\(UUID().uuidString)", isDirectory: true)
        guard FileManager.default.isExecutableFile(atPath: helper.path) else {
            throw XCTSkip("Build the loom-app-host product first: swift build --product loom-app-host")
        }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private var helper: URL {
        if let bundled = ProcessInfo.processInfo.environment["LOOMAPPS_TEST_HELPER"] { return URL(fileURLWithPath: bundled) }
        return Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("loom-app-host")
    }

    static let compiler: LoomCompilerClient = {
        let service = HeadlessIsolatedHelpers.service(.loomCompile) { request, _ in LoomCompileService.answer(request) }
        return LoomCompilerClient { service }
    }()

    static func compile(_ source: String, _ sourceID: String) -> Result<Data, LoomAppCompileFailure> {
        do {
            return .success(try compiler.compilePlugin(source, sourceID: sourceID) { path, _ in
                throw LoomCompilation.Failure(message: "no modules: \(path)")
            }.encoded())
        } catch {
            let failure = error as? LoomCompilation.Failure
            return .failure(LoomAppCompileFailure(message: failure?.message ?? "failed", line: failure?.line ?? 0, column: failure?.column ?? 0))
        }
    }

    private func makeManager(_ recorder: Recorder, consent: Bool = true, engine: TelegramMockEngine? = nil,
                             confirmer: TelegramMockConfirmer? = nil) -> LoomAppsManager {
        let backend = TelegramReadMockBackend(mode: .populated)
        let hooks = LoomAppsHooks(readBackend: { engine ?? backend }, writeBackend: { engine },
                                  confirmer: { _ in confirmer }, isPeerVisible: { _ in true },
                                  openChat: { peer, _ in
                                      recorder.opened.append(peer)
                                      return true
                                  },
                                  consent: { _, missing, done in
                                      recorder.consents.append(missing)
                                      done(consent)
                                  },
                                  compile: Self.compile)
        let manager = LoomAppsManager(store: LoomAppStore(root: root), hooks: hooks, helper: helper)
        manager.extraArguments = ["--headless"]
        return manager
    }

    @discardableResult
    private func waitFor(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        return condition()
    }

    private func probe(_ session: LoomAppSession) -> [String: Value] {
        var result: [String: Value]?
        session.probe { result = $0 }
        waitFor(10) { result != nil }
        return result ?? [:]
    }

    private func elements(_ fields: [String: Value]) -> [(id: String, text: String)] {
        (fields["elements"]?.asList ?? []).compactMap { row in
            guard case let .record(record) = row else { return nil }
            return (record["id"]?.asString ?? "", record["text"]?.asString ?? "")
        }
    }

    private func start(_ manager: LoomAppsManager, _ id: String) throws -> LoomAppSession {
        var outcome: Result<LoomAppSession, LoomAppStoreError>?
        manager.run(id) { outcome = $0 }
        XCTAssertTrue(waitFor(5) { outcome != nil })
        let session = try XCTUnwrap(outcome).get()
        XCTAssertTrue(waitFor(30) { session.phase == .running && session.documentsSent >= 1 }, "log: \(session.log)")
        return session
    }

    private func launchHost(_ redirections: String, input: Pipe = Pipe(), output: Pipe = Pipe()) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "exec \"$1\" --headless \(redirections)", "sh", helper.path]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process
    }

    func testHeadlessHostReportsItsPIDAndClosesInheritedFiles() throws {
        let input = Pipe(), output = Pipe()
        let process = try launchHost("7<\"$1\" 8<. 9>&2", input: input, output: output)
        defer { if process.isRunning { process.terminate() } }
        let channel = try XCTUnwrap(LoomAppChannel(duplicatingRead: output.fileHandleForReading.fileDescriptor,
                                                   write: input.fileHandleForWriting.fileDescriptor))
        defer { channel.close() }
        var frames: [LoomAppFrame] = []
        channel.onFrame = { frames.append($0) }
        channel.start()
        channel.send(LoomAppFrame(.probe))
        XCTAssertTrue(waitFor(10) { frames.count == 2 })
        XCTAssertEqual(frames.map(\.message), [.ready, .probeResult])
        XCTAssertEqual(frames.first?.int("pid"), Int(process.processIdentifier))
        XCTAssertEqual(frames.last?.int("inheritedFiles"), 2)
        channel.send(LoomAppFrame(.quit))
        guard waitFor(10, { !process.isRunning }) else { return XCTFail("Host did not quit") }
        XCTAssertEqual(process.terminationStatus, 0)
    }

    func testHostRejectsMissingOrMisdirectedStandardStreams() throws {
        for redirect in ["0<&-", "1>&-", "0>/dev/null", "1</dev/null"] {
            let process = try launchHost(redirect)
            defer { if process.isRunning { process.terminate() } }
            guard waitFor(5, { !process.isRunning }) else { return XCTFail("Host accepted \(redirect)") }
            XCTAssertEqual(process.terminationStatus, 70)
        }
    }

    func testDemoAppReadsTheChatListThroughTelegramAndOpensAChat() throws {
        let leaked = (0..<24).compactMap { _ in FileHandle(forReadingAtPath: "/etc/hosts") }
        let recorder = Recorder()
        let manager = makeManager(recorder)
        try LoomAppsDemo.installChatsGlance(in: manager.store)
        let session = try start(manager, LoomAppsDemo.chatsGlanceID)
        XCTAssertEqual(recorder.consents, [["chats.read"]])
        XCTAssertEqual(manager.store.approved(LoomAppsDemo.chatsGlanceID), ["chats.read"])

        var fields: [String: Value] = [:]
        XCTAssertTrue(waitFor(30) {
            fields = probe(session)
            return elements(fields).contains { $0.id == "chat-peer:2:42" }
        }, "log: \(session.log) fields: \(fields)")
        let texts = elements(fields).map(\.text)
        for title in ["Design Systems", "Loom Releases", "Avery Chen", "Unread chats", "14"] {
            XCTAssertTrue(texts.contains(title), "\(title) missing from \(texts)")
        }
        XCTAssertFalse(texts.contains("Loom Helper Bot"))
        XCTAssertEqual(fields["icon"], .bool(true))
        XCTAssertEqual(fields["subscriptions"], .int(2))
        XCTAssertNotNil(fields["inheritedFiles"]?.asInt)
        print("LoomAppsSmoke inheritedFiles=\(fields["inheritedFiles"]?.asInt ?? -1) of \(leaked.count) opened, sandboxed=\(fields["sandboxed"] == .bool(true)), helper=\(helper.path)")
        if ProcessInfo.processInfo.environment["LOOMAPPS_TEST_HELPER"] != nil { XCTAssertEqual(fields["sandboxed"], .bool(true)) }

        session.tap("chat-peer:2:42")
        XCTAssertTrue(waitFor(10) { recorder.opened == ["peer:2:42"] }, "log: \(session.log)")

        let edited = try manager.store.source(LoomAppsDemo.chatsGlanceID).replacingOccurrences(of: "Text(\"Unread chats\")", with: "Text(\"Unread now\")")
        Thread.sleep(forTimeInterval: 0.02)
        try manager.store.writeSource(LoomAppsDemo.chatsGlanceID, edited)
        XCTAssertTrue(waitFor(10) { session.documentsSent == 2 })
        XCTAssertTrue(waitFor(10) { elements(probe(session)).map(\.text).contains("Unread now") })

        try manager.store.writeSource(LoomAppsDemo.chatsGlanceID, "VStack {\n")
        XCTAssertTrue(waitFor(10) { session.lastDiagnostic != nil })
        let broken = probe(session)
        XCTAssertNotEqual(broken["notice"]?.asString ?? "", "")
        XCTAssertTrue(elements(broken).contains { $0.text == "Unread now" })

        manager.stop(LoomAppsDemo.chatsGlanceID)
        XCTAssertTrue(waitFor(10) { manager.running.isEmpty })
        XCTAssertEqual(session.phase, .ended("exited (0)"))
        withExtendedLifetime(leaked) {}
    }

    private func tool(_ manager: LoomAppsManager, _ name: String, _ params: [String: Any] = [:]) -> [String: Any] {
        var output: [String: Any]?
        LoomAppsTool.perform(name, params, manager: manager) { output = $0 }
        XCTAssertTrue(waitFor(30) { output != nil }, name)
        return output ?? [:]
    }

    private func texts(_ inspected: [String: Any]) -> [String] {
        (inspected["elements"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
    }

    func testDeveloperToolsCreateRunEditInspectAndStopAnApp() throws {
        let recorder = Recorder()
        let manager = makeManager(recorder)
        let created = tool(manager, "loom_create_app", ["app": "glance", "title": "Glance", "permissions": "chats.read",
                                                        "icon": try XCTUnwrap(LoomAppsDemo.icon()).base64EncodedString()])
        XCTAssertEqual(created["created"] as? Bool, true, "\(created)")
        XCTAssertNotNil(manager.store.icon("glance"))
        XCTAssertEqual(tool(manager, "loom_create_app", ["app": "Bad ID", "title": "x"])["ok"] as? Bool, false)

        let broken = tool(manager, "loom_write_app", ["app": "glance", "source": "VStack {\n"])
        XCTAssertEqual(broken["installed"] as? Bool, false)
        XCTAssertFalse((broken["errors"] as? [[String: Any]] ?? []).isEmpty, "\(broken)")

        let source = """
        import telegram
        state summary = nil from telegram.chats.unreadSummary()
        VStack {
            Text("First version").id("label")
            Text(summary == nil ? "…" : str(summary.unreadMessages)).id("count")
        }
        """
        XCTAssertEqual(tool(manager, "loom_write_app", ["app": "glance", "source": source])["installed"] as? Bool, true)
        XCTAssertEqual(tool(manager, "loom_read_app", ["app": "glance"])["source"] as? String, source)

        let started = tool(manager, "loom_run_app", ["app": "glance"])
        XCTAssertEqual(started["running"] as? Bool, true, "\(started)")
        XCTAssertEqual(recorder.consents, [["chats.read"]])
        let session = try XCTUnwrap(manager.session("glance"))
        XCTAssertTrue(waitFor(30) { session.phase == .running && session.documentsSent >= 1 }, "log: \(session.log)")
        var inspected: [String: Any] = [:]
        XCTAssertTrue(waitFor(20) {
            inspected = tool(manager, "loom_inspect_app", ["app": "glance"])
            return texts(inspected).contains("First version") && texts(inspected).contains("14")
        }, "\(inspected)")
        XCTAssertEqual(inspected["icon"] as? Bool, true)

        let edited = tool(manager, "loom_write_app", ["app": "glance", "source": source.replacingOccurrences(of: "First version", with: "Second version")])
        XCTAssertEqual(edited["running"] as? Bool, true)
        XCTAssertTrue(waitFor(20) { texts(tool(manager, "loom_inspect_app", ["app": "glance"])).contains("Second version") })
        XCTAssertEqual(session.processIdentifier, manager.session("glance")?.processIdentifier)

        let listed = tool(manager, "loom_list_apps")["apps"] as? [[String: Any]]
        XCTAssertEqual(listed?.first?["running"] as? Bool, true)
        XCTAssertEqual(listed?.first?["approved"] as? [String], ["chats.read"])
        XCTAssertEqual(tool(manager, "loom_stop_app", ["app": "glance"])["running"] as? Bool, false)
        XCTAssertTrue(waitFor(10) { manager.running.isEmpty })
        XCTAssertEqual(tool(manager, "loom_inspect_app", ["app": "glance"])["ok"] as? Bool, false)
        XCTAssertEqual(tool(manager, "loom_read_app", ["app": "missing"])["ok"] as? Bool, false)
    }

    func testWritesWaitForTelegramsConfirmation() throws {
        let recorder = Recorder()
        let engine = TelegramMockEngine(preset: .standard)
        var approve = false
        let confirmer = TelegramMockConfirmer { _ in approve }
        let manager = makeManager(recorder, engine: engine, confirmer: confirmer)
        let manifest = try LoomAppManifest(id: "sender", title: "Sender", permissions: ["messages.write"])
        try manager.store.save(manifest, source: """
        import telegram
        state status = "idle"
        state attempts = 0
        VStack {
            Text(status).id("status")
            Text(str(attempts)).id("attempts")
            Text("Send").id("send").onTap {
                try {
                    let res = await telegram.write.sendText("peer:0:42", "From a Loom app")
                    status = res.status
                } catch err {
                    status = err.code
                }
                attempts = attempts + 1
            }
        }
        """)
        let before = engine.messages(in: "peer:0:42").count
        let session = try start(manager, "sender")
        XCTAssertTrue(waitFor(10) { elements(probe(session)).contains { $0.id == "status" && $0.text == "idle" } })

        session.tap("send")
        var fields: [String: Value] = [:]
        XCTAssertTrue(waitFor(20) {
            fields = probe(session)
            return elements(fields).contains { $0.id == "attempts" && $0.text == "1" }
        }, "log: \(session.log) \(fields)")
        XCTAssertEqual(confirmer.proposals.count, 1)
        XCTAssertEqual(confirmer.proposals.first?.operation, .sendText)
        XCTAssertEqual(confirmer.proposals.first?.pluginId, "app.sender")
        XCTAssertEqual(confirmer.proposals.first?.exactPreviewText, "From a Loom app")
        XCTAssertEqual(engine.messages(in: "peer:0:42").count, before)
        XCTAssertFalse(elements(fields).contains { $0.id == "status" && ($0.text == "idle" || $0.text == "sent") }, "\(fields)")

        approve = true
        session.tap("send")
        XCTAssertTrue(waitFor(20) { elements(probe(session)).contains { $0.id == "attempts" && $0.text == "2" } }, "log: \(session.log)")
        XCTAssertTrue(elements(probe(session)).contains { $0.id == "status" && $0.text == "ERR_RATE_LIMITED" })
        XCTAssertEqual(confirmer.proposals.count, 1)

        waitFor(2.2) { false }
        session.tap("send")
        XCTAssertTrue(waitFor(20) { elements(probe(session)).contains { $0.id == "attempts" && $0.text == "3" } }, "log: \(session.log)")
        XCTAssertEqual(confirmer.proposals.count, 2)
        XCTAssertEqual(engine.messages(in: "peer:0:42").count, before + 1)
        print("LoomAppsSmoke write statuses: \(elements(probe(session)).filter { $0.id == "status" }.map(\.text))")
        manager.stopAll()
        XCTAssertTrue(waitFor(10) { manager.running.isEmpty })
    }

    func testRunningAChangedAppAsksAgainAndRestartsIt() throws {
        let recorder = Recorder()
        let manager = makeManager(recorder)
        try manager.store.save(LoomAppManifest(id: "notes", title: "Notes", permissions: ["chats.read"]), source: "Text(\"Notes\")\n")
        let first = try start(manager, "notes")
        try manager.store.save(LoomAppManifest(id: "notes", title: "Notes", permissions: ["chats.read", "messages.read"]))
        let second = try start(manager, "notes")
        XCTAssertEqual(recorder.consents, [["chats.read"], ["messages.read"]])
        XCTAssertEqual(second.grants, ["chats.read", "messages.read"])
        XCTAssertNotEqual(second.processIdentifier, first.processIdentifier)
        XCTAssertEqual(first.phase, .ended("exited (0)"))
        XCTAssertEqual(try start(manager, "notes").processIdentifier, second.processIdentifier)
        manager.stopAll()
        XCTAssertTrue(waitFor(10) { manager.running.isEmpty })
    }

    func testDeniedConsentStartsNothing() throws {
        let recorder = Recorder()
        let manager = makeManager(recorder, consent: false)
        try LoomAppsDemo.installChatsGlance(in: manager.store)
        var outcome: Result<LoomAppSession, LoomAppStoreError>?
        manager.run(LoomAppsDemo.chatsGlanceID) { outcome = $0 }
        guard case let .failure(error)? = outcome else { return XCTFail("expected a refusal") }
        XCTAssertEqual(error.code, "denied")
        XCTAssertTrue(manager.running.isEmpty)
        XCTAssertEqual(manager.store.approved(LoomAppsDemo.chatsGlanceID), [])
    }

    func testUngrantedReadsGetNothingAndACrashedAppLeavesTelegramRunning() throws {
        let recorder = Recorder()
        let manager = makeManager(recorder)
        let manifest = try LoomAppManifest(id: "snoop", title: "Snoop", permissions: ["chats.read"])
        try manager.store.save(manifest, source: """
        import telegram
        state history = "none" from telegram.messages.history(peerId: "peer:0:9", count: 5)
        state chats = nil from telegram.chats.filtered(filter: "unread", count: 3)
        VStack {
            Text(history == "none" ? "none" : (history == nil ? "denied" : "leaked")).id("history")
            Text(chats == nil ? "waiting" : "chats").id("chats")
        }
        """)
        let session = try start(manager, "snoop")
        var fields: [String: Value] = [:]
        XCTAssertTrue(waitFor(20) {
            fields = probe(session)
            return elements(fields).contains { $0.id == "chats" && $0.text == "chats" }
        }, "\(fields)")
        XCTAssertFalse(elements(fields).contains { $0.id == "history" && $0.text == "leaked" }, "\(fields)")
        XCTAssertEqual(fields["subscriptions"], .int(1))

        let pid = session.processIdentifier
        XCTAssertGreaterThan(pid, 0)
        kill(pid, SIGKILL)
        XCTAssertTrue(waitFor(10) { manager.running.isEmpty })
        XCTAssertEqual(session.phase, .ended("crashed (signal 9)"))
        let again = try start(manager, "snoop")
        XCTAssertNotEqual(again.processIdentifier, pid)
        manager.stopAll()
        XCTAssertTrue(waitFor(10) { manager.running.isEmpty })
    }
}

#if compiler(>=6.2)
@Test func standardIOReservesTheOriginalOutputForTheChannel() async {
    await #expect(processExitsWith: .success) {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let file = open(path, O_RDWR | O_CREAT | O_EXCL, 0o600)
        guard file >= 3, unlink(path) == 0, dup2(file, STDIN_FILENO) >= 0, dup2(file, STDOUT_FILENO) >= 0 else { exit(1) }
        let directory = open(".", O_RDONLY | O_DIRECTORY)
        let pipe = Pipe()
        signal(SIGPIPE, SIG_DFL)
        let (saved, closed) = Platform.makeStandardIOChannel(orExitWith: 70) { input, output -> Int32? in
            guard input == STDIN_FILENO else { return nil }
            FileHandle(fileDescriptor: output).write(Data("channel".utf8))
            return output
        }
        guard directory >= 3, closed == 2,
              fcntl(file, F_GETFD) == -1, fcntl(directory, F_GETFD) == -1, fcntl(saved, F_GETFD) == -1,
              fcntl(pipe.fileHandleForWriting.fileDescriptor, F_GETFD) >= 0, fcntl(STDERR_FILENO, F_GETFD) >= 0 else { exit(1) }
        raise(SIGPIPE)
        FileHandle.standardOutput.write(Data("ordinary".utf8))
        FileHandle.standardInput.seek(toFileOffset: 0)
        guard FileHandle.standardInput.readDataToEndOfFile() == Data("channel".utf8) else { exit(1) }
    }
}

@Test func standardIOExitsWhenChannelCreationFails() async throws {
    let result = try await #require(processExitsWith: .exitCode(70), observing: [\.standardErrorContent]) {
        let null = open("/dev/null", O_RDWR)
        guard null >= 0, dup2(null, STDIN_FILENO) >= 0, dup2(null, STDOUT_FILENO) >= 0 else { exit(1) }
        if null > STDERR_FILENO { close(null) }
        _ = Platform.makeStandardIOChannel(orExitWith: 70) { _, _ -> Void? in
            FileHandle.standardError.write(Data("factory".utf8))
            return nil
        }
    }
    #expect(result.standardErrorContent == Array("factory".utf8))
}
#endif
