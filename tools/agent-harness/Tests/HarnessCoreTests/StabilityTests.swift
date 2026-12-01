import XCTest
@testable import HarnessCore

final class StabilityTests: XCTestCase {
    private func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stability-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testOnlyOneInstanceHoldsTheLock() {
        let url = temporaryDirectory().appendingPathComponent("harness.lock")
        let first = InstanceLock(url: url)
        let second = InstanceLock(url: url)
        XCTAssertTrue(first.acquire())
        XCTAssertEqual(first.owner, getpid())
        XCTAssertFalse(second.acquire(waiting: 0.3))
        XCTAssertFalse(second.isHeld)
        first.release()
        XCTAssertTrue(second.acquire())
        second.release()
    }

    func testWaitingForTheLockSucceedsWhenTheOldInstanceQuits() {
        let url = temporaryDirectory().appendingPathComponent("harness.lock")
        var old: InstanceLock? = InstanceLock(url: url)
        XCTAssertTrue(old!.acquire())
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { old = nil }
        let fresh = InstanceLock(url: url)
        XCTAssertTrue(fresh.acquire(waiting: 5))
        fresh.release()
    }

    func testJournalAppendsAfterAnotherWriterGrewTheFile() throws {
        let url = temporaryDirectory().appendingPathComponent("journal.log")
        let journal = Journal(url: url)
        journal.log("test", "first")
        journal.flush()
        let other = try FileHandle(forWritingTo: url)
        try other.seekToEnd()
        other.write(Data("someone else wrote a much longer line here\n".utf8))
        try other.close()
        journal.log("test", "second")
        journal.flush()
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("someone else wrote a much longer line here\n"))
        XCTAssertTrue(text.contains("second"))
        XCTAssertEqual(text.components(separatedBy: "\n").filter { !$0.isEmpty }.count, 3)
    }

    func testAnAnswerThatKeepsRepeatingItselfIsCutLongBeforeTheCap() {
        let translator = ResponsesStreamTranslator(streaming: true, model: "m", outputLimit: 128_000)
        translator.head(status: 200)
        var fed = 0
        while !translator.capped && fed < 100_000 {
            _ = translator.feed(ResponsesBridgeTests.event(["type": "response.output_text.delta", "item_id": "msg_1", "delta": "The deposit arrived on September 30. "]))
            fed += 37
        }
        XCTAssertTrue(translator.looping)
        XCTAssertLessThan(fed, 20_000, "a loop is cut after a few KB, not after six minutes at the 128 KB cap")
        XCTAssertTrue(ProxyServer.timing(UpstreamFetcher.Result(status: 200, bytes: 1, error: nil, firstByte: nil), translator).contains("kept repeating itself"))
    }

    func testALoopWithALongPeriodIsCutToo() {
        let paragraph = (0 ..< 12).map { "Line \($0): the deposit on September 30 doesn't match the note of October 1, so check the invoice dates again. " }.joined()
        XCTAssertGreaterThan(paragraph.utf8.count, 700)
        let translator = ResponsesStreamTranslator(streaming: true, model: "m", outputLimit: 128_000)
        translator.head(status: 200)
        var fed = 0
        while !translator.capped && fed < 100_000 {
            _ = translator.feed(ResponsesBridgeTests.event(["type": "response.output_text.delta", "item_id": "msg_1", "delta": paragraph]))
            fed += paragraph.utf8.count
        }
        XCTAssertTrue(translator.looping)
        XCTAssertLessThan(fed, 16_000)
        let retry = ResponsesStreamTranslator(streaming: true, model: "m", outputLimit: 20_000, loopGuard: false)
        retry.head(status: 200)
        var again = 0
        while !retry.capped && again < 100_000 {
            _ = retry.feed(ResponsesBridgeTests.event(["type": "response.output_text.delta", "item_id": "msg_1", "delta": paragraph]))
            again += paragraph.utf8.count
        }
        XCTAssertFalse(retry.looping, "the retry after a cut runs to the cap, in case the repetition was wanted")
        XCTAssertGreaterThan(again, 20_000)
        let cuts = LoopCuts()
        cuts.record("abc")
        XCTAssertTrue(cuts.take("abc"))
        XCTAssertFalse(cuts.take("abc"), "only the next identical request runs unguarded")
        XCTAssertNotEqual(LoopCuts.fingerprint(Data("a".utf8)), LoopCuts.fingerprint(Data("b".utf8)))
        let messages: [[String: Any]] = [["role": "user", "content": "check the order"]]
        XCTAssertEqual(LoopCuts.fingerprint(chat: ["messages": messages, "max_tokens": 16384]), LoopCuts.fingerprint(chat: ["messages": messages, "max_tokens": 8192]), "Hermes asks again with the same conversation but not byte for byte the same body")
        XCTAssertNotEqual(LoopCuts.fingerprint(chat: ["messages": messages]), LoopCuts.fingerprint(chat: ["messages": messages + [["role": "assistant", "content": "ok"]]]))
    }

    func testOneVerbatimRestatementIsNotALoop() {
        let translator = ResponsesStreamTranslator(streaming: true, model: "m", outputLimit: 128_000)
        translator.head(status: 200)
        let document = (0 ..< 80).map { "Clause \($0 * 7 % 61): the tenant pays \($0 * 13 % 97) EUR on day \($0 % 28 + 1), and notice is \($0 % 5 + 1) months. " }.joined()
        XCTAssertGreaterThan(document.utf8.count, 5000)
        for text in ["Original:\n", document, "\nFixed copy, unchanged:\n", document] {
            _ = translator.feed(ResponsesBridgeTests.event(["type": "response.function_call_arguments.delta", "item_id": "fc_1", "delta": text]))
        }
        XCTAssertFalse(translator.looping, "writing the same text twice in one answer is not a loop")
        XCTAssertNotEqual(LoopCuts.fingerprint(chat: ["messages": NSNull()]), "", "a body without a messages list must not crash the proxy")
        XCTAssertEqual(LoopCuts.fingerprint(chat: ["messages": "x"]), LoopCuts.fingerprint(chat: [:]))
    }

    func testASkillNameThatNeverEndsIsCutAtOnce() {
        let translator = ResponsesStreamTranslator(streaming: true, model: "m", outputLimit: 128_000)
        translator.head(status: 200)
        _ = translator.feed(ResponsesBridgeTests.event(["type": "response.output_item.added", "item": ["type": "function_call", "id": "fc_1", "call_id": "c1", "name": "skill_view"]]))
        var fed = 0
        var part = 0
        while !translator.capped && fed < 100_000 {
            part += 1
            let piece = "{\"name\": \"document-to-action-items-\(part)-" + String(repeating: "x", count: part % 7) + "\""
            _ = translator.feed(ResponsesBridgeTests.event(["type": "response.function_call_arguments.delta", "item_id": "fc_1", "delta": piece]))
            fed += piece.utf8.count
        }
        XCTAssertTrue(translator.looping)
        XCTAssertLessThan(fed, 800, "skill_view takes a name, so half a KB of arguments is already a loop")
        let widget = ResponsesStreamTranslator(streaming: true, model: "m", outputLimit: 128_000)
        widget.head(status: 200)
        _ = widget.feed(ResponsesBridgeTests.event(["type": "response.output_item.added", "item": ["type": "function_call", "id": "fc_2", "call_id": "c2", "name": "mcp__widgets__send_widget"]]))
        for row in 0 ..< 200 {
            _ = widget.feed(ResponsesBridgeTests.event(["type": "response.function_call_arguments.delta", "item_id": "fc_2", "delta": "<p>Item \(row): \(row * 31 % 997) units</p>"]))
        }
        XCTAssertFalse(widget.looping, "other tools take long arguments")
        let retry = ResponsesStreamTranslator(streaming: true, model: "m", outputLimit: 128_000, loopGuard: false)
        retry.head(status: 200)
        _ = retry.feed(ResponsesBridgeTests.event(["type": "response.output_item.added", "item": ["type": "function_call", "id": "fc_3", "call_id": "c3", "name": "skill_view"]]))
        _ = retry.feed(ResponsesBridgeTests.event(["type": "response.function_call_arguments.delta", "item_id": "fc_3", "delta": "{\"name\": \"follow-ups" + String(repeating: "-ups", count: 700)]))
        _ = retry.feed(ResponsesBridgeTests.event(["type": "response.function_call_arguments.delta", "item_id": "fc_3", "delta": "-ups"]))
        XCTAssertTrue(retry.looping, "a skill name is never 2 KB, even on the retry that runs without the repetition check")
    }

    func testANumericDataArrayIsNotTakenForALoop() {
        let translator = ResponsesStreamTranslator(streaming: true, model: "m", outputLimit: 128_000)
        translator.head(status: 200)
        var value = 17.0
        for index in 0 ..< 6000 {
            value = (value * 1.37 + Double(index % 11)).truncatingRemainder(dividingBy: 997)
            _ = translator.feed(ResponsesBridgeTests.event(["type": "response.function_call_arguments.delta", "item_id": "fc_1", "delta": String(format: "%.2f, ", value)]))
        }
        XCTAssertFalse(translator.looping, "chart data embedded in a widget varies even when its shape repeats")
    }

    func testLongStructuredOutputIsNotTakenForALoop() {
        let translator = ResponsesStreamTranslator(streaming: true, model: "m", outputLimit: 128_000)
        translator.head(status: 200)
        let names = ["Anna", "Ben", "Clara", "Dmitri", "Eva", "Farid", "Gita", "Hugo"]
        for row in 0 ..< 1500 {
            let cell = "<tr><td>\(row)</td><td>\(names[row % names.count]) \(row * 37 % 1000)</td><td>\(Double(row) * 1.25)</td></tr>\n"
            _ = translator.feed(ResponsesBridgeTests.event(["type": "response.function_call_arguments.delta", "item_id": "fc_1", "delta": cell]))
        }
        XCTAssertFalse(translator.looping, "a big HTML table repeats its tags but not its data")
        XCTAssertTrue(ResponsesStreamTranslator.repeats(Array(String(repeating: "ab", count: 3000).utf8)))
        XCTAssertFalse(ResponsesStreamTranslator.repeats(Array(String(repeating: "ab", count: 100).utf8)), "too short to judge")
    }

    func testRunawayOutputIsCutOffWithLengthFinish() {
        let translator = ResponsesStreamTranslator(streaming: true, model: "m", outputLimit: 1000)
        translator.head(status: 200)
        var emissions: [ResponsesStreamTranslator.Emission] = []
        for _ in 0..<50 {
            emissions += translator.feed(ResponsesBridgeTests.event(["type": "response.output_text.delta", "item_id": "msg_1", "delta": String(repeating: "a", count: 100)]))
        }
        XCTAssertTrue(translator.capped)
        emissions += translator.finish()
        XCTAssertTrue(translator.finish().isEmpty)
        let chunks = ResponsesBridgeTests.chunks(emissions)
        let text = chunks.compactMap { (($0["choices"] as? [[String: Any]])?.first?["delta"] as? [String: Any])?["content"] as? String }.joined()
        XCTAssertLessThanOrEqual(text.utf8.count, 1100)
        XCTAssertEqual(((chunks.last?["choices"] as? [[String: Any]])?.first)?["finish_reason"] as? String, "length")
        guard case let .chunk(last) = emissions.last else {
            return XCTFail("no closing chunk")
        }
        XCTAssertEqual(String(decoding: last, as: UTF8.self), "data: [DONE]\n\n")
        XCTAssertTrue(ProxyServer.timing(UpstreamFetcher.Result(status: 200, bytes: 1, error: nil, firstByte: nil), translator).contains("cut off"))
    }

    func testAStreamThatNeverSeparatesItsEventsIsCutOffInsteadOfFillingMemory() {
        let saved = ResponsesStreamTranslator.pendingLimit
        ResponsesStreamTranslator.pendingLimit = 10_000
        defer { ResponsesStreamTranslator.pendingLimit = saved }
        let translator = ResponsesStreamTranslator(streaming: false, model: "m")
        translator.head(status: 200)
        for _ in 0..<20 {
            _ = translator.feed(Data(String(repeating: "x", count: 1_000).utf8))
        }
        XCTAssertTrue(translator.capped)
        XCTAssertEqual(translator.finish().first, .respond(status: 502, body: ResponsesStreamTranslator.errorJSON(message: "ChatGPT sent an answer Dictator couldn't read. Try again.", code: "unreadable")))
    }

    func testAStreamOfEventsWithoutOutputFailsSoTheAgentRetries() {
        let saved = ResponsesStreamTranslator.idleLimit
        ResponsesStreamTranslator.idleLimit = 5_000
        defer { ResponsesStreamTranslator.idleLimit = saved }
        let translator = ResponsesStreamTranslator(streaming: true, model: "m")
        translator.head(status: 200)
        var emissions = translator.feed(ResponsesBridgeTests.event(["type": "response.output_text.delta", "item_id": "msg_1", "delta": "Hi"]))
        for _ in 0..<200 {
            emissions += translator.feed(ResponsesBridgeTests.event(["type": "response.reasoning_summary_text.delta", "item_id": "rs_1", "delta": String(repeating: "x", count: 50)]))
        }
        XCTAssertTrue(translator.capped)
        XCTAssertEqual(translator.runaway, "response.reasoning_summary_text.delta")
        emissions += translator.finish()
        let chunks = ResponsesBridgeTests.chunks(emissions)
        XCTAssertEqual((chunks.last?["error"] as? [String: Any])?["code"] as? String, "runaway")
        guard case let .chunk(last) = emissions.last else {
            return XCTFail("no closing chunk")
        }
        XCTAssertEqual(String(decoding: last, as: UTF8.self), "data: [DONE]\n\n")
        XCTAssertTrue(ProxyServer.timing(UpstreamFetcher.Result(status: 200, bytes: 1, error: nil, firstByte: nil), translator).contains("response.reasoning_summary_text.delta events without output"))
        let quiet = ResponsesStreamTranslator(streaming: false, model: "m")
        quiet.head(status: 200)
        for _ in 0..<200 {
            _ = quiet.feed(ResponsesBridgeTests.event(["type": "response.created", "response": ["id": "r"]]))
        }
        XCTAssertNotNil(quiet.runaway)
        XCTAssertEqual(quiet.finish().first, .respond(status: 502, body: ResponsesStreamTranslator.errorJSON(message: "ChatGPT got stuck sending the same kind of data without an answer. Try again.", code: "runaway")))
    }

    func testOutputBetweenOtherEventsKeepsALongStreamGoing() {
        let saved = ResponsesStreamTranslator.idleLimit
        ResponsesStreamTranslator.idleLimit = 5_000
        defer { ResponsesStreamTranslator.idleLimit = saved }
        let translator = ResponsesStreamTranslator(streaming: true, model: "m")
        translator.head(status: 200)
        for index in 0..<400 {
            _ = translator.feed(ResponsesBridgeTests.event(["type": "response.reasoning_summary_text.delta", "item_id": "rs_1", "delta": String(repeating: "x", count: 50)]))
            if index % 20 == 0 {
                _ = translator.feed(ResponsesBridgeTests.event(["type": "response.output_text.delta", "item_id": "msg_1", "delta": "word "]))
            }
        }
        _ = translator.feed(ResponsesBridgeTests.event(["type": "response.completed", "response": ["status": "completed"]]))
        XCTAssertFalse(translator.capped)
        XCTAssertNil(translator.runaway)
        let chunks = ResponsesBridgeTests.chunks(translator.finish())
        XCTAssertEqual(((chunks.last?["choices"] as? [[String: Any]])?.first)?["finish_reason"] as? String, "stop")
    }

    func testNormalAnswersAreNotCapped() {
        XCTAssertEqual(ResponsesStreamTranslator.outputLimit(maxTokens: 16_000), 128_000)
        XCTAssertEqual(ResponsesStreamTranslator.outputLimit(maxTokens: 10), 32_000)
        let translator = ResponsesStreamTranslator(streaming: false, model: "m", outputLimit: ResponsesStreamTranslator.outputLimit(maxTokens: 16_000))
        translator.head(status: 200)
        _ = translator.feed(ResponsesBridgeTests.event(["type": "response.output_text.delta", "item_id": "msg_1", "delta": String(repeating: "word ", count: 4000)]))
        XCTAssertFalse(translator.capped)
    }
}

