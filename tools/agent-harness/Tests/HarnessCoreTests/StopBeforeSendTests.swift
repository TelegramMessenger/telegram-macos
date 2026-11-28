import XCTest
@testable import HarnessCore

final class StopBeforeSendTests: XCTestCase {

    private func waitFor(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return condition()
    }

    func testStopEndsTheRunningTurnAndTheMessageQueuedBehindIt() throws {
        let hermes = FakeHermes()
        hermes.hangs = { request in String(decoding: request.body, as: UTF8.self).contains("goal step") }
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let holderDone = DispatchSemaphore(value: 0)
        let queuedDone = DispatchSemaphore(value: 0)
        let queued = DispatchSemaphore(value: 0)
        var holder: Result<AgentReply, Error>?
        var user: Result<AgentReply, Error>?
        Thread {
            holder = Result { try link.message(chat: "7", text: "goal step", onDelta: { _ in }) }
            holderDone.signal()
        }.start()
        XCTAssertTrue(waitFor { link.isRunning(chat: "7") })
        Thread {
            user = Result { try link.message(chat: "7", text: "what's the weather", onQueued: { _ in queued.signal() }) }
            queuedDone.signal()
        }.start()
        XCTAssertEqual(queued.wait(timeout: .now() + 5), .success)
        let sentBefore = hermes.requests.filter { $0.path == "/v1/chat/completions" }.count
        XCTAssertTrue(link.cancel(chat: "7", dropQueued: true))
        XCTAssertEqual(holderDone.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(queuedDone.wait(timeout: .now() + 5), .success)
        guard case let .failure(holderError)? = holder, case AgentLinkError.cancelled = holderError else {
            return XCTFail("the running step stops: \(String(describing: holder))")
        }
        guard case let .failure(userError)? = user, case AgentLinkError.cancelled = userError else {
            return XCTFail("the message waiting behind it stops too instead of running after Stop: \(String(describing: user))")
        }
        XCTAssertEqual(hermes.requests.filter { $0.path == "/v1/chat/completions" }.count, sentBefore, "the stopped message never reached the agent")
        XCTAssertNoThrow(try link.message(chat: "7", text: "hello again"), "a message sent after Stop runs")
    }

    func testClearingAGoalStopsItsStepButNotTheMessageWaitingBehindIt() throws {
        let hermes = FakeHermes()
        hermes.hangs = { request in String(decoding: request.body, as: UTF8.self).contains("goal step") }
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let holderDone = DispatchSemaphore(value: 0)
        let queuedDone = DispatchSemaphore(value: 0)
        let queued = DispatchSemaphore(value: 0)
        var user: Result<AgentReply, Error>?
        Thread {
            _ = try? link.message(chat: "7", text: "goal step", onDelta: { _ in })
            holderDone.signal()
        }.start()
        XCTAssertTrue(waitFor { link.isRunning(chat: "7") })
        Thread {
            user = Result { try link.message(chat: "7", text: "what's the weather", onQueued: { _ in queued.signal() }) }
            queuedDone.signal()
        }.start()
        XCTAssertEqual(queued.wait(timeout: .now() + 5), .success)
        XCTAssertTrue(link.cancel(chat: "7"), "/goal clear stops the goal's step")
        XCTAssertEqual(holderDone.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(queuedDone.wait(timeout: .now() + 5), .success)
        XCTAssertNoThrow(try user?.get(), "the user only cleared the goal; their own message still runs")
    }

    func testAStopWhileTheAgentSendsTheRepliesFilesEndsTheTurnAsStopped() throws {
        let hermes = FakeHermes()
        let entered = DispatchSemaphore(value: 0)
        let gate = DispatchSemaphore(value: 0)
        hermes.answer = { text, _ in
            if text.contains("printed MEDIA: lines") {
                entered.signal()
                gate.wait()
                return SilentReplyFilter.token
            }
            return "Here it is\nMEDIA: /tmp/picture.png"
        }
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let done = DispatchSemaphore(value: 0)
        var outcome: Result<AgentReply, Error>?
        Thread {
            outcome = Result { try link.message(chat: "7", text: "draw me a picture") }
            done.signal()
        }.start()
        XCTAssertEqual(entered.wait(timeout: .now() + 5), .success)
        XCTAssertTrue(link.cancel(chat: "7"))
        gate.signal()
        XCTAssertEqual(done.wait(timeout: .now() + 5), .success)
        guard case let .failure(error)? = outcome, case AgentLinkError.cancelled = error else {
            return XCTFail("Stop answered stopped, so the turn ends stopped and its text isn't posted: \(String(describing: outcome))")
        }
    }

    func testStopWhileTheMessageIsStillBeingPreparedEndsTheTurnWithoutAskingTheAgent() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        link.memoryContext = { _, _, _, _ in
            entered.signal()
            release.wait()
            return nil
        }
        XCTAssertFalse(link.cancel(chat: "42"), "nothing to stop yet")
        let finished = expectation(description: "turn ended")
        var outcome: Error?
        DispatchQueue.global().async {
            do {
                _ = try link.message(chat: "42", text: "write the report")
            } catch {
                outcome = error
            }
            finished.fulfill()
        }
        XCTAssertEqual(entered.wait(timeout: .now() + 5), .success)
        XCTAssertTrue(link.cancel(chat: "42"), "a stop during the memory lookup is taken")
        release.signal()
        wait(for: [finished], timeout: 5)
        guard case AgentLinkError.cancelled? = outcome as? AgentLinkError else {
            return XCTFail("expected a stopped turn, got \(String(describing: outcome))")
        }
        XCTAssertFalse(hermes.requests.contains { $0.path.hasPrefix("/v1/chat") }, "the agent never got the message")
        link.memoryContext = nil
        XCTAssertFalse(link.cancel(chat: "42"))
        XCTAssertFalse((try link.message(chat: "42", text: "and now this")).text.isEmpty, "the next message isn't stopped by the earlier Stop")
    }

    func testAStopThatLandsWhileConnectingStopsTheMessageBeforeTheAgentGetsIt() throws {
        let hermes = FakeHermes()
        let lock = NSLock()
        var armed = false
        var linkRef: AgentLink?
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil)) {
            lock.lock()
            let stopNow = armed
            armed = false
            lock.unlock()
            if stopNow {
                XCTAssertEqual(linkRef?.cancel(chat: "42"), true)
            }
            return try hermes.connect()
        }
        linkRef = link
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        lock.lock()
        armed = true
        lock.unlock()
        XCTAssertThrowsError(try link.message(chat: "42", text: "write the report")) { error in
            guard case AgentLinkError.cancelled? = error as? AgentLinkError else {
                return XCTFail("expected a stopped turn, got \(error)")
            }
        }
        XCTAssertFalse(hermes.requests.contains { $0.path.hasPrefix("/v1/chat") }, "the agent never does the work only to have it thrown away")
        XCTAssertFalse((try link.message(chat: "42", text: "next")).text.isEmpty)
    }

    func testOnlyAChatReplyWaitsOutAQuietAgent() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        hermes.hang = true
        let started = Date()
        XCTAssertThrowsError(try link.runDetached(key: "hook-1-42", text: "check", timeout: 1, onProgress: { _ in })) { error in
            guard case AgentLinkError.transport? = error as? AgentLinkError else {
                return XCTFail("a background call that goes quiet is a dropped connection, got \(error)")
            }
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 3.5, "no extra waiting outside a chat reply")
    }
}

