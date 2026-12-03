import XCTest
@testable import LocalAgent

final class LocalAgentTelegramBotTests: LocalAgentTestCase {
    private func decode(_ json: String) -> LocalAgentTelegramBot {
        let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
        return LocalAgentTelegramBot(object)
    }

    func testDecodesFullContract() {
        let bot = decode("{\"username\":\"DictatorRemoteBot\",\"user_id\":7012345678,\"inline\":true,\"paired\":true}")
        XCTAssertEqual(bot, LocalAgentTelegramBot(username: "DictatorRemoteBot", userId: 7012345678, inline: true, paired: true))
        XCTAssertEqual(bot.suggestedUsername, "DictatorRemoteBot")
        XCTAssertEqual(bot.key, "dictatorremotebot#7012345678")
    }

    func testMissingFieldsDecodeToNothing() {
        let bot = decode("{}")
        XCTAssertNil(bot.username)
        XCTAssertNil(bot.userId)
        XCTAssertFalse(bot.inline)
        XCTAssertFalse(bot.paired)
        XCTAssertNil(bot.suggestedUsername)
    }

    func testNullAndWrongTypesAreTolerated() {
        let bot = decode("{\"username\":null,\"user_id\":null,\"inline\":null,\"paired\":\"yes\",\"extra\":[1,2]}")
        XCTAssertNil(bot.username)
        XCTAssertNil(bot.userId)
        XCTAssertFalse(bot.inline)
        XCTAssertTrue(bot.paired)
        XCTAssertNil(decode("{\"username\":42}").username)
    }

    func testUsernameIsNormalized() {
        XCTAssertEqual(decode("{\"username\":\"@my_bot\"}").username, "my_bot")
        XCTAssertEqual(decode("{\"username\":\"  my_bot \\n\"}").username, "my_bot")
        XCTAssertNil(decode("{\"username\":\"\"}").username)
        XCTAssertNil(decode("{\"username\":\"@\"}").username)
        XCTAssertNil(decode("{\"username\":\"my bot\"}").username)
        XCTAssertNil(decode("{\"username\":\"bot/../x\"}").username)
        XCTAssertNil(decode("{\"username\":\"бот\"}").username)
        XCTAssertNil(decode("{\"username\":\"\(String(repeating: "a", count: 65))\"}").username)
        XCTAssertEqual(decode("{\"username\":\"\(String(repeating: "a", count: 64))\"}").username?.count, 64)
    }

    func testUserIdAcceptsNumbersAndStringsOnly() {
        XCTAssertEqual(decode("{\"user_id\":\"7012345678\"}").userId, 7012345678)
        XCTAssertNil(decode("{\"user_id\":true}").userId)
        XCTAssertNil(decode("{\"user_id\":1.5}").userId)
        XCTAssertNil(decode("{\"user_id\":0}").userId)
        XCTAssertNil(decode("{\"user_id\":-5}").userId)
        XCTAssertNil(decode("{\"user_id\":\"abc\"}").userId)
    }

    func testFlagsAcceptNumbers() {
        let bot = decode("{\"username\":\"x_bot\",\"inline\":1,\"paired\":1}")
        XCTAssertTrue(bot.inline)
        XCTAssertTrue(bot.paired)
        XCTAssertFalse(decode("{\"inline\":0}").inline)
        XCTAssertFalse(decode("{\"inline\":false}").inline)
    }

    func testSuggestionNeedsPairedInlineAndUsername() {
        XCTAssertNil(LocalAgentTelegramBot(username: "x_bot", userId: 1, inline: false, paired: true).suggestedUsername)
        XCTAssertNil(LocalAgentTelegramBot(username: "x_bot", userId: 1, inline: true, paired: false).suggestedUsername)
        XCTAssertNil(LocalAgentTelegramBot(username: nil, userId: 1, inline: true, paired: true).suggestedUsername)
        XCTAssertEqual(LocalAgentTelegramBot(username: "x_bot", userId: nil, inline: true, paired: true).suggestedUsername, "x_bot")
    }