final class CredentialCacheTests: XCTestCase {
    func testCredentialsAreReadFromTheKeychainOnceAndSavesStayVisible() throws {
        var stored: String?
        let store = KeychainChatGPTStore(read: { stored }, write: { stored = $0 })
        for _ in 0..<100 {
            XCTAssertNil(store.load())
        }
        XCTAssertEqual(store.reads, 1, "status polls must not hit the keychain every time")
        var credentials = ChatGPTCredentials()
        credentials.clientId = "client"
        try store.save(credentials)
        XCTAssertEqual(store.load()?.clientId, "client")
        XCTAssertEqual(store.reads, 1)
    }

    func testAFailedSaveKeepsTheNewCredentialsUntilTheKeychainTakesThem() {
        var stored: String? = nil
        var locked = true
        let store = KeychainChatGPTStore(read: { stored }, write: { text in
            if locked {
                throw HarnessFailure("locked")
            }
            stored = text
        })
        XCTAssertNil(store.load())
        stored = "{\"clientId\":\"from-keychain\"}"
        var credentials = ChatGPTCredentials()
        credentials.clientId = "unsaved"
        XCTAssertThrowsError(try store.save(credentials))
        XCTAssertEqual(store.load()?.clientId, "unsaved", "a rotated refresh token is only in memory; reading the old one back would sign the user out")
        XCTAssertEqual(stored, "{\"clientId\":\"from-keychain\"}", "the keychain isn't touched while it refuses")
        locked = false
        XCTAssertEqual(store.load()?.clientId, "unsaved")
        XCTAssertTrue(stored?.contains("unsaved") == true, "the write is retried on the next read")
    }
}