final class QuietHealthTests: XCTestCase {
    func testAQuietAgentIsCheckedOnceAMinuteInsteadOfFourTimes() {
        XCTAssertTrue(Harness.probeDue(quiet: false, failures: 0, waiting: false, sinceLastProbe: 15), "in use: every tick")
        XCTAssertFalse(Harness.probeDue(quiet: true, failures: 0, waiting: false, sinceLastProbe: 45), "quiet: the VM isn't woken every 15 s")
        XCTAssertTrue(Harness.probeDue(quiet: true, failures: 0, waiting: false, sinceLastProbe: Harness.quietHealthInterval))
        XCTAssertTrue(Harness.probeDue(quiet: true, failures: 1, waiting: false, sinceLastProbe: 15), "a missed check is followed up at the usual pace")
        XCTAssertTrue(Harness.probeDue(quiet: true, failures: 0, waiting: true, sinceLastProbe: 15), "a message waiting to be replayed keeps the usual pace")
    }

    func testOnlyRealWorkKeepsTheAgentFromBeingQuiet() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        _ = try link.message(chat: "42", text: "hi")
        XCTAssertFalse(link.isQuiet(for: 0.3))
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertTrue(link.probe())
        XCTAssertTrue(link.isQuiet(for: 0.3), "health checks themselves don't count as use")
    }
}

