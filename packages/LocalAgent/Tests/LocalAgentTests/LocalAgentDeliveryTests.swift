import XCTest
import Security
@testable import LocalAgent

func readMockHTTPRequest(from fd: Int32) -> String {
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 65536)
    let separator = Data("\r\n\r\n".utf8)
    var expectedLength: Int?
    while true {
        var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let ready = poll(&descriptor, 1, 2000)
        if ready < 0 && errno == EINTR {
            continue
        }
        guard ready > 0 else {
            break
        }
        let count = read(fd, &buffer, buffer.count)
        if count < 0 && errno == EINTR {
            continue
        }
        guard count > 0 else {
            break
        }
        data.append(buffer, count: count)
        if expectedLength == nil, let range = data.range(of: separator) {
            let headerText = String(decoding: data[data.startIndex..<range.lowerBound], as: UTF8.self)
            var contentLength = 0
            for line in headerText.split(separator: "\r\n") {
                let parts = line.split(separator: ":", maxSplits: 1)
                if parts.count == 2 && parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length",
                   let parsed = Int(parts[1].trimmingCharacters(in: .whitespaces)) {
                    contentLength = max(0, parsed)
                    break
                }
            }
            expectedLength = range.upperBound + contentLength
        }
        if let expectedLength, data.count >= expectedLength {
            break
        }
    }
    return String(decoding: data, as: UTF8.self)
}

private final class ScriptedAgentServer {
    enum Step {
        case close
        case drop
        case answer(Int, String)
        case stream(String)
    }

    let path: String
    var onRequest: ((Int) -> Void)?
    private let server: Int32
    private let lock = NSLock()
    private var stopped = false
    private var accepted = 0
    private var received: [String] = []
    private let finished = DispatchSemaphore(value: 0)
    private var serving = false

    init(_ name: String) {
        path = NSTemporaryDirectory() + "la-\(name)-\(getpid()).sock"
        unlink(path)
        server = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        XCTAssertEqual(bound, 0)
    }

    var connections: Int {
        lock.lock()
        defer { lock.unlock() }
        return accepted
    }

    var requests: [String] {
        lock.lock()
        defer { lock.unlock() }
        return received
    }

    func listenWithoutAccepting() {
        XCTAssertEqual(Darwin.listen(server, 4), 0)
    }

    func serve(_ steps: [Step]) {
        XCTAssertEqual(Darwin.listen(server, 8), 0)
        lock.lock()
        serving = true
        lock.unlock()
        Thread.detachNewThread { [self] in
            var index = 0
            while true {
                lock.lock()
                let isStopped = stopped
                lock.unlock()
                if isStopped {
                    break
                }
                var descriptor = pollfd(fd: server, events: Int16(POLLIN), revents: 0)
                guard poll(&descriptor, 1, 20) > 0 else {
                    continue
                }
                let fd = accept(server, nil, nil)
                guard fd >= 0 else {
                    continue
                }
                var on: Int32 = 1
                setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                let step = index < steps.count ? steps[index] : .answer(200, "{}")
                index += 1
                lock.lock()
                accepted += 1
                lock.unlock()
                if case .close = step {
                    close(fd)
                    continue
                }
                let request = readMockHTTPRequest(from: fd)
                lock.lock()
                received.append(request)
                lock.unlock()
                onRequest?(index)
                let reply: String
                switch step {
                case let .answer(status, body):
                    reply = "HTTP/1.1 \(status) X\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                case let .stream(body):
                    reply = "HTTP/1.1 200 OK\r\nContent-Type: application/x-ndjson\r\nConnection: close\r\n\r\n\(body)"
                case .close, .drop:
                    reply = ""
                }
                _ = reply.withCString { write(fd, $0, strlen($0)) }
                close(fd)
            }
            finished.signal()
        }
    }

    func stop() {
        lock.lock()
        stopped = true
        let wasServing = serving
        lock.unlock()
        if wasServing {
            _ = finished.wait(timeout: .now() + 2)
        }
        close(server)
        unlink(path)
    }
}