final class BootRetryTests: XCTestCase {
    func testBacksOffThenKeepsRetryingEvery90Seconds() {
        var retry = BootRetry()
        XCTAssertEqual((0..<6).map { _ in retry.failed() }, [10, 30, 90, 90, 90, 90], "the agent never gives up on coming back online")
        retry.succeeded()
        XCTAssertEqual(retry.failed(), 10)
    }

    func testNeverRetriesWhileQuittingRunningOrBusy() {
        XCTAssertTrue(BootRetry.shouldRetry(quitting: false, running: false, phase: .failed))
        XCTAssertFalse(BootRetry.shouldRetry(quitting: true, running: false, phase: .failed))
        XCTAssertFalse(BootRetry.shouldRetry(quitting: false, running: true, phase: .starting))
        XCTAssertFalse(BootRetry.shouldRetry(quitting: false, running: false, phase: .provisioning))
        XCTAssertFalse(BootRetry.shouldRetry(quitting: false, running: false, phase: .installingPlugin))
    }
}

final class LaneCooldownTests: XCTestCase {
    func testRejectedLanesComeBackAfterTheCooldown() {
        let rejected = Date()
        XCTAssertTrue(AgentLink.lanesAllowed(rejectedAt: nil))
        XCTAssertFalse(AgentLink.lanesAllowed(rejectedAt: rejected, now: rejected.addingTimeInterval(60)))
        XCTAssertTrue(AgentLink.lanesAllowed(rejectedAt: rejected, now: rejected.addingTimeInterval(AgentLink.laneCooldown)))
        XCTAssertTrue(AgentLink.rejectsLanes(status: 502, message: "Agent task failed: permission_denied"))
        XCTAssertTrue(AgentLink.rejectsLanes(status: 409, message: "permission_denied"), "non-streamed turns get the lane refusal as 409")
        XCTAssertFalse(AgentLink.rejectsLanes(status: 409, message: "session busy"))
        XCTAssertFalse(AgentLink.rejectsLanes(status: 500, message: "boom"))
    }
}