final class ChildProcessesTests: XCTestCase {
    func testAChildThatIgnoresTheQuitIsKilledAfterTheGracePeriod() throws {
        let stubborn = Process()
        stubborn.executableURL = URL(fileURLWithPath: "/bin/sh")
        stubborn.arguments = ["-c", "trap '' TERM; sleep 30"]
        let polite = Process()
        polite.executableURL = URL(fileURLWithPath: "/bin/sleep")
        polite.arguments = ["30"]
        try stubborn.run()
        try polite.run()
        Thread.sleep(forTimeInterval: 0.2)
        let started = Date()
        ChildProcesses.finish([stubborn, polite], grace: 0.5)
        stubborn.waitUntilExit()
        polite.waitUntilExit()
        XCTAssertFalse(stubborn.isRunning, "a child left running would keep working after Dictator quits")
        XCTAssertFalse(polite.isRunning)
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
    }
}

final class HungMCPServerTests: XCTestCase {
    func testAServerThatStopsAnsweringIsStoppedSoTheNextCallGetsAFreshOne() throws {
        let script = """
        while IFS= read -r line; do
          case "$line" in
            *'"initialize"'*)
              id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\\1/')
              printf '{"jsonrpc":"2.0","id":%s,"result":{"protocolVersion":"2024-11-05","capabilities":{"tools":{}},"serverInfo":{"name":"hung","version":"1"}}}\\n' "$id";;
          esac
        done
        """
        let saved = MCPStdioClient.aliveTimeout
        MCPStdioClient.aliveTimeout = 0.5
        defer { MCPStdioClient.aliveTimeout = saved }
        let client = MCPStdioClient(command: "/bin/sh", args: ["-c", script], environment: ProcessInfo.processInfo.environment)
        defer { client.stop() }
        try client.start(timeout: 10)
        XCTAssertTrue(client.isRunning)
        XCTAssertThrowsError(try client.tools(timeout: 0.5)) { error in
            XCTAssertTrue("\(error)".contains("timed out"), "\(error)")
        }
        let deadline = Date().addingTimeInterval(5)
        while client.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertFalse(client.isRunning, "a hung server isn't reused for every later call")
    }

    func testAServerThatFailsToStartIsTriedLessAndLessOften() {
        XCTAssertEqual(MacMCPServers.startBackoff(failures: 1), 15)
        XCTAssertEqual(MacMCPServers.startBackoff(failures: 3), 60)
        XCTAssertEqual(MacMCPServers.startBackoff(failures: 20), 600)
    }
}