final class LocalAgentResultDeliveryTests: LocalAgentTestCase {
    func testLockInterruptsWaitingForTheAgentResponse() {
        let server = ScriptedAgentServer("passcode-wait")
        let releaseResponse = DispatchSemaphore(value: 0)
        defer {
            releaseResponse.signal()
            server.stop()
        }
        let gate = LocalAgentPasscodeGate(locked: false)
        let access = LocalAgentOperationAccess(gates: [gate])
        server.onRequest = { _ in
            gate.setLocked(true)
            gate.setLocked(false)
            _ = releaseResponse.wait(timeout: .now() + 3)
        }
        server.serve([.answer(200, "{}")])
        let began = Date()
        let result = access.perform {
            LocalAgentClient(socketPath: server.path, requirement: nil).send(chat: 1, text: "request")
        }
        XCTAssertThrowsError(try result.get()) { error in
            XCTAssertEqual(error as? LocalAgentError, .agent(LocalAgentActionError.passcodeLocked.text))
        }
        XCTAssertLessThan(Date().timeIntervalSince(began), 1)
    }

    func testLockWhileTheAnswerIsPendingSendsExactlyOneCompletion() {
        let server = ScriptedAgentServer("passcode-answer")
        defer { server.stop() }
        let gate = LocalAgentPasscodeGate(locked: false)
        let access = LocalAgentOperationAccess(gates: [gate])
        server.onRequest = { index in
            if index == 1 {
                gate.setLocked(true)
                gate.setLocked(false)
            }
        }
        server.serve([.answer(200, "{}"), .answer(200, "{}")])
        let result = LocalAgentClient(socketPath: server.path, requirement: nil).completeAction(id: "locked", result: .success(["private": "sensitive-payload"]), isAuthorized: { access.isValid })
        XCTAssertNoThrow(try result.get())
        XCTAssertEqual(server.requests.count, 1)
        XCTAssertTrue(server.requests.first?.contains("sensitive-payload") == true)
    }

    func testLockDuringResponsePreventsRetryingSensitivePayload() {
        let server = ScriptedAgentServer("passcode-retry")
        defer { server.stop() }
        let gate = LocalAgentPasscodeGate(locked: false)
        let access = LocalAgentOperationAccess(gates: [gate])
        server.onRequest = { index in
            if index == 1 {
                gate.setLocked(true)
                gate.setLocked(false)
            }
        }
        server.serve([.drop, .answer(200, "{}")])
        let result = LocalAgentClient(socketPath: server.path, requirement: nil).completeAction(id: "locked", result: .success(["private": "sensitive-payload"]), isAuthorized: { access.isValid })
        XCTAssertNoThrow(try result.get())
        XCTAssertEqual(server.requests.count, 2)
        XCTAssertTrue(server.requests.first?.contains("sensitive-payload") == true)
        XCTAssertFalse(server.requests.last?.contains("sensitive-payload") == true)
        XCTAssertTrue(server.requests.last?.contains("Telegram is locked") == true)
    }