    func testResponseStatuses() {
        XCTAssertEqual(LocalAgentTelegramBotFetch(status: 200, object: ["username": "x_bot", "inline": true, "paired": true]), .bot(LocalAgentTelegramBot(username: "x_bot", userId: nil, inline: true, paired: true)))
        XCTAssertEqual(LocalAgentTelegramBotFetch(status: 200, object: [:]), .bot(LocalAgentTelegramBot(username: nil, userId: nil, inline: false, paired: false)))
        XCTAssertEqual(LocalAgentTelegramBotFetch(status: 404, object: ["error": "not found"]), .bot(nil))
        XCTAssertEqual(LocalAgentTelegramBotFetch(status: 403, object: [:]), .bot(nil))
        XCTAssertEqual(LocalAgentTelegramBotFetch(status: 500, object: [:]), .failed)
        XCTAssertEqual(LocalAgentTelegramBotFetch(status: 503, object: ["username": "x_bot"]), .failed)
    }

    func testAcceptsOnlyTheReportedInlineBot() {
        let bot = LocalAgentTelegramBot(username: "Dictator_Bot", userId: 77, inline: true, paired: true)
        XCTAssertTrue(bot.accepts(userId: 77, usernames: ["dictator_bot"], isBot: true, supportsInline: true))
        XCTAssertTrue(bot.accepts(userId: 77, usernames: ["old_name", "DICTATOR_BOT"], isBot: true, supportsInline: true))
        XCTAssertFalse(bot.accepts(userId: 78, usernames: ["dictator_bot"], isBot: true, supportsInline: true))
        XCTAssertFalse(bot.accepts(userId: 77, usernames: ["dictator_bo"], isBot: true, supportsInline: true))
        XCTAssertFalse(bot.accepts(userId: 77, usernames: ["dictator_bot"], isBot: false, supportsInline: true))
        XCTAssertFalse(bot.accepts(userId: 77, usernames: ["dictator_bot"], isBot: true, supportsInline: false))
        XCTAssertFalse(LocalAgentTelegramBot(username: "Dictator_Bot", userId: 77, inline: false, paired: true).accepts(userId: 77, usernames: ["dictator_bot"], isBot: true, supportsInline: true))
        XCTAssertTrue(LocalAgentTelegramBot(username: "Dictator_Bot", userId: nil, inline: true, paired: true).accepts(userId: 12345, usernames: ["dictator_bot"], isBot: true, supportsInline: true))
    }

    func testAGuestModeBotIsSuggestedWithoutInlineMode() {
        let guest = decode("{\"username\":\"dictator_bot\",\"user_id\":77,\"inline\":false,\"guest\":true,\"paired\":true}")
        XCTAssertTrue(guest.guest)
        XCTAssertFalse(guest.inline)
        XCTAssertEqual(guest.suggestedUsername, "dictator_bot")
        XCTAssertTrue(guest.accepts(userId: 77, usernames: ["dictator_bot"], isBot: true, supportsInline: false, supportsGuest: true))
        XCTAssertFalse(guest.accepts(userId: 77, usernames: ["dictator_bot"], isBot: true, supportsInline: true, supportsGuest: false), "the peer must have Guest Mode when only Guest Mode is reported")
        XCTAssertNil(LocalAgentTelegramBot(username: "dictator_bot", userId: 77, inline: false, guest: true, paired: false).suggestedUsername)
        let inline = LocalAgentTelegramBot(username: "dictator_bot", userId: 77, inline: true, paired: true)
        XCTAssertFalse(inline.guest)
        XCTAssertFalse(inline.accepts(userId: 77, usernames: ["dictator_bot"], isBot: true, supportsInline: false, supportsGuest: true), "a peer's Guest Mode counts only when Dictator reports it too")
        XCTAssertTrue(LocalAgentTelegramBot(username: "dictator_bot", userId: 77, inline: true, guest: true, paired: true).accepts(userId: 77, usernames: ["dictator_bot"], isBot: true, supportsInline: true, supportsGuest: false))
    }
}