final class ClaudeCodeJobTests: XCTestCase {
    func testTwoChatsCantStartJobsInOneFolderAndAJobThatNeverEndsIsStopped() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("claude-jobs-\(UUID().uuidString)")
        let project = root.appendingPathComponent("Project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fake = root.appendingPathComponent("claude")
        try "#!/bin/sh\nsleep 30\n".write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        let runner = ClaudeCodeRunner(url: nil, journal: Journal(url: nil))
        runner.binaryPath = { fake.path }
        runner.maxJobTime = 1
        var settings = ClaudeCodeSettings()
        settings.folders = [ClaudeCodeRunner.normalized(project.path)]
        runner.save(settings)
        let entered = DispatchSemaphore(value: 0)
        let gate = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var asked = 0
        runner.confirm = { _ in
            lock.lock()
            asked += 1
            let first = asked == 1
            lock.unlock()
            if first {
                entered.signal()
                gate.wait()
            }
            return true
        }
        var first: Result<ClaudeCodeRunner.Job, HarnessFailure>?
        let started = expectation(description: "first start returned")
        DispatchQueue.global().async {
            first = runner.start(task: "one", folder: project.path, session: nil)
            started.fulfill()
        }
        XCTAssertEqual(entered.wait(timeout: .now() + 5), .success)
        let second = runner.start(task: "two", folder: project.path, session: nil)
        guard case let .success(job) = second else {
            return XCTFail("the second chat's job should start: \(second)")
        }
        gate.signal()
        wait(for: [started], timeout: 5)
        guard case let .failure(error)? = first else {
            return XCTFail("two jobs must not edit one folder at once")
        }
        XCTAssertTrue(error.message.contains("already working"), error.message)
        let deadline = Date().addingTimeInterval(10)
        while !runner.running.isEmpty, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        XCTAssertTrue(runner.running.isEmpty, "a job that never ends doesn't hold the folder forever")
        XCTAssertTrue(runner.result(job)["error"].map { "\($0)".contains("without finishing") } ?? false, "\(runner.result(job))")
        XCTAssertEqual(runner.result(job)["status"] as? String, "stopped", "Dictator stopped it at the time limit; it didn't fail")
    }
}

final class MacControlRunTests: XCTestCase {
    func testAChattyErrorStreamDoesNotStallTheCommand() {
        let started = Date()
        let result = MacControl.run(URL(fileURLWithPath: "/bin/sh"), ["-c", "head -c 300000 /dev/zero | tr '\\\\0' e >&2; echo '{\"ok\":true,\"data\":1}'"], timeout: 20)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "300 KB of stderr no longer blocks the child until the timeout")
        XCTAssertFalse(result.isError, result.text)
        XCTAssertTrue(result.text.contains("\"ok\":true"))
        let failed = MacControl.run(URL(fileURLWithPath: "/bin/sh"), ["-c", "echo broken >&2; exit 3"], timeout: 20)
        XCTAssertTrue(failed.isError)
        XCTAssertEqual(failed.text, "broken", "the error output is still reported when there is nothing else")
    }
}

final class RunFailureTests: XCTestCase {
    func testOnlyAnAgentThatWasDownMakesAScheduledRunRetry() throws {
        XCTAssertTrue(Harness.agentWasDown(AgentLinkError.agentNotReady, link: nil))
        XCTAssertTrue(Harness.agentWasDown(AgentLinkError.notConnected, link: nil))
        XCTAssertTrue(Harness.agentWasDown(AgentLinkError.transport("reset"), link: nil), "no agent to ask: it was down")
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        XCTAssertFalse(Harness.agentWasDown(AgentLinkError.transport("timed out"), link: link), "the agent still answers /health, so it may still be doing the job; running it again could do it twice")
        XCTAssertFalse(Harness.agentWasDown(AgentLinkError.agent(status: 503, message: "upstream"), link: link))
        XCTAssertFalse(Harness.runFailure(AgentLinkError.agent(status: 400, message: "bad"), link: link).retryable)
    }
}