    func testLockWhileWritingReportsTheLockNotATransportError() {
        let server = ScriptedAgentServer("passcode-write")
        defer { server.stop() }
        server.listenWithoutAccepting()
        let gate = LocalAgentPasscodeGate(locked: false)
        let access = LocalAgentOperationAccess(gates: [gate])
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
            gate.setLocked(true)
        }
        let large = String(repeating: "a", count: 8 * 1024 * 1024)
        let result = access.perform {
            LocalAgentClient(socketPath: server.path, requirement: nil).transmit(method: "POST", path: "/v1/transcribe", json: ["audio": large], timeout: 1, isAuthorized: nil, onStream: nil, onSent: nil)
        }
        guard case let .failure(error) = result else {
            return XCTFail("nothing reads the request")
        }
        XCTAssertTrue(error.isPasscodeLocked, "\(error)")
    }

    func testRevokedRequestDoesNotOpenTransportConnection() {
        let server = ScriptedAgentServer("passcode-before-send")
        defer { server.stop() }
        server.serve([.answer(200, "{}")])
        let gate = LocalAgentPasscodeGate(locked: false)
        let access = LocalAgentOperationAccess(gates: [gate])
        gate.setLocked(true)
        gate.setLocked(false)
        let result = access.perform {
            LocalAgentClient(socketPath: server.path, requirement: nil).send(chat: 1, text: "sensitive-payload")
        }
        XCTAssertThrowsError(try result.get()) { error in
            XCTAssertEqual(error as? LocalAgentError, .agent(LocalAgentActionError.passcodeLocked.text))
        }
        XCTAssertEqual(server.connections, 0)
        XCTAssertTrue(server.requests.isEmpty)
    }

    func testAResultRefusedOnTheFirstConnectionIsSentAgainAndDeliveredOnce() {
        let server = ScriptedAgentServer("refused")
        defer { server.stop() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.03) {
            server.serve([.answer(200, "{}")])
        }
        let result = LocalAgentClient(socketPath: server.path, requirement: nil).completeAction(id: "a1", result: .success(["sent": true]))
        XCTAssertNoThrow(try result.get())
        XCTAssertEqual(server.requests.count, 1)
        XCTAssertTrue(server.requests.first?.hasPrefix("POST /v1/actions/result ") ?? false)
        XCTAssertTrue(server.requests.first?.contains("\"id\":\"a1\"") ?? false)
    }

    func testAResultWhoseConnectionClosesWithoutAnAnswerIsSentAgain() {
        let server = ScriptedAgentServer("closed")
        defer { server.stop() }
        server.serve([.close, .answer(200, "{}")])
        let result = LocalAgentClient(socketPath: server.path, requirement: nil).completeAction(id: "a2", result: .failure(.failed("no")))
        XCTAssertNoThrow(try result.get())
        XCTAssertEqual(server.connections, 2)
        XCTAssertEqual(server.requests.count, 1)
        XCTAssertTrue(server.requests.first?.contains("\"id\":\"a2\"") ?? false)
    }

    func testAnHTTPErrorAnswerToAResultIsNotRetried() {
        for status in [404, 500] {
            let server = ScriptedAgentServer("http-\(status)")
            defer { server.stop() }
            server.serve([.answer(status, "{\"error\":\"unknown action\"}")])
            _ = LocalAgentClient(socketPath: server.path, requirement: nil).completeAction(id: "a3", result: .success(["sent": true]))
            XCTAssertEqual(server.connections, 1, "HTTP \(status) is an answer, the result is not posted again")
        }
    }

    func testAResultThatNeverGetsThroughGivesUpAfterThreeTries() {
        let server = ScriptedAgentServer("never")
        defer { server.stop() }
        let started = Date()
        let result = LocalAgentClient(socketPath: server.path, requirement: nil).completeAction(id: "a4", result: .success(["sent": true]))
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertThrowsError(try result.get()) { error in
            XCTAssertEqual(error as? LocalAgentError, .unavailable)
        }
        XCTAssertGreaterThanOrEqual(elapsed, LocalAgentClient.resultRetryPauses.reduce(0, +) - 0.01)
        XCTAssertLessThan(elapsed, 3)
        XCTAssertEqual(LocalAgentClient.resultRetryPauses, [0.1, 0.3])
        XCTAssertEqual(LocalAgentClient.resultTimeout, 15)
    }

    func testOnlyTransportFailuresCountAsUndelivered() {
        XCTAssertTrue(LocalAgentClient.isTransportFailure(.unavailable))
        XCTAssertTrue(LocalAgentClient.isTransportFailure(.transport("timed out")))
        XCTAssertFalse(LocalAgentClient.isTransportFailure(.agent("HTTP 404")))
        XCTAssertFalse(LocalAgentClient.isTransportFailure(.stopped))
    }

    func testARequestToAPeerThatStopsReadingGivesUpInsteadOfBlockingForever() {
        let server = ScriptedAgentServer("stalled")
        server.listenWithoutAccepting()
        let finished = expectation(description: "the request returned")
        var result: Result<(Int, [String: Any]), LocalAgentError>?
        let client = LocalAgentClient(socketPath: server.path, requirement: nil)
        DispatchQueue.global().async {
            let outcome = client.request(method: "POST", path: "/v1/message", json: ["blob": String(repeating: "x", count: 4_000_000)], timeout: 1)
            DispatchQueue.main.async {
                result = outcome
                finished.fulfill()
            }
        }
        let waited = XCTWaiter().wait(for: [finished], timeout: 6)
        server.stop()
        XCTAssertEqual(waited, .completed, "a write to a peer that never reads has to time out")
        if case let .failure(error)? = result {
            XCTAssertEqual(error, .transport("write failed"))
        } else if waited == .completed {
            XCTFail("the stalled request did not fail")
        }
    }
}