final class GuestBootstrapTests: XCTestCase {
    func testWidgetRestartOnlyTargetsTheAgentUserAndPythonExists() {
        let script = GuestScripts.bootstrap(config: .default, agentAPIKey: "k")
        XCTAssertTrue(script.contains("pkill -u \"$(id -u)\" -f harness_widgets.py"))
        XCTAssertFalse(script.contains("\npkill -f harness_widgets.py"))
        XCTAssertTrue(script.contains("ln -s \"$(command -v python3)\" \"$HOME/.local/bin/python\""))
    }

    func testAGatewayRestartLoopKeepsAnUnchangedWorkerRunningSoVMCommandsFinish() throws {
        let script = GuestScripts.bootstrap(config: .default, agentAPIKey: "k")
        XCTAssertTrue(script.contains("cmp -s \"$HOME/.harness/harness_widgets.py.new\" \"$HOME/.harness/harness_widgets.py\" && pgrep -u \"$(id -u)\" -f harness_widgets.py >/dev/null; then rm -f"), "a running, unchanged worker isn't killed, so Dictator's own VM commands survive a blocked gateway retrying every few seconds")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("bootstrap-\(UUID().uuidString).sh")
        defer { try? FileManager.default.removeItem(at: file) }
        try script.write(to: file, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-n", file.path]
        let output = Pipe()
        process.standardError = output
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }
}

final class MemoryTuningTests: XCTestCase {
    func testBootSyncsTheRerankCapIdempotently() throws {
        let script = try XCTUnwrap(HarnessPlugins.bootScript(internet: false, whisper: false))
        XCTAssertTrue(script.contains(HarnessPlugins.memoryTuningScript))
        XCTAssertTrue(HarnessPlugins.memoryEnvironment.contains("HINDSIGHT_API_RERANKER_MAX_CANDIDATES_LOW=20"))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tuning-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let env = dir.appendingPathComponent("env")
        try "A=1\nHINDSIGHT_API_RERANKER_MAX_CANDIDATES_LOW=7\nB=2\n".write(to: env, atomically: true, encoding: .utf8)
        let local = HarnessPlugins.memoryTuningScript
            .replacingOccurrences(of: "/etc/harness-hindsight/env", with: env.path)
            .replacingOccurrences(of: "/run/", with: dir.path + "/")
            .replacingOccurrences(of: "install -m 640 -o root -g hindsight", with: "cp")
            .replacingOccurrences(of: "systemctl try-restart harness-hindsight.service", with: "echo restarted >> \(dir.path)/restarts")
            .replacingOccurrences(of: "/usr/local/bin/harness-log", with: "cat >/dev/null")
        for _ in 0..<3 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-c", local]
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
        }
        XCTAssertEqual(try String(contentsOf: env, encoding: .utf8), "A=1\nB=2\n" + HarnessPlugins.memoryTunedPairs.joined(separator: "\n") + "\n")
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("restarts"), encoding: .utf8), "restarted\n", "only a real change restarts deep memory")
    }

    func testFootprintSettingsReachNewAndExistingInstalls() {
        for pair in ["HINDSIGHT_API_DB_POOL_MAX_SIZE=10", "OMP_NUM_THREADS=2", "MALLOC_ARENA_MAX=2", HarnessPlugins.memoryEmbeddingFilePair] {
            XCTAssertTrue(HarnessPlugins.memoryEnvironment.contains(pair), pair)
        }
        XCTAssertTrue(HarnessPlugins.memoryTunedPairs.contains("MALLOC_ARENA_MAX=2"))
        XCTAssertFalse(HarnessPlugins.memoryTunedPairs.contains(HarnessPlugins.memoryEmbeddingFilePair), "the int8 model is only switched on once it is downloaded")
    }

    func testInt8ModelSwitchesOnlyAfterItDownloads() throws {
        for succeeds in [true, false] {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("int8-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let env = dir.appendingPathComponent("env")
            try "A=1\nHINDSIGHT_API_EMBEDDINGS_ONNX_FILE=onnx/model.onnx\n".write(to: env, atomically: true, encoding: .utf8)
            let python = dir.appendingPathComponent("python")
            try "#!/bin/bash\necho \"$@\" >> \(dir.path)/downloads\nexit \(succeeds ? 0 : 1)\n".write(to: python, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: python.path)
            let local = HarnessPlugins.memoryTuningScript
                .replacingOccurrences(of: "/etc/harness-hindsight/env", with: env.path)
                .replacingOccurrences(of: "/run/", with: dir.path + "/")
                .replacingOccurrences(of: "/opt/harness-hindsight/bin/python", with: python.path)
                .replacingOccurrences(of: "runuser -u hindsight -- env", with: "env")
                .replacingOccurrences(of: "timeout 900 ", with: "")
                .replacingOccurrences(of: ") </dev/null >/dev/null 2>&1 &", with: ")")
                .replacingOccurrences(of: "install -m 640 -o root -g hindsight", with: "cp")
                .replacingOccurrences(of: "systemctl try-restart harness-hindsight.service", with: "echo restarted >> \(dir.path)/restarts")
                .replacingOccurrences(of: "/usr/local/bin/harness-log", with: "cat >/dev/null")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-c", local]
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
            let result = try String(contentsOf: env, encoding: .utf8)
            XCTAssertTrue(try String(contentsOf: dir.appendingPathComponent("downloads"), encoding: .utf8).contains(HarnessPlugins.memoryEmbeddingFile))
            XCTAssertEqual(result.contains(HarnessPlugins.memoryEmbeddingFilePair + "\n"), succeeds)
            XCTAssertEqual(result.contains("HINDSIGHT_API_EMBEDDINGS_ONNX_FILE=onnx/model.onnx\n"), !succeeds)
        }
    }
}