final class HostileToolArgumentsTests: XCTestCase {
    func testHugeNumbersFromTheAgentAreRefusedInsteadOfCrashingTeleharness() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("media-hostile-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let media = MediaToolHandler(journal: Journal(url: nil), directory: directory)
        for offset in [Int.max, Int.max - 2] {
            let body = try JSONSerialization.data(withJSONObject: ["upload": "abcdef0123456789", "offset": offset, "data": Data([1, 2, 3]).base64EncodedString()])
            XCTAssertEqual(media.call("video_chunk", body: body).body["ok"] as? Bool, false)
        }
        let automations = Automations(url: nil, journal: Journal(url: nil), readMessages: { _, _ in .success(("Chat", [])) }, run: { _, _ in .success("") }, deliver: { _ in true })
        let far = try automations.schedule(title: "Far", prompt: "x", at: nil, inMinutes: Int.max, everyMinutes: nil, reportTo: "42").get()
        XCTAssertGreaterThan(far.nextRun, Date())
        var controls = HarnessControls()
        controls.resources = { HarnessResources(cpus: 2, memoryMB: 4096, diskGB: 16) }
        let harness = HarnessToolHandler(controls: controls, journal: Journal(url: nil))
        let reply = harness.call("set_vm_resources", body: try JSONSerialization.data(withJSONObject: ["memory_gb": Int.max, "disk_gb": Int.max]))
        XCTAssertEqual(reply.body["ok"] as? Bool, false, "\(reply.body)")
    }
}

final class VideoUploadSweepTests: XCTestCase {
    func testAbandonedVideoUploadsDontPileUp() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("media-sweep-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let saved = MediaToolHandler.folderLimit
        MediaToolHandler.folderLimit = 500
        defer { MediaToolHandler.folderLimit = saved }
        let handler = MediaToolHandler(journal: Journal(url: nil), directory: directory)
        let stale = directory.appendingPathComponent("stale0000")
        try Data(count: 100).write(to: stale)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)], ofItemAtPath: stale.path)
        let older = directory.appendingPathComponent("older000")
        try Data(count: 300).write(to: older)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-1200)], ofItemAtPath: older.path)
        let newer = directory.appendingPathComponent("newer000")
        try Data(count: 300).write(to: newer)
        let body = try JSONSerialization.data(withJSONObject: ["upload": "fresh0123456789", "offset": 0, "data": Data([1]).base64EncodedString()])
        XCTAssertEqual(handler.call("video_chunk", body: body).body["ok"] as? Bool, true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path), "an upload abandoned an hour ago is cleared when the next one starts")
        XCTAssertFalse(FileManager.default.fileExists(atPath: older.path), "over the size cap, the oldest partial upload goes")
        XCTAssertTrue(FileManager.default.fileExists(atPath: newer.path))
    }
}

final class ProxyBusyTests: XCTestCase {
    final class SlowTool: ToolHandler {
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)

        func call(_ tool: String, body: Data) -> ToolReply {
            entered.signal()
            release.wait()
            return .ok("done")
        }
    }

    func testToolCallsBeyondTheLimitAreTurnedAwayInsteadOfPilingUpThreads() throws {
        let saved = ProxyServer.maxHarnessCalls
        ProxyServer.maxHarnessCalls = 1
        defer { ProxyServer.maxHarnessCalls = saved }
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
        let slow = SlowTool()
        proxy.tools.register("harness", slow)
        let finished = expectation(description: "first call finished")
        DispatchQueue.global().async {
            _ = exchange("POST /harness/harness/recent_log HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}", serve: proxy.serve)
            finished.fulfill()
        }
        XCTAssertEqual(slow.entered.wait(timeout: .now() + 5), .success)
        let busy = exchange("POST /harness/harness/recent_log HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}", serve: proxy.serve)
        XCTAssertTrue(busy.head.hasPrefix("HTTP/1.1 503"), busy.head)
        let log = exchange("POST /harness/log HTTP/1.1\r\nContent-Length: 2\r\n\r\nhi", serve: proxy.serve)
        XCTAssertTrue(log.head.hasPrefix("HTTP/1.1 204"), "the guest's log line is never turned away")
        slow.release.signal()
        wait(for: [finished], timeout: 5)
        slow.release.signal()
        let again = exchange("POST /harness/harness/recent_log HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}", serve: proxy.serve)
        XCTAssertTrue(again.head.hasPrefix("HTTP/1.1 200"), "a freed slot is used again: \(again.head)")
    }

    func testWidgetLongPollsShareTheLimitSoAFloodCantPileUpThreads() throws {
        let saved = ProxyServer.maxHarnessCalls
        ProxyServer.maxHarnessCalls = 1
        defer { ProxyServer.maxHarnessCalls = saved }
        let runner = ActionBroker(journal: Journal(url: nil), timeouts: [:])
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil, widgetRunner: runner)
        let finished = expectation(description: "first poll finished")
        DispatchQueue.global().async {
            let first = exchange("GET /harness/widgets/next?wait=3 HTTP/1.1\r\n\r\n", serve: proxy.serve)
            XCTAssertTrue(first.head.hasPrefix("HTTP/1.1 204"), first.head)
            finished.fulfill()
        }
        XCTAssertTrue(runner.waitForApp(timeout: 5), "the first poll is waiting in the runner")
        let busy = exchange("GET /harness/widgets/next?wait=0 HTTP/1.1\r\n\r\n", serve: proxy.serve)
        XCTAssertTrue(busy.head.hasPrefix("HTTP/1.1 503"), "a second long poll while the limit is held is turned away: \(busy.head)")
        let tools = exchange("GET /harness/tools/harness HTTP/1.1\r\n\r\n", serve: proxy.serve)
        XCTAssertTrue(tools.head.hasPrefix("HTTP/1.1 200"), "quick reads are never turned away: \(tools.head)")
        wait(for: [finished], timeout: 10)
        let again = exchange("GET /harness/widgets/next?wait=0 HTTP/1.1\r\n\r\n", serve: proxy.serve)
        XCTAssertTrue(again.head.hasPrefix("HTTP/1.1 204"), "a freed slot is used again: \(again.head)")
    }
}

