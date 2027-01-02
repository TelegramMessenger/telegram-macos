#if os(Windows)
import IsolatedServiceChecks
import WinSDK
#elseif canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import LoomApp
@testable import LoomAppsBridge
@testable import LoomAppsCore
@testable import LoomAppsHost
import LoomCompilerServer
import LoomCompilerXPC
import LoomTelegramAPI
import PlatformServices
import XCTest

final class LoomAppsSmokeTests: XCTestCase {
    private final class Writes: TelegramWriteBackend, TelegramWriteConfirmer {
        var approve = false
        private(set) var proposals: [TelegramWriteProposal] = []
        private(set) var executed: [[Value]] = []

        func resolvePeerTitle(_ peerId: TelegramReadPeerID) -> String? { nil }
        func canPinMessages(in peerId: TelegramReadPeerID) -> Bool { false }

        func confirmWrite(_ proposal: TelegramWriteProposal, authority: TelegramWriteHostAuthority, completion: @escaping (TelegramWriteConfirmationReceipt?) -> Void) {
            proposals.append(proposal)
            completion(approve ? proposal.approve(hostAuthority: authority) : nil)
        }

        func executeWrite(_ operation: TelegramWriteOperation, arguments: TelegramReadArguments, completion: @escaping (Result<TelegramWriteExecutionResult, TelegramAPIError>) -> Void) {
            executed.append(arguments.rawValues)
            completion(.success(TelegramWriteExecutionResult(result: .null)))
        }

        func executeUndo(originalOperation: TelegramWriteOperation, undoPayload: Value, completion: @escaping (Result<Value, TelegramAPIError>) -> Void) {
            completion(.failure(TelegramAPIError(.undoUnavailable)))
        }
    }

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

    #if os(Windows)
    private static let showsIcon = false
    private static let killed = "exited (9)"
    private static let folder: URL = {
        let build = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let names = try! FileManager.default.contentsOfDirectory(atPath: build.path)
        let resources = names.filter { $0.hasPrefix("Loom") && ($0.hasSuffix(".resources") || $0.hasSuffix(".bundle")) }.map { build.appendingPathComponent($0) }
        return try! IsolatedHelperFolder.make(["loom-app-host": "loom-app-host"], files: resources)
    }()

    override class func tearDown() { IsolatedHelperFolder.remove(folder) }

    private var helper: URL { Self.folder.appendingPathComponent("loom-app-host.exe") }

    private func kill(_ pid: Int32) {
        let process = OpenProcess(DWORD(PROCESS_TERMINATE), false, DWORD(pid))
        XCTAssertTrue(TerminateProcess(process, 9))
        CloseHandle(process)
    }
    #elseif os(Linux)
    private static let showsIcon = false
    private static let killed = "crashed (signal 9)"

    private func kill(_ pid: Int32) { Glibc.kill(pid, SIGKILL) }

    private var helper: URL {
        URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("loom-app-host")
    }
    #else
    private static let showsIcon = true
    private static let killed = "crashed (signal 9)"

    private func kill(_ pid: Int32) { Darwin.kill(pid, SIGKILL) }

    private var helper: URL {
        if let bundled = ProcessInfo.processInfo.environment["LOOMAPPS_TEST_HELPER"] { return URL(fileURLWithPath: bundled) }
        return Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("loom-app-host")
    }
    #endif

    static let compiler: LoomCompilerClient = {
        let service = HeadlessIsolatedHelpers.service(.loomCompile) { request, _ in LoomCompileService.answer(request) }
        return LoomCompilerClient { service }
    }()

    static func compile(_ source: String, _ sourceID: String) -> Result<Data, LoomAppCompileFailure> {
        do {
            return .success(try compiler.compilePlugin(source, sourceID: sourceID) { path, _ in
                throw LoomCompilationFailure(message: "no modules: \(path)")
            }.encoded())
        } catch {
            let failure = error as? LoomCompilationFailure
            return .failure(LoomAppCompileFailure(message: failure?.message ?? "failed", line: failure?.line ?? 0, column: failure?.column ?? 0))
        }
    }