final class GuestMemoryTests: XCTestCase {
    func testEveryBootTurnsOnCompressedSwapOnce() throws {
        for internet in [true, false] {
            let script = try XCTUnwrap(HarnessPlugins.bootScript(internet: internet, whisper: false))
            XCTAssertTrue(script.contains(GuestMemory.zramScript))
        }
        let zram = GuestMemory.zramScript
        XCTAssertTrue(zram.hasPrefix("if ! grep -q '^/dev/zram' /proc/swaps"), "a second boot script run leaves the swap alone")
        XCTAssertTrue(zram.contains("echo zstd > /sys/block/zram0/comp_algorithm 2>/dev/null || echo lz4"))
        XCTAssertTrue(zram.contains("$((total * 512)) > /sys/block/zram0/disksize"), "half of MemTotal (kB) in bytes")
        XCTAssertTrue(zram.contains("vm.swappiness=100"))
        let syntax = Process()
        syntax.executableURL = URL(fileURLWithPath: "/bin/bash")
        syntax.arguments = ["-n", "-c", zram]
        try syntax.run()
        syntax.waitUntilExit()
        XCTAssertEqual(syntax.terminationStatus, 0)
    }

    func testSettingsAreReadFromDiskOnlyWhenTheyChange() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("config-cache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = HarnessPaths(root: root)
        let harness = try Harness(paths: paths, secrets: SecretStore(service: "org.telegram.agent-harness.tests.config.\(getpid())"))
        harness.handlesSignals = false
        var config = HarnessConfig.default
        config.model = "first"
        try config.save(to: paths.config)
        XCTAssertEqual(try harness.loadConfig().model, "first")
        let reads = harness.configReads
        for _ in 0 ..< 20 {
            XCTAssertEqual(try harness.loadConfig().model, "first")
        }
        XCTAssertEqual(harness.configReads, reads, "the window's refresh doesn't decode settings that didn't change")
        config.model = "second"
        try config.save(to: paths.config)
        XCTAssertEqual(try harness.loadConfig().model, "second", "a saved change is seen at once")
        var store = PluginStore()
        store.installed["toolbox"] = PluginStore.Record(version: 1, installedAt: Date(), signature: "a")
        try store.save(to: paths.plugins)
        XCTAssertEqual(Set(harness.plugins.installed.keys), ["toolbox"])
        store.installed["memory"] = PluginStore.Record(version: 1, installedAt: Date(), signature: "b")
        try store.save(to: paths.plugins)
        XCTAssertEqual(Set(harness.plugins.installed.keys), ["toolbox", "memory"], "an installed plugin is seen at once")
    }
}