final class UsageDayTests: XCTestCase {
    func testTheUsageDayMatchesTheOldFormatterInEveryCalendar() {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("usage-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let now = Date()
        try? JSONSerialization.data(withJSONObject: ["day": formatter.string(from: now), "count": 7]).write(to: url)
        XCTAssertEqual(UsageCounter.usedToday(url: url, now: now), 7, "a count saved by an earlier version is still today's")
    }
}

final class UnreadableMCPTokensTests: XCTestCase {
    func testSignInsTeleharnessCantReadAreKeptAsideBeforeTheNextSave() throws {
        let secrets = SecretStore(service: "org.telegram.agent-harness.tests.mcp-unreadable.\(getpid())")
        defer {
            try? secrets.remove(.mcp)
            try? secrets.remove(account: MCPTokenStore.unreadableAccount)
        }
        try secrets.set(.mcp, value: "{\"written by\": \"a newer Dictator\"}")
        let store = MCPTokenStore(secrets: secrets)
        store.set("app", MCPOAuthTokens(accessToken: "a", refreshToken: "r", expiresAt: nil, tokenEndpoint: "https://auth.example.com/token", clientId: "c", clientSecret: nil, resource: "https://mcp.example.com/mcp"))
        XCTAssertEqual(store.get("app")?.accessToken, "a", "saving still works")
        XCTAssertEqual(try secrets.get(account: MCPTokenStore.unreadableAccount), "{\"written by\": \"a newer Dictator\"}", "the sign-ins it couldn't read are kept, not overwritten")
    }
}

final class ClaudeCodeStreamTests: XCTestCase {
    func testAJobTurnsClaudesStreamIntoStepsASummaryAndAResumableSession() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("claude-stream-\(UUID().uuidString)")
        let project = root.appendingPathComponent("App")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let lines = [
            #"{"type":"system","session_id":"11111111-2222-3333-4444-555555555555"}"#,
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"Looking at the build."}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Edit","input":{"file_path":"/x/App/Sources/Bar.swift"}}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"xcodebuild test"}}]}}"#,
            #"{"type":"result","session_id":"11111111-2222-3333-4444-555555555555","num_turns":3,"result":"Fixed Bar.swift; tests pass."}"#,
        ]
        let fake = root.appendingPathComponent("claude")
        try ("#!/bin/sh\n" + lines.map { "echo '\($0)'" }.joined(separator: "\n") + "\n").write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        let runner = ClaudeCodeRunner(url: nil, journal: Journal(url: nil))
        runner.binaryPath = { fake.path }
        var settings = ClaudeCodeSettings()
        settings.askEachTask = false
        settings.folders = [ClaudeCodeRunner.normalized(project.path)]
        runner.save(settings)
        let job = try runner.start(task: "fix the build", folder: project.path, session: nil).get()
        let deadline = Date().addingTimeInterval(10)
        while !runner.running.isEmpty, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        let result = runner.result(job)
        XCTAssertEqual(result["session"] as? String, "11111111-2222-3333-4444-555555555555", "the next task can resume this session")
        XCTAssertEqual(result["steps"] as? [String], ["Edited Bar.swift", "Ran xcodebuild test"])
        XCTAssertEqual(result["turns"] as? Int, 3)
        XCTAssertTrue("\(result)".contains("Fixed Bar.swift; tests pass."), "\(result)")
        XCTAssertNil(result["error"])
        XCTAssertEqual(ClaudeCodeRunner.describe(tool: "mcp__xcode__BuildProject", input: [:]), "Used BuildProject")
    }

    func testASignedOutClaudeCodeStillGetsTheSignInHint() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("claude-login-\(UUID().uuidString)")
        let project = root.appendingPathComponent("App")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fake = root.appendingPathComponent("claude")
        try "#!/bin/sh\necho 'Invalid API key · Please run /login' >&2\nexit 1\n".write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        for _ in 0 ..< 5 {
            let runner = ClaudeCodeRunner(url: nil, journal: Journal(url: nil))
            runner.binaryPath = { fake.path }
            var settings = ClaudeCodeSettings()
            settings.askEachTask = false
            settings.folders = [ClaudeCodeRunner.normalized(project.path)]
            runner.save(settings)
            let job = try runner.start(task: "fix the build", folder: project.path, session: nil).get()
            let deadline = Date().addingTimeInterval(10)
            while !runner.running.isEmpty, Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            XCTAssertTrue((runner.result(job)["error"] as? String)?.contains("isn't signed in") == true, "the login error on stderr is read before the job finishes")
        }
    }
}

