import XCTest
@testable import HarnessCore

final class FakeHindsight {
    struct Call {
        let method: String
        let path: String
        let body: [String: Any]
    }

    private let lock = NSLock()
    private var log: [Call] = []
    var reply: (Call) -> (Int, [String: Any]) = { _ in (200, ["success": true]) }
    var delay: TimeInterval = 0

    var calls: [Call] {
        lock.lock()
        defer { lock.unlock() }
        return log
    }

    func connect() throws -> Int32 {
        var fds: [Int32] = [0, 0]
        precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        let serverFd = fds[1]
        DispatchQueue.global().async { [self] in
            defer { close(serverFd) }
            guard let request = try? HTTPRequestReader(source: FileDescriptorSource(fd: serverFd)).readRequest() else { return }
            let call = Call(method: request.method, path: request.target, body: (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] ?? [:])
            lock.lock()
            log.append(call)
            let handler = reply
            lock.unlock()
            if delay > 0 {
                Thread.sleep(forTimeInterval: delay)
            }
            let (status, object) = handler(call)
            SocketWriter(fd: serverFd).respondJSON(status: status, object)
        }
        return fds[0]
    }
}

final class DeepMemoryTests: XCTestCase {
    private func makeMemory(turns: [(String, Date)]) -> UserMemory {
        var clock = Date(timeIntervalSince1970: 0)
        let memory = UserMemory(url: nil, journal: Journal(url: nil), now: { clock })
        for (chat, date) in turns {
            clock = date
            memory.record(chat: chat, user: "message in \(chat) at \(date.timeIntervalSince1970)", reply: "ok")
        }
        return memory
    }

    private func makeDeep(_ server: FakeHindsight, installed: Bool = true) -> DeepMemory {
        let deep = DeepMemory(stateURL: nil, journal: Journal(url: nil)) { try server.connect() }
        deep.isEnabled = { installed }
        return deep
    }