final class LocalAgentReattachTests: LocalAgentTestCase {
    private func stream(deltas: @escaping (String) -> Void) -> LocalAgentTurnStream {
        return LocalAgentTurnStream(sink: nil, onTranscript: { _ in }, onProgress: { _ in }, onDelta: deltas)
    }

    func testALongTurnSurvivesMoreThanThreeDropsWhenEveryReattachBringsSomething() {
        let server = ScriptedAgentServer("long-turn")
        defer { server.stop() }
        let drops = ["b", "c", "d", "e", "f"].map { ScriptedAgentServer.Step.stream("{\"delta\":\"\($0)\"}\n") }
        server.serve(drops + [.stream("{\"delta\":\"g\"}\n{\"reply\":\"abcdefg\"}\n")])
        var deltas: [String] = []
        let stream = stream { deltas.append($0) }
        stream.feed(Data("{\"turn\":\"t-1\"}\n{\"delta\":\"a\"}\n".utf8))
        var pauses: [TimeInterval] = []
        let result = LocalAgentClient(socketPath: server.path, requirement: nil).follow(.success((200, [:])), stream: stream, onTranscript: { _ in }, sleep: { pauses.append($0) })
        XCTAssertEqual(result, .success("abcdefg"))
        XCTAssertEqual(deltas, ["a", "b", "c", "d", "e", "f", "g"])
        XCTAssertEqual(server.connections, 6)
        XCTAssertEqual(pauses, Array(repeating: 0.5, count: 6), "a reattach that delivered something starts the count over")
    }

    func testThreeReattachesInARowThatBringNothingStillGiveUp() {
        let server = ScriptedAgentServer("stuck-turn")
        defer { server.stop() }
        server.serve(Array(repeating: .stream("{\"turn\":\"t-1\",\"state\":\"running\"}\n"), count: 8))
        let stream = stream { _ in }
        stream.feed(Data("{\"turn\":\"t-1\"}\n".utf8))
        var pauses: [TimeInterval] = []
        let result = LocalAgentClient(socketPath: server.path, requirement: nil).follow(.success((200, [:])), stream: stream, onTranscript: { _ in }, sleep: { pauses.append($0) })
        XCTAssertEqual(result, .failure(.agent("HTTP 200")))
        XCTAssertEqual(server.connections, 3)
        XCTAssertEqual(pauses, [0.5, 1.5, 3])
    }

    func testAHalfReceivedLineIsNotGluedToTheReattachedStream() {
        let server = ScriptedAgentServer("half-line")
        defer { server.stop() }
        server.serve([.stream("{\"delta\":\"lo\"}\n{\"reply\":\"Hello\"}\n")])
        var deltas: [String] = []
        let stream = stream { deltas.append($0) }
        stream.feed(Data("{\"turn\":\"t-1\"}\n{\"delta\":\"Hel\"}\n{\"del".utf8))
        let result = LocalAgentClient(socketPath: server.path, requirement: nil).follow(.success((200, [:])), stream: stream, onTranscript: { _ in }, sleep: { _ in })
        XCTAssertEqual(result, .success("Hello"))
        XCTAssertEqual(deltas, ["Hel", "lo"], "the first event after a reattach is not lost to the old partial line")
        XCTAssertTrue(server.requests.first?.contains("\"after_text\":3") ?? false)
    }
}

final class LocalAgentScopeCacheTests: LocalAgentTestCase {
    func testTheFolderScopeCacheDropsExpiredEntriesWhenANewOneIsStored() {
        var cache = LocalAgentScopeCache()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        cache.insert(["1"], for: LocalAgentScopeCache.Key(account: "10", folders: [1]), now: start)
        cache.insert(["2"], for: LocalAgentScopeCache.Key(account: "10", folders: [2]), now: start.addingTimeInterval(20))
        XCTAssertEqual(cache.count, 2)
        cache.insert(["3"], for: LocalAgentScopeCache.Key(account: "10", folders: [3]), now: start.addingTimeInterval(31))
        XCTAssertEqual(cache.count, 2, "the entry older than 30 s is gone")
        XCTAssertNil(cache.chats(for: LocalAgentScopeCache.Key(account: "10", folders: [1]), now: start.addingTimeInterval(31)))
        XCTAssertEqual(cache.chats(for: LocalAgentScopeCache.Key(account: "10", folders: [2]), now: start.addingTimeInterval(31)), ["2"])
    }