final class MoreHostileInputTests: XCTestCase {
    func testAHugeLoopIntervalInSecondsIsCappedInsteadOfCrashing() {
        guard case let .start(_, interval, _) = LoopCommand.parse("9223372036854775807s check the deploy") else {
            return XCTFail("the loop starts with the longest allowed interval")
        }
        XCTAssertEqual(interval, LoopCommand.maximumInterval)
    }

    func testANegativeReattachOffsetCantCrashALongTurn() {
        let turns = LiveTurns()
        let turn = turns.begin(chat: "42", key: "42", clientTurn: nil, stream: nil)
        for index in 0 ... LiveTurn.maxEvents + 10 {
            turn.emit(["progress": ["type": "tool", "id": "t\(index)", "status": "started"]])
        }
        turn.finish(["reply": "done"], state: .done)
        var fds: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        defer { close(fds[0]); close(fds[1]) }
        let drained = DispatchSemaphore(value: 0)
        let reader = fds[1]
        Thread {
            var chunk = [UInt8](repeating: 0, count: 65536)
            while read(reader, &chunk, chunk.count) > 0 {}
            drained.signal()
        }.start()
        turn.attach(SocketWriter(fd: fds[0]), afterEvents: Int.min)
        shutdown(fds[0], SHUT_WR)
        XCTAssertEqual(drained.wait(timeout: .now() + 5), .success)
    }

    func testAnMCPServersProgressNumbersCantCrashTeleharness() {
        let update = MCPProgress.parse(["jsonrpc": "2.0", "method": "notifications/progress", "params": ["progressToken": "x", "progress": 1e300, "total": Double.infinity]])
        XCTAssertNotNil(update)
        XCTAssertEqual(MCPProgress.parse(["method": "notifications/progress", "params": ["progressToken": "x", "progress": 3, "total": 10]])?.update.text, "3 of 10")
    }
}