    func testSyncCreatesBankAndSendsTurnsGroupedByChatAndDay() {
        let server = FakeHindsight()
        let deep = makeDeep(server)
        let base = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date().addingTimeInterval(-3 * 86400))!
        let memory = makeMemory(turns: [("1:100", base), ("1:100", base.addingTimeInterval(60)), ("1:200", base.addingTimeInterval(120)), (EvalChats.prefix + "000000000000000001", base.addingTimeInterval(180)), ("1:100", base.addingTimeInterval(240))])
        let result = deep.sync(memory: memory, usage: nil, force: false)
        XCTAssertNil(result.failureMessage)
        XCTAssertTrue(result.didWork)
        let calls = server.calls
        XCTAssertEqual(calls.first?.method, "PUT")
        XCTAssertEqual(calls.first?.path, "/v1/default/banks/\(DeepMemory.bank)")
        XCTAssertEqual(calls.first?.body["enable_observations"] as? Bool, true)
        let retains = calls.filter { $0.path.hasSuffix("/memories") }
        let items = retains.flatMap { $0.body["items"] as? [[String: Any]] ?? [] }
        XCTAssertEqual(retains.first?.body["async"] as? Bool, true)
        XCTAssertEqual(Set(items.compactMap { $0["document_id"] as? String }).count, 2)
        let content = items.compactMap { $0["content"] as? String }.joined()
        XCTAssertFalse(content.contains(EvalChats.prefix))
        XCTAssertEqual(content.components(separatedBy: "User: ").count - 1, 4)
        let before = server.calls.count
        XCTAssertFalse(deep.sync(memory: memory, usage: nil, force: true).didWork)
        XCTAssertEqual(server.calls.count, before)
    }

    func testASyncCutOffHalfwayDoesNotSendTheSameConversationTwice() {
        let server = FakeHindsight()
        let deep = makeDeep(server)
        let base = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date().addingTimeInterval(-3 * 86400))!
        let chats = (1 ... 15).map { "1:\($0 * 100)" }
        let memory = makeMemory(turns: chats.enumerated().map { ($0.element, base.addingTimeInterval(Double($0.offset) * 60)) })
        var retains = 0
        server.reply = { call in
            guard call.path.hasSuffix("/memories") else {
                return (200, ["success": true])
            }
            retains += 1
            return retains == 2 ? (500, ["error": "the VM stopped"]) : (200, ["success": true])
        }
        XCTAssertNotNil(deep.sync(memory: memory, usage: nil, force: true).failureMessage)
        server.reply = { _ in (200, ["success": true]) }
        XCTAssertNil(deep.sync(memory: memory, usage: nil, force: true).failureMessage)
        let requests = server.calls.filter { $0.path.hasSuffix("/memories") }
        let accepted = requests.enumerated().filter { $0.offset != 1 }.flatMap { $0.element.body["items"] as? [[String: Any]] ?? [] }.compactMap { $0["content"] as? String }
        XCTAssertEqual(Set(accepted).count, accepted.count, "a conversation part that went through isn't appended again by the retry")
        XCTAssertEqual(accepted.count, chats.count, "every chat's turn arrives exactly once")
    }

    func testBatchesStoppedByACrashAreRetriedOnce() {
        let server = FakeHindsight()
        server.reply = { call in
            guard call.path.contains("/operations?status=failed") else {
                return (200, ["success": true])
            }
            return (200, ["operations": [
                ["id": "op-crashed", "task_type": "retain", "error_message": "exceeded max recovery attempts (retry_count >= 3)"],
                ["id": "op-batch", "task_type": "batch_retain", "error_message": "exceeded max recovery attempts (retry_count >= 3)"],
                ["id": "op-bad", "task_type": "retain", "error_message": "invalid input"],
            ]])
        }
        let deep = makeDeep(server)
        let memory = UserMemory(url: nil, journal: Journal(url: nil))
        XCTAssertEqual(deep.retryCrashedRetains(), 1)
        XCTAssertEqual(server.calls.filter { $0.path.hasSuffix("/retry") }.map(\.path), ["/v1/default/banks/\(DeepMemory.bank)/operations/op-crashed/retry"])
        XCTAssertTrue(deep.sync(memory: memory, usage: nil, force: false).failureMessage == nil)
        XCTAssertEqual(server.calls.filter { $0.path.hasSuffix("/retry") }.count, 1)
    }

    func testStatusIgnoresRetriedAndParentFailures() {
        let server = FakeHindsight()
        var operations: [[String: Any]] = [
            ["id": "op-crashed", "task_type": "retain", "error_message": "exceeded max recovery attempts (retry_count >= 3)"],
            ["id": "op-batch", "task_type": "batch_retain", "error_message": "exceeded max recovery attempts (retry_count >= 3)"],
        ]
        server.reply = { call in
            if call.path.hasSuffix("/stats") {
                return (200, ["nodes_by_fact_type": ["world": 3], "failed_operations": operations.count])
            }
            if call.path.contains("/operations?status=failed") {
                return (200, ["operations": operations])
            }
            return (200, ["success": true])
        }
        let deep = makeDeep(server)
        let memory = UserMemory(url: nil, journal: Journal(url: nil))
        XCTAssertNil(deep.ensureBank())
        XCTAssertEqual(deep.retryCrashedRetains(), 1)
        let status = deep.status(memory: memory)
        XCTAssertEqual(status.failedOperations, 0)
        XCTAssertNil(status.lastError)
        operations.append(["id": "op-bad", "task_type": "retain", "error_message": "invalid input"])
        let broken = deep.status(memory: memory)
        XCTAssertEqual(broken.failedOperations, 1)
        XCTAssertEqual(broken.lastError, "invalid input")
    }

    func testLongDaysSplitIntoUniqueDocuments() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let turns = (0 ..< 8).map { ConversationTurn(chat: "1:5", user: String(repeating: "word ", count: 600), reply: "ok", date: date.addingTimeInterval(Double($0))) }
        let ids = DeepMemory.conversationItems(turns) { $0 }.compactMap { $0["document_id"] as? String }
        XCTAssertGreaterThan(ids.count, 1)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testFewFreshTurnsWaitForABatch() {
        let server = FakeHindsight()
        let deep = makeDeep(server)
        let memory = makeMemory(turns: [("1:100", Date())])
        _ = deep.sync(memory: memory, usage: nil, force: false)
        XCTAssertTrue(server.calls.filter { $0.path.hasSuffix("/memories") }.isEmpty)
        _ = deep.sync(memory: memory, usage: nil, force: true)
        XCTAssertEqual(server.calls.filter { $0.path.hasSuffix("/memories") }.count, 1)
    }

    func testFactsAreReplacedAndForgottenFactsDeleted() {
        let server = FakeHindsight()
        let deep = makeDeep(server)
        let memory = UserMemory(url: nil, journal: Journal(url: nil))
        guard case let .success(item) = memory.remember("Anna is their sister, lives in Berlin", kind: .person, source: "test") else {
            return XCTFail("remember failed")
        }
        _ = deep.sync(memory: memory, usage: nil, force: false)
        let fact = server.calls.flatMap { $0.body["items"] as? [[String: Any]] ?? [] }.first
        XCTAssertEqual(fact?["document_id"] as? String, "fact-\(item.id)")
        XCTAssertEqual(fact?["update_mode"] as? String, "replace")
        memory.forget(id: item.id)
        _ = deep.sync(memory: memory, usage: nil, force: false)
        XCTAssertEqual(server.calls.last?.method, "DELETE")
        XCTAssertEqual(server.calls.last?.path, "/v1/default/banks/\(DeepMemory.bank)/documents/fact-\(item.id)")
    }

    func testRebuildAfterDataLossResendsEverything() throws {
        let server = FakeHindsight()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("deep-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let old = Date().addingTimeInterval(-86400)
        let memory = makeMemory(turns: (0 ..< 4).map { ("1:100", old.addingTimeInterval(Double($0))) })
        let first = DeepMemory(stateURL: url, journal: Journal(url: nil)) { try server.connect() }
        _ = first.sync(memory: memory, usage: nil, force: false)
        let second = DeepMemory(stateURL: url, journal: Journal(url: nil)) { try server.connect() }
        XCTAssertFalse(second.sync(memory: memory, usage: nil, force: true).didWork)
        server.reply = { call in call.path.hasSuffix("/stats") ? (404, ["detail": "Bank not found"]) : (200, ["success": true]) }
        let third = DeepMemory(stateURL: url, journal: Journal(url: nil)) { try server.connect() }
        let result = third.sync(memory: memory, usage: nil, force: false)
        XCTAssertTrue(result.didWork)
        XCTAssertEqual(server.calls.filter { $0.path.hasSuffix("/memories") }.count, 2)
        XCTAssertEqual(server.calls.filter { $0.method == "PUT" }.count, 2)
    }

    func testContextLinesKeepConfidentDatedFacts() {
        let server = FakeHindsight()
        let deep = makeDeep(server)
        _ = deep.sync(memory: UserMemory(url: nil, journal: Journal(url: nil)), usage: nil, force: false)
        server.reply = { call in
            guard call.path.hasSuffix("/recall") else { return (200, [:]) }
            return (200, ["results": [
                ["text": "The user flies to Berlin on Friday", "type": "world", "occurred_start": "2026-11-06T00:00:00Z", "scores": ["reranker": 0.9]],
                ["text": "Unrelated weak match", "type": "world", "scores": ["reranker": 0.01]]
            ]])
        }
        let lines = deep.contextLines(for: "when is my flight to Berlin?")
        XCTAssertEqual(lines, ["- (2026-11-06) The user flies to Berlin on Friday"])
        XCTAssertEqual(server.calls.last?.body["budget"] as? String, "low")
        deep.setPaused(true)
        XCTAssertEqual(deep.contextLines(for: "when is my flight to Berlin?"), [])
    }

    func testFailingRecallsPauseDeepContextThenAProbeResumesIt() {
        let server = FakeHindsight()
        let deep = makeDeep(server)
        _ = deep.sync(memory: UserMemory(url: nil, journal: Journal(url: nil)), usage: nil, force: false)
        var delay: TimeInterval = 0.2
        var failing = true
        var calls = 0
        let probed = expectation(description: "probe")
        deep.recallRunner = { _ in
            calls += 1
            Thread.sleep(forTimeInterval: delay)
            if calls == 4 {
                probed.fulfill()
            }
            if failing {
                return .failure(HarnessFailure("deep memory didn't answer in time"))
            }
            return .success([DeepFact(text: "The user flies to Berlin", type: "world", date: nil, entities: [], score: 0.9)])
        }
        for _ in 0 ..< DeepMemory.slowRecallsBeforePause {
            _ = deep.contextLines(for: "when is my flight to Berlin?")
        }
        XCTAssertTrue(deep.isRecallPaused)
        delay = 0.05
        failing = false
        let started = Date()
        XCTAssertEqual(deep.contextLines(for: "when is my flight to Berlin?"), [])
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.05, "a paused recall must not make the chat wait")
        wait(for: [probed], timeout: 2)
        let resumed = expectation(description: "resumed")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { resumed.fulfill() }
        wait(for: [resumed], timeout: 1)
        XCTAssertFalse(deep.isRecallPaused)
        XCTAssertEqual(deep.contextLines(for: "when is my flight to Berlin?"), ["- The user flies to Berlin"])
    }

    func testARecallRefusedWhileDeepMemoryStartsIsRetriedAndDoesNotPauseIt() {
        let deep = makeDeep(FakeHindsight())
        _ = deep.sync(memory: UserMemory(url: nil, journal: Journal(url: nil)), usage: nil, force: false)
        deep.startingRetryDelay = 0.02
        deep.startingRetryWindow = 1
        var calls = 0
        deep.recallRunner = { _ in
            calls += 1
            if calls <= 5 {
                return .failure(HarnessFailure("deep memory didn't answer in time"))
            }
            return .success([DeepFact(text: "The user flies to Berlin", type: "world", date: nil, entities: [], score: 0.9)])
        }
        for _ in 0 ..< DeepMemory.slowRecallsBeforePause {
            calls = 0
            XCTAssertEqual(deep.contextLines(for: "when is my flight to Berlin?"), ["- The user flies to Berlin"])
            XCTAssertEqual(calls, 6)
        }
        XCTAssertFalse(deep.isRecallPaused)

        calls = 0
        deep.recallRunner = { _ in
            calls += 1
            return .failure(HarnessFailure("deep memory isn't running"))
        }
        let started = Date()
        XCTAssertEqual(deep.contextLines(for: "when is my flight to Berlin?"), [])
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.1, "retries stop at the window")
        XCTAssertGreaterThan(calls, 1)

        calls = 0
        deep.recallRunner = { _ in
            calls += 1
            Thread.sleep(forTimeInterval: DeepMemory.refusedRecall + 0.05)
            return .failure(HarnessFailure("deep memory didn't answer in time"))
        }
        _ = deep.contextLines(for: "when is my flight to Berlin?")
        XCTAssertEqual(calls, 1, "a recall that failed slowly is not retried")
    }

    func testSlowButWorkingRecallsKeepRunning() {
        let deep = makeDeep(FakeHindsight())
        _ = deep.sync(memory: UserMemory(url: nil, journal: Journal(url: nil)), usage: nil, force: false)
        for _ in 0 ..< max(DeepMemory.slowRecallsBeforePause, DeepMemory.recentRecallCount) {
            deep.noteRecall(DeepMemory.contextTimeout + 4, succeeded: true)
        }
        XCTAssertFalse(deep.isRecallPaused)
        XCTAssertEqual(deep.contextWait, 0, "messages stop waiting when recall is always slower than the window")
        deep.noteRecall(0.4, succeeded: true)
        XCTAssertEqual(deep.contextWait, 0, "one quick recall among slow ones doesn't bring back the wait")
        deep.noteRecall(0.4, succeeded: true)
        deep.noteRecall(0.5, succeeded: true)
        XCTAssertEqual(deep.contextWait, DeepMemory.contextTimeout, "when most recent recalls fit the window, messages wait for it again")
    }

    func testTheAgentsOwnRecallsDontDecideWhetherMessagesWait() {
        let deep = makeDeep(FakeHindsight())
        deep.noteRecall(4.5, succeeded: true)
        XCTAssertEqual(deep.contextWait, 0, "one slow message recall is enough to stop waiting")
        for _ in 0 ..< DeepMemory.recentRecallCount {
            deep.noteRecall(0.9, succeeded: true, timed: false)
        }
        XCTAssertEqual(deep.contextWait, 0, "quick recalls of the recall tool use short queries and don't bring the wait back")
    }

    func testHowFastDeepMemoryAnswersIsRememberedAcrossRestarts() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("deep-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("deep-memory.json")
        let first = DeepMemory(stateURL: url, journal: Journal(url: nil), connect: { throw HarnessFailure("no vm") })
        XCTAssertEqual(first.contextWait, DeepMemory.contextTimeout, "with nothing known yet, messages wait")
        for seconds in [4.2, 5.0, 3.9] {
            first.noteRecall(seconds, succeeded: true)
        }
        XCTAssertEqual(first.contextWait, 0)
        let restarted = DeepMemory(stateURL: url, journal: Journal(url: nil), connect: { throw HarnessFailure("no vm") })
        XCTAssertEqual(restarted.contextWait, 0, "after a restart the first messages don't wait 1.5 s each to learn it again")
    }

    func testARecallThatMissesTheWindowJoinsTheNextMessageInThatChat() {
        let memory = UserMemory(url: nil, journal: Journal(url: nil))
        let gate = DispatchSemaphore(value: 0)
        let late: (String) -> [String] = { _ in
            gate.wait()
            return ["- The user flies to Berlin on Friday"]
        }
        let started = Date()
        XCTAssertNil(memory.context(for: "when is my flight to Berlin?", chat: "1:1", includeMemories: true, deep: late))
        XCTAssertLessThan(Date().timeIntervalSince(started), DeepMemory.contextTimeout + 0.5)
        gate.signal()
        let stored = expectation(description: "stored")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { stored.fulfill() }
        wait(for: [stored], timeout: 1)
        let fast: (String) -> [String] = { _ in ["- The user flies to Berlin on Friday", "- The hotel is near Alexanderplatz"] }
        XCTAssertNil(memory.context(for: "and which terminal does it leave from?", chat: "2:2", includeMemories: true, deep: { _ in [] }))
        let next = memory.context(for: "and which terminal does it leave from?", chat: "1:1", includeMemories: true, deep: fast)
        XCTAssertEqual(next?.components(separatedBy: "flies to Berlin").count, 2, "carried lines are not repeated")
        XCTAssertTrue(next?.contains("Alexanderplatz") == true)
        XCTAssertNil(memory.context(for: "thanks, anything else for the trip?", chat: "1:1", includeMemories: true, deep: { _ in [] }), "a late recall is used once")
    }

    func testMemoryContextFallsBackToKeywordsWithoutAnEmbedder() {
        let memory = UserMemory(url: nil, journal: Journal(url: nil))
        _ = memory.remember("The user's daughter Anna studies piano at the conservatory", kind: .person, source: "test")
        _ = memory.remember("Prefers short answers", kind: .preference, source: "test")
        let context = memory.context(for: "what is Anna studying at the conservatory now?", chat: "1:1", includeMemories: true)
        XCTAssertNotNil(context)
        XCTAssertTrue(context?.contains("Anna studies piano") == true)
        XCTAssertFalse(context?.contains("short answers") == true)
        XCTAssertNil(memory.context(for: "what is Anna studying at the conservatory now?", chat: "1:1", includeMemories: false))
    }

    func testRecordedTurnsDropHarnessNotes() {
        XCTAssertEqual(UserMemory.withoutHarnessNotes(PendingRequests.resumedNote + "\n\nWhat's the weather?"), "What's the weather?")
        XCTAssertEqual(UserMemory.withoutHarnessNotes("[The user is asking about a specific message: hi]\nTranslate it"), "Translate it")
        XCTAssertEqual(UserMemory.withoutHarnessNotes("[link] is broken"), "[link] is broken")
        XCTAssertEqual(UserMemory.withoutHarnessNotes("[Agent Harness: memory review]"), "")
        let memory = UserMemory(url: nil, journal: Journal(url: nil))
        memory.record(chat: "1:1", user: PendingRequests.resumedNote + "\n\nBook a table for two", reply: "Done")
        XCTAssertEqual(memory.turns.last?.user, "Book a table for two")
    }

    func testConnectionErrorsClearWhenDeepMemoryAnswers() {
        XCTAssertTrue(DeepMemory.isConnectionError("deep memory isn't running"))
        XCTAssertFalse(DeepMemory.isConnectionError("retain failed: invalid JSON from the model"))
    }

    func testMemoryContextMergesDeepLinesAndDropsSlowOnes() {
        let memory = UserMemory(url: nil, journal: Journal(url: nil))
        let merged = memory.context(for: "when is my flight to Berlin?", chat: "1:1", includeMemories: true) { _ in ["- deep fact"] }
        XCTAssertEqual(merged, "[Possibly related, from the memory on the user's Mac; ignore what doesn't fit:\n- deep fact\n]")
        let started = Date()
        let slow = memory.context(for: "when is my flight to Berlin?", chat: "1:1", includeMemories: true) { _ in
            Thread.sleep(forTimeInterval: 3)
            return ["- too late"]
        }
        XCTAssertNil(slow)
        XCTAssertLessThan(Date().timeIntervalSince(started), DeepMemory.contextTimeout + 0.5)
        XCTAssertNil(memory.context(for: "short", chat: "1:1", includeMemories: true) { _ in ["- x"] })
    }

    func testRecallToolAddsLearnedFacts() {
        let server = FakeHindsight()
        let deep = makeDeep(server)
        let memory = UserMemory(url: nil, journal: Journal(url: nil))
        _ = deep.sync(memory: memory, usage: nil, force: false)
        server.reply = { call in
            call.path.hasSuffix("/recall") ? (200, ["results": [["text": "Usually calls mom on Sundays", "type": "observation", "entities": ["mom"]]]]) : (200, [:])
        }
        let handler = MemoryToolHandler(memory: memory, deep: deep) { .success(0) }
        let reply = handler.call("recall", body: Data(#"{"query":"mom"}"#.utf8))
        let learned = (reply.body["result"] as? [String: Any])?["learned"] as? [[String: Any]]
        XCTAssertEqual(learned?.first?["text"] as? String, "Usually calls mom on Sundays")
        XCTAssertEqual(learned?.first?["about"] as? [String], ["mom"])
    }

    func testRecallToolExplainsASlowDeepMemoryAndSkipsItWhilePaused() {
        let server = FakeHindsight()
        let deep = makeDeep(server)
        let memory = UserMemory(url: nil, journal: Journal(url: nil))
        _ = deep.sync(memory: memory, usage: nil, force: false)
        server.reply = { call in
            if call.path.hasSuffix("/recall") {
                return (504, ["detail": "slow"])
            }
            if call.path.contains("/operations") {
                return (200, ["operations": [["id": "a"], ["id": "b"]]])
            }
            return (200, [:])
        }
        let handler = MemoryToolHandler(memory: memory, deep: deep) { .success(0) }
        let first = handler.call("recall", body: Data(#"{"query":"mom"}"#.utf8)).body["result"] as? [String: Any]
        XCTAssertNotNil(first?["learned_error"])
        XCTAssertEqual(first?["learned_status"] as? String, "deep memory is still learning 2 queued items from chats, which slows recall until it catches up")
        XCTAssertNotNil(first?["search_note"])
        for _ in 1 ..< DeepMemory.slowRecallsBeforePause {
            _ = handler.call("recall", body: Data(#"{"query":"mom"}"#.utf8))
        }
        XCTAssertTrue(deep.isRecallPaused)
        let recalls = server.calls.filter { $0.path.hasSuffix("/recall") }.count
        let paused = handler.call("recall", body: Data(#"{"query":"mom"}"#.utf8)).body["result"] as? [String: Any]
        XCTAssertTrue((paused?["learned_error"] as? String)?.hasPrefix("deep memory is paused") == true)
        XCTAssertEqual(server.calls.filter { $0.path.hasSuffix("/recall") }.count, recalls, "a paused deep memory isn't asked again")
    }

    func testReflectToolNeedsDeepMemory() {
        let memory = UserMemory(url: nil, journal: Journal(url: nil))
        let handler = MemoryToolHandler(memory: memory) { .success(0) }
        let reply = handler.call("reflect_memory", body: Data(#"{"question":"what do I do on Mondays?"}"#.utf8))
        XCTAssertTrue((reply.body["error"] as? String)?.contains("deep memory is off") == true)
    }

    func testMemoryPluginIsADefaultAndPinned() {
        XCTAssertEqual(HarnessPlugins.defaults, [HarnessPlugins.toolboxId, HarnessPlugins.memoryId])
        let plugin = HarnessPlugins.plugin(id: HarnessPlugins.memoryId)
        XCTAssertNotNil(plugin)
        XCTAssertTrue(plugin?.installScript.contains("hindsight-api-slim[local-onnx]==") == true)
        let installCommands = plugin?.installScript.split(separator: "\n").filter { $0.contains("pip install") && $0.contains("/opt/harness-hindsight") } ?? []
        XCTAssertEqual(installCommands.count, 2)
        for command in installCommands {
            XCTAssertTrue(command.contains("'httpx2==2.16.2'"))
        }
        XCTAssertTrue(plugin?.installScript.contains("HINDSIGHT_API_MCP_ENABLED=false") == true)
        XCTAssertTrue(plugin?.installScript.contains("HINDSIGHT_API_HOST=127.0.0.1") == true)
        XCTAssertTrue(plugin?.installScript.contains("HINDSIGHT_API_LLM_MODEL=\(AgentLane.fast.route)") == true)
        XCTAssertFalse(plugin?.installScript.contains("\\$") == true)
    }
}

final class UsageLogTests: XCTestCase {
    private var clock = Date()
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func makeLog() -> UsageLog {
        return UsageLog(url: nil, journal: Journal(url: nil), calendar: calendar, now: { [unowned self] in self.clock })
    }

    func testDisabledLogKeepsNothing() {
        let log = makeLog()
        XCTAssertEqual(log.record([UsageEvent(kind: .chat, name: "Work", date: clock)]), 0)
        XCTAssertEqual(log.count, 0)
    }

    func testDigestSummarisesCompletedDays() {
        clock = ISO8601DateFormatter().date(from: "2026-10-29T20:00:00Z")!
        let log = makeLog()
        log.setEnabled(true)
        let day = ISO8601DateFormatter().date(from: "2026-10-28T09:00:00Z")!
        let events = [
            UsageEvent(kind: .chat, name: "Work Group", type: "group", date: day),
            UsageEvent(kind: .chat, name: "Work Group", type: "group", date: day.addingTimeInterval(30)),
            UsageEvent(kind: .chat, name: "Work Group", type: "group", date: day.addingTimeInterval(3600)),
            UsageEvent(kind: .chat, name: "Mom", type: "private", date: day.addingTimeInterval(11 * 3600)),
            UsageEvent(kind: .feature, name: "Calls", date: day.addingTimeInterval(11 * 3600 + 300)),
            UsageEvent(kind: .chat, name: "Today", date: clock.addingTimeInterval(-60))
        ]
        XCTAssertEqual(log.record(events), 5)
        let digests = log.digests(after: nil)
        XCTAssertEqual(digests.map(\.day), ["2026-10-28"])
        let text = digests[0].digest
        XCTAssertTrue(text.contains("Wednesday 2026-10-28"))
        XCTAssertTrue(text.contains("Work Group (group) at 09:00, 10:00"))
        XCTAssertTrue(text.contains("Mom (private) at 20:00"))
        XCTAssertTrue(text.contains("Features used: Calls at 20:05"))
        XCTAssertFalse(text.contains("Today"))
        XCTAssertEqual(log.digests(after: "2026-10-28").count, 0)
        log.setEnabled(false)
        XCTAssertEqual(log.count, 0)
    }

    func testDeepSyncSendsUsageDigestsOnce() {
        clock = Date()
        let log = makeLog()
        log.setEnabled(true)
        log.record([UsageEvent(kind: .chat, name: "Work Group", type: "group", date: clock.addingTimeInterval(-86400))])
        let server = FakeHindsight()
        let deep = DeepMemory(stateURL: nil, journal: Journal(url: nil)) { try server.connect() }
        _ = deep.sync(memory: UserMemory(url: nil, journal: Journal(url: nil)), usage: log, force: false)
        let usage = server.calls.flatMap { $0.body["items"] as? [[String: Any]] ?? [] }.filter { ($0["tags"] as? [String]) == ["usage"] }
        XCTAssertEqual(usage.count, 1)
        XCTAssertTrue((usage.first?["content"] as? String)?.contains("Work Group") == true)
        _ = deep.sync(memory: UserMemory(url: nil, journal: Journal(url: nil)), usage: log, force: false)
        XCTAssertEqual(server.calls.flatMap { $0.body["items"] as? [[String: Any]] ?? [] }.filter { ($0["tags"] as? [String]) == ["usage"] }.count, 1)
    }
}