final class LocalAgentTelegramBotSourceTests: LocalAgentTestCase {
    private final class Clock {
        var now: TimeInterval = 1000
    }

    private final class Fetcher {
        private let lock = NSLock()
        private var results: [LocalAgentTelegramBotFetch]
        private(set) var count = 0
        private var handler: (() -> Void)?

        var onFetch: (() -> Void)? {
            get {
                lock.lock()
                defer { lock.unlock() }
                return handler
            }
            set {
                lock.lock()
                handler = newValue
                lock.unlock()
            }
        }

        init(_ results: [LocalAgentTelegramBotFetch]) {
            self.results = results
        }

        func next() -> LocalAgentTelegramBotFetch {
            lock.lock()
            count += 1
            let result = results.count > 1 ? results.removeFirst() : results[0]
            let onFetch = handler
            lock.unlock()
            onFetch?()
            return result
        }

        var fetches: Int {
            lock.lock()
            defer { lock.unlock() }
            return count
        }
    }

    private let bot = LocalAgentTelegramBot(username: "dictator_bot", userId: 77, inline: true, paired: true)

    private func makeSource(_ fetcher: Fetcher, clock: Clock, queue: DispatchQueue, path: String = "/nonexistent/agent.sock") -> LocalAgentTelegramBotSource {
        return LocalAgentTelegramBotSource(queue: queue, socketPath: { path }, now: { clock.now }, fetch: fetcher.next)
    }

    func testFirstReadFetchesInBackgroundAndCaches() {
        let queue = DispatchQueue(label: "test")
        let clock = Clock()
        let fetcher = Fetcher([.bot(bot)])
        let source = makeSource(fetcher, clock: clock, queue: queue)
        XCTAssertNil(source.current)
        queue.sync {}
        XCTAssertEqual(fetcher.fetches, 1)
        XCTAssertEqual(source.current, bot)
        XCTAssertEqual(source.current, bot)
        queue.sync {}
        XCTAssertEqual(fetcher.fetches, 1)
    }

    func testReadsDoNotQueueParallelFetches() {
        let queue = DispatchQueue(label: "test")
        let clock = Clock()
        let fetcher = Fetcher([.bot(bot)])
        let source = makeSource(fetcher, clock: clock, queue: queue)
        queue.suspend()
        for _ in 0 ..< 50 {
            _ = source.current
        }
        queue.resume()
        queue.sync {}
        XCTAssertEqual(fetcher.fetches, 1)
    }

    func testExpiresAfterTTLAndServesStaleValueMeanwhile() {
        let queue = DispatchQueue(label: "test")
        let clock = Clock()
        let other = LocalAgentTelegramBot(username: "other_bot", userId: 78, inline: true, paired: true)
        let fetcher = Fetcher([.bot(bot), .bot(other)])
        let source = makeSource(fetcher, clock: clock, queue: queue)
        _ = source.current
        queue.sync {}
        clock.now += LocalAgentTelegramBotSource.ttl - 1
        XCTAssertEqual(source.current, bot)
        queue.sync {}
        XCTAssertEqual(fetcher.fetches, 1)
        clock.now += 2
        XCTAssertEqual(source.current, bot)
        queue.sync {}
        XCTAssertEqual(fetcher.fetches, 2)
        XCTAssertEqual(source.current, other)
    }

    func testFailureDropsTheBotAndRetriesSooner() {
        let queue = DispatchQueue(label: "test")
        let clock = Clock()
        let fetcher = Fetcher([.bot(bot), .failed, .bot(bot)])
        let source = makeSource(fetcher, clock: clock, queue: queue)
        _ = source.current
        queue.sync {}
        clock.now += LocalAgentTelegramBotSource.ttl
        _ = source.current
        queue.sync {}
        XCTAssertNil(source.cached)
        clock.now += LocalAgentTelegramBotSource.failureTTL - 1
        XCTAssertNil(source.current)
        queue.sync {}
        XCTAssertEqual(fetcher.fetches, 2)
        clock.now += 1
        _ = source.current
        queue.sync {}
        XCTAssertEqual(fetcher.fetches, 3)
        XCTAssertEqual(source.cached, bot)
    }