    private func makeManager(_ recorder: Recorder, consent: Bool = true, writes: Writes? = nil,
                             readBackend: TelegramReadBackend? = nil,
                             helper: URL? = nil) -> LoomAppsManager {
        let backend = TelegramReadMockBackend(mode: .populated)
        let hooks = LoomAppsHooks(readBackend: { readBackend ?? backend }, writeBackend: { writes },
                                  confirmer: { _ in writes }, isPeerVisible: { _ in true },
                                  openChat: { peer, _ in
                                      recorder.opened.append(peer)
                                      return true
                                  },
                                  consent: { _, missing, done in
                                      recorder.consents.append(missing)
                                      done(consent)
                                  },
                                  compile: Self.compile)
        let manager = LoomAppsManager(store: LoomAppStore(root: root), hooks: hooks, helper: helper ?? self.helper)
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

    #if os(Windows)
    private func width(of id: String, _ session: LoomAppSession) -> Int {
        for case let .record(row) in probe(session)["elements"]?.asList ?? [] where row["id"]?.asString == id {
            return row["frame"]?.asList?[2].asInt ?? 0
        }
        return 0
    }
    #endif

    private func start(_ manager: LoomAppsManager, _ id: String) throws -> LoomAppSession {
        var outcome: Result<LoomAppSession, LoomAppStoreError>?
        manager.run(id) { outcome = $0 }
        XCTAssertTrue(waitFor(5) { outcome != nil })
        let session = try XCTUnwrap(outcome).get()
        XCTAssertTrue(waitFor(30) { session.phase == .running && session.documentsSent >= 1 }, "log: \(session.log)")
        return session
    }

    #if os(macOS)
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

    func testANoticeShowsItsWordsAsTheyAre() {
        for words in [#"Expected ")" after "\(count)""#, #"a\n"b" ${c} {d}"#, ""] {
            XCTAssertEqual(LoomAppHost.notice(words, dark: false, width: 300).value(of: "message"), .string(words))
        }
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

    #else
    func testHostRefusesToStartOutsideItsProtectedProcess() throws {
        let process = Process()
        process.executableURL = helper
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 70)
    }
    #endif

    #if os(Windows)
    private func shownWindow(of pid: Int32) -> HWND? {
        var next = FindWindowExW(nil, nil, nil, nil)
        while let window = next {
            var owner: DWORD = 0
            GetWindowThreadProcessId(window, &owner)
            if owner == DWORD(pid), IsWindowVisible(window), GetWindowTextLengthW(window) > 0 { return window }
            next = FindWindowExW(nil, window, nil, nil)
        }
        return nil
    }

    func testAppHasAWindowThatFollowsClicksAndEndsTheAppWhenItCloses() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: Self.folder.appendingPathComponent("loom_gpui.dll").path), "Build Loom/Devkit/gpui first")
        let manager = makeManager(Recorder())
        manager.extraArguments = []
        let manifest = try LoomAppManifest(id: "window", title: "Window test", width: 480, height: 360)
        try manager.store.save(manifest, source: """
        state taps = 0
        VStack {
            Text(str(taps)).id("taps")
        }.fillWidth().fillHeight().background("#3366cc").onTap { taps = taps + 1 }.id("area")
        """)
        let session = try start(manager, "window")
        var found: HWND?
        XCTAssertTrue(waitFor(20) {
            found = shownWindow(of: session.processIdentifier)
            return found != nil
        }, "log: \(session.log)")
        let window = try XCTUnwrap(found)
        var text = [WCHAR](repeating: 0, count: 64)
        GetWindowTextW(window, &text, 64)
        XCTAssertEqual(String(decodingCString: text, as: UTF16.self), "Window test")
        XCTAssertTrue(waitFor(10) { elements(probe(session)).contains { $0.id == "taps" && $0.text == "0" } })
        XCTAssertEqual(probe(session)["sandboxed"], .bool(true))
        let point = LPARAM(200 << 16 | 200)
        PostMessageW(window, UINT(WM_MOUSEMOVE), 0, point)
        PostMessageW(window, UINT(WM_LBUTTONDOWN), WPARAM(MK_LBUTTON), point)
        PostMessageW(window, UINT(WM_LBUTTONUP), 0, point)
        XCTAssertTrue(waitFor(10) { elements(probe(session)).contains { $0.id == "taps" && $0.text == "1" } }, "\(probe(session))")
        let width = { self.width(of: "area", session) }
        let narrow = width()
        XCTAssertGreaterThan(narrow, 0)
        var place = RECT()
        GetWindowRect(window, &place)
        SetWindowPos(window, nil, 0, 0, place.right - place.left + 200, place.bottom - place.top, UINT(SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE))
        XCTAssertTrue(waitFor(10) { width() > narrow }, "\(probe(session))")
        PostMessageW(window, UINT(WM_CLOSE), 0, 0)
        XCTAssertTrue(waitFor(10) { manager.running.isEmpty })
        XCTAssertEqual(session.phase, .ended("exited (0)"))
    }

    #endif

    #if !os(macOS)
    func testThemeChangeReachesTheRunningApp() throws {
        let manager = makeManager(Recorder())
        try manager.store.save(LoomAppManifest(id: "theme", title: "Theme"), source: "Text(\"Same\").id(\"label\").foreground(\"text\")\n")
        let session = try start(manager, "theme")
        XCTAssertTrue(waitFor(10) { elements(probe(session)).contains { $0.id == "label" } })
        let light = probe(session)["elements"]
        manager.setDark(true)
        let dark = probe(session)
        XCTAssertTrue(elements(dark).contains { $0.id == "label" && $0.text == "Same" })
        XCTAssertNotEqual(light, dark["elements"])
        manager.stopAll()
        XCTAssertTrue(waitFor(10) { manager.running.isEmpty })
    }
    #endif

    #if os(Linux)
    func testAProgramThatDoesNotProtectItselfGetsNoApp() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let frame = root.appendingPathComponent("frame"), program = root.appendingPathComponent("program")
        try XCTUnwrap(LoomAppWire.encode(LoomAppFrame(.ready))).write(to: frame)
        try Data("#!/bin/sh\ncat '\(frame.path)' >&3\nexec sleep 30\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
        let manager = makeManager(Recorder(), helper: program)
        try manager.store.save(LoomAppManifest(id: "open", title: "Open"), source: "Text(\"Open\")\n")
        var session: LoomAppSession?
        manager.run("open") { session = try? $0.get() }
        XCTAssertTrue(waitFor(10) { manager.running.isEmpty })
        XCTAssertEqual(session?.phase, .ended("crashed (signal 9)"))
        XCTAssertEqual(session?.documentsSent, 0)
        XCTAssertEqual(session?.log.contains("the app is not in a protected process"), true, "\(session?.log ?? [])")
    }

    func testAnAppThatNeedsAWindowIsRefused() throws {
        let manager = makeManager(Recorder())
        manager.extraArguments = []
        try manager.store.save(LoomAppManifest(id: "window", title: "Window"), source: "Text(\"Window\")\n")
        var outcome: Result<LoomAppSession, LoomAppStoreError>?
        manager.run("window") { outcome = $0 }
        guard case let .failure(error)? = outcome else { return XCTFail("expected a refusal") }
        XCTAssertEqual(error.code, "unavailable")
        XCTAssertTrue(manager.running.isEmpty)
    }
    #endif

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
        XCTAssertEqual(fields["icon"], .bool(Self.showsIcon))
        XCTAssertEqual(fields["subscriptions"], .int(2))
        XCTAssertNotNil(fields["inheritedFiles"]?.asInt)
        print("LoomAppsSmoke inheritedFiles=\(fields["inheritedFiles"]?.asInt ?? -1) of \(leaked.count) opened, sandboxed=\(fields["sandboxed"] == .bool(true)), helper=\(helper.path)")
        if !Self.showsIcon || ProcessInfo.processInfo.environment["LOOMAPPS_TEST_HELPER"] != nil { XCTAssertEqual(fields["sandboxed"], .bool(true)) }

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

        let fading = source.replacingOccurrences(of: ".id(\"label\")", with: ".id(\"label\").keyframes(opacity: [1, 0], duration: 0.2)")
        XCTAssertEqual((tool(manager, "loom_write_app", ["app": "glance", "source": fading])["findings"] as? [Any])?.count, 1)
        let repaired = tool(manager, "loom_check", ["app": "glance", "fix": true])
        XCTAssertEqual(repaired["source"] as? String, fading.replacingOccurrences(of: ".keyframes", with: ".opacity(0).keyframes"), "\(repaired)")
        XCTAssertEqual(tool(manager, "loom_read_app", ["app": "glance"])["source"] as? String, fading)
        XCTAssertEqual((tool(manager, "loom_write_app", ["app": "glance", "source": source])["findings"] as? [Any])?.count, 0)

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
        XCTAssertEqual(inspected["icon"] as? Bool, Self.showsIcon)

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
        let writes = Writes()
        let manager = makeManager(recorder, writes: writes)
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
        let session = try start(manager, "sender")
        XCTAssertTrue(waitFor(10) { elements(probe(session)).contains { $0.id == "status" && $0.text == "idle" } })

        session.tap("send")
        var fields: [String: Value] = [:]
        XCTAssertTrue(waitFor(20) {
            fields = probe(session)
            return elements(fields).contains { $0.id == "attempts" && $0.text == "1" }
        }, "log: \(session.log) \(fields)")
        XCTAssertEqual(writes.proposals.count, 1)
        XCTAssertEqual(writes.proposals.first?.operation, .sendText)
        XCTAssertEqual(writes.proposals.first?.pluginId, "app.sender")
        XCTAssertEqual(writes.proposals.first?.exactPreviewText, "From a Loom app")
        XCTAssertTrue(writes.executed.isEmpty)
        XCTAssertFalse(elements(fields).contains { $0.id == "status" && ($0.text == "idle" || $0.text == "sent") }, "\(fields)")

        writes.approve = true
        session.tap("send")
        XCTAssertTrue(waitFor(20) { elements(probe(session)).contains { $0.id == "attempts" && $0.text == "2" } }, "log: \(session.log)")
        XCTAssertTrue(elements(probe(session)).contains { $0.id == "status" && $0.text == "ERR_RATE_LIMITED" })
        XCTAssertEqual(writes.proposals.count, 1)

        waitFor(2.2) { false }
        session.tap("send")
        XCTAssertTrue(waitFor(20) { elements(probe(session)).contains { $0.id == "attempts" && $0.text == "3" } }, "log: \(session.log)")
        XCTAssertEqual(writes.proposals.count, 2)
        XCTAssertEqual(writes.executed, [["peer:0:42", "From a Loom app"]])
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
        kill(pid)
        XCTAssertTrue(waitFor(10) { manager.running.isEmpty })
        XCTAssertEqual(session.phase, .ended(Self.killed))
        let again = try start(manager, "snoop")
        XCTAssertNotEqual(again.processIdentifier, pid)
        manager.stopAll()
        XCTAssertTrue(waitFor(10) { manager.running.isEmpty })
    }

    func testCompletingReadCancelsBackendSubscription() throws {
        final class OneShotBackend: TelegramReadBackend {
            var cancelled = 0
            func start(_ source: TelegramReadSource, arguments: TelegramReadArguments, emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
                emit(.record(["unreadChats": .int(1), "unreadMessages": .int(3), "mutedUnreadChats": .int(0), "archivedUnreadChats": .int(0)]))
                complete()
                return { self.cancelled += 1 }
            }
        }
        let backend = OneShotBackend(), manager = makeManager(Recorder(), readBackend: backend)
        try manager.store.save(LoomAppManifest(id: "oneshot", title: "One Shot", permissions: ["chats.read"]), source: """
        import telegram
        state summary = nil from telegram.chats.unreadSummary()
        Text(summary == nil ? "none" : str(summary.unreadMessages)).id("count")
        """)
        let session = try start(manager, "oneshot")
        XCTAssertTrue(waitFor(20) { backend.cancelled == 1 && elements(probe(session)).contains { $0.id == "count" && $0.text == "3" } })
        XCTAssertEqual(probe(session)["subscriptions"], .int(0))
        manager.stopAll()
        XCTAssertTrue(waitFor(10) { manager.running.isEmpty })
    }
}