    func testAFolderScopeIsFreshForThirtySecondsAndNotAfterAClockJumpBack() {
        var cache = LocalAgentScopeCache()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let key = LocalAgentScopeCache.Key(account: "10", folders: [1, 2])
        cache.insert(["1"], for: key, now: start)
        XCTAssertEqual(cache.chats(for: key, now: start.addingTimeInterval(29)), ["1"])
        XCTAssertNil(cache.chats(for: key, now: start.addingTimeInterval(30)))
        XCTAssertNil(cache.chats(for: key, now: start.addingTimeInterval(-3600)))
    }

    func testTwoAccountsNeverShareAFolderScopeAndFolderOrderDoesNotMatter() {
        var cache = LocalAgentScopeCache()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        cache.insert(["mine"], for: LocalAgentScopeCache.Key(account: "10", folders: [2, 1]), now: now)
        XCTAssertNil(cache.chats(for: LocalAgentScopeCache.Key(account: "11", folders: [1, 2]), now: now))
        XCTAssertEqual(cache.chats(for: LocalAgentScopeCache.Key(account: "10", folders: [1, 2]), now: now), ["mine"])
    }

    func testAnAccountThatTakesTheSlotOfAnotherGetsItsOwnFolderChats() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("scope-access-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = AIAgentAccessStore(url: url)
        store.set(AIAgentAccess(folders: [9]), for: AIAgentAccess.key(agent: 4))
        let service = LocalAgentActionService(accessStore: store)
        let first = FakeEnvironment()
        let second = FakeEnvironment()
        second.chats.reverse()
        XCTAssertNotEqual(first.chats.first?.id, second.chats.first?.id)

        service.attach(background: first, account: "10", permissions: { LocalAgentPermissions() })
        var dispatcher = try? service.dispatcher(forChat: "10-1").get()
        XCTAssertEqual(dispatcher.flatMap { service.policy(nil, agent: 4, dispatcher: $0)?.allowedChats }, first.chats.first.map { [$0.id] })
        XCTAssertEqual(dispatcher.flatMap { service.policy(nil, agent: 4, dispatcher: $0)?.allowedChats }, first.chats.first.map { [$0.id] })
        XCTAssertEqual(first.calls.filter { $0 == "folder chats 9" }.count, 1, "the second lookup comes from the cache")

        dispatcher = nil
        service.detach(background: "10")
        service.attach(background: second, account: "11", permissions: { LocalAgentPermissions() })
        dispatcher = try? service.dispatcher(forChat: "11-1").get()
        XCTAssertEqual(dispatcher.flatMap { service.policy(nil, agent: 4, dispatcher: $0)?.allowedChats }, second.chats.first.map { [$0.id] })
        XCTAssertEqual(second.calls.filter { $0 == "folder chats 9" }.count, 1)
    }

    func testADispatcherTheServiceDoesNotKnowIsNeverCached() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("scope-access-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = AIAgentAccessStore(url: url)
        store.set(AIAgentAccess(folders: [9]), for: AIAgentAccess.key(agent: 4))
        let service = LocalAgentActionService(accessStore: store)
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        _ = service.policy(nil, agent: 4, dispatcher: dispatcher)
        _ = service.policy(nil, agent: 4, dispatcher: dispatcher)
        XCTAssertEqual(environment.calls.filter { $0 == "folder chats 9" }.count, 2)
    }
}

final class LocalAgentReconnectBackoffTests: LocalAgentTestCase {
    func testReconnectPausesDoubleFromAFifthOfASecondUpToTwoSeconds() {
        var backoff = LocalAgentReconnectBackoff()
        let pauses = (0 ..< 7).map { _ in backoff.failed() }
        XCTAssertEqual(pauses, [0.2, 0.4, 0.8, 1.6, 2, 2, 2])
    }

    func testASuccessfulPollStartsTheReconnectPausesOver() {
        var backoff = LocalAgentReconnectBackoff()
        _ = backoff.failed()
        _ = backoff.failed()
        _ = backoff.failed()
        backoff.succeeded()
        XCTAssertEqual(backoff.failed(), 0.2)
        XCTAssertEqual(backoff.failed(), 0.4)
    }
}