    func testOldDictatorAnswersNothingForTheFullTTL() {
        let queue = DispatchQueue(label: "test")
        let clock = Clock()
        let fetcher = Fetcher([.bot(nil)])
        let source = makeSource(fetcher, clock: clock, queue: queue)
        _ = source.current
        queue.sync {}
        clock.now += LocalAgentTelegramBotSource.failureTTL + 1
        XCTAssertNil(source.current)
        queue.sync {}
        XCTAssertEqual(fetcher.fetches, 1)
    }

    func testObserversHearOnlyChanges() {
        let queue = DispatchQueue(label: "test")
        let clock = Clock()
        let fetcher = Fetcher([.bot(bot), .bot(bot), .bot(nil)])
        let source = makeSource(fetcher, clock: clock, queue: queue)
        var heard: [LocalAgentTelegramBot?] = []
        let stop = source.observe { heard.append($0) }
        _ = source.current
        queue.sync {}
        clock.now += LocalAgentTelegramBotSource.ttl
        _ = source.current
        queue.sync {}
        clock.now += LocalAgentTelegramBotSource.ttl
        _ = source.current
        queue.sync {}
        XCTAssertEqual(heard, [bot, nil])
        stop()
        clock.now += LocalAgentTelegramBotSource.ttl
        _ = source.current
        queue.sync {}
        XCTAssertEqual(heard.count, 2)
    }

    func testSocketIdentityChangesRefetchOnce() {
        let queue = DispatchQueue(label: "test")
        let clock = Clock()
        let fetcher = Fetcher([.bot(nil), .bot(bot), .bot(nil)])
        let source = makeSource(fetcher, clock: clock, queue: queue)
        var fetched = expectation(description: "first")
        fetcher.onFetch = { fetched.fulfill() }
        source.socketChanged(nil)
        wait(for: [fetched], timeout: 3)
        queue.sync {}
        XCTAssertEqual(fetcher.fetches, 1)

        fetcher.onFetch = { XCTFail("unchanged socket must not refetch") }
        source.socketChanged(nil)
        Thread.sleep(forTimeInterval: LocalAgentTelegramBotSource.settleDelay + 0.2)
        queue.sync {}
        XCTAssertEqual(fetcher.fetches, 1)

        fetched = expectation(description: "appeared")
        fetcher.onFetch = { fetched.fulfill() }
        source.socketChanged(LocalAgentTelegramBotSource.SocketIdentity(device: 1, inode: 2))
        wait(for: [fetched], timeout: 3)
        queue.sync {}
        XCTAssertEqual(source.cached, bot)

        fetched = expectation(description: "restarted")
        fetcher.onFetch = { fetched.fulfill() }
        source.socketChanged(LocalAgentTelegramBotSource.SocketIdentity(device: 1, inode: 3))
        wait(for: [fetched], timeout: 3)
        queue.sync {}
        XCTAssertNil(source.cached)
        XCTAssertEqual(fetcher.fetches, 3)
    }

    func testWatcherNoticesDictatorSocket() throws {
        let directory = NSTemporaryDirectory() + "tgbot-\(getpid())-\(UInt32.random(in: 0 ..< .max))"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let path = directory + "/a.sock"
        let queue = DispatchQueue(label: "test")
        let clock = Clock()
        let fetcher = Fetcher([.bot(nil), .bot(bot)])
        let source = makeSource(fetcher, clock: clock, queue: queue, path: path)
        var fetched = expectation(description: "start")
        fetcher.onFetch = { fetched.fulfill() }
        source.start()
        wait(for: [fetched], timeout: 3)

        fetched = expectation(description: "socket")
        let server = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
            raw[path.utf8.count] = 0
        }
        XCTAssertEqual(withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }, 0)
        defer {
            close(server)
            unlink(path)
        }
        wait(for: [fetched], timeout: 5)
        queue.sync {}
        XCTAssertEqual(source.cached, bot)
        XCTAssertEqual(fetcher.fetches, 2)
    }
}
