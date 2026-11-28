import XCTest
@testable import HarnessCore

final class ChatLoopsTests: XCTestCase {
    private final class Bench {
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        var busy = Set<String>()
        var prompts: [String] = []
        var posts: [(chat: String, text: String)] = []
        var replies: [Result<String, HarnessFailure>] = []
        var during: ((ChatLoops, ChatLoop) -> Void)?
        var jitter: (Int) -> Int = { $0 }
        var loops: ChatLoops!

        init(url: URL? = nil) {
            loops = ChatLoops(url: url, journal: Journal(url: nil), now: { [unowned self] in self.clock }, jitter: { [unowned self] in self.jitter($0) }, isBusy: { [unowned self] in self.busy.contains($0) }, dispatch: { $0() }, run: { [unowned self] loop, prompt in
                self.prompts.append(prompt)
                self.during?(self.loops, loop)
                return self.replies.isEmpty ? .success("news") : self.replies.removeFirst()
            }, deliver: { [unowned self] chat, text in
                self.posts.append((chat, text))
            })
        }

        func advance(_ seconds: TimeInterval) {
            clock = clock.addingTimeInterval(seconds)
        }
    }

    func testParsingFollowsTheLoopSyntax() {
        XCTAssertEqual(LoopCommand.parse("5m check the deploy"), .start(prompt: "check the deploy", interval: 300, note: nil))
        XCTAssertEqual(LoopCommand.parse("check the deploy every 2 hours"), .start(prompt: "check the deploy", interval: 7200, note: nil))
        XCTAssertEqual(LoopCommand.parse("check the inbox every hour"), .start(prompt: "check the inbox", interval: 3600, note: nil))
        XCTAssertEqual(LoopCommand.parse("send a digest every day"), .start(prompt: "send a digest", interval: 86400, note: nil))
        XCTAssertEqual(LoopCommand.parse("every 10m look at CI"), .start(prompt: "look at CI", interval: 600, note: nil))
        XCTAssertEqual(LoopCommand.parse("watch the build every 15 min"), .start(prompt: "watch the build", interval: 900, note: nil))
        XCTAssertEqual(LoopCommand.parse("check the deploy"), .start(prompt: "check the deploy", interval: nil, note: nil))
        XCTAssertEqual(LoopCommand.parse("every one of my PRs, check CI"), .start(prompt: "every one of my PRs, check CI", interval: nil, note: nil), "an every that isn't an interval stays in the prompt")
        guard case let .start(_, rounded, note) = LoopCommand.parse("30s ping it") else {
            return XCTFail("seconds start a loop")
        }
        XCTAssertEqual(rounded, 60, "seconds round up to a whole minute, at least one")
        XCTAssertEqual(note, "Runs every minute, the closest the loop can do to 30 seconds.")
        guard case let .start(_, ninety, _) = LoopCommand.parse("90s ping it") else {
            return XCTFail("seconds start a loop")
        }
        XCTAssertEqual(ninety, 120)
        guard case let .start(_, long, longNote) = LoopCommand.parse("30d archive") else {
            return XCTFail("days start a loop")
        }
        XCTAssertEqual(long, 7 * 86400)
        XCTAssertNotNil(longNote)
        XCTAssertEqual(LoopCommand.parse(""), .list)
        XCTAssertEqual(LoopCommand.parse("list"), .list)
        XCTAssertEqual(LoopCommand.parse("stop"), .stop(id: nil))
        XCTAssertEqual(LoopCommand.parse("stop #3"), .stop(id: 3))
        XCTAssertEqual(LoopCommand.parse("cancel 2"), .stop(id: 2))
        XCTAssertEqual(LoopCommand.parse("off all"), .stopAll)
        guard case .invalid = LoopCommand.parse("5m") else {
            return XCTFail("an interval without a prompt is refused")
        }
        guard case .invalid = LoopCommand.parse("stop the third one") else {
            return XCTFail("stop takes an id or all")
        }
        XCTAssertEqual(LoopCommand.describe(300), "5 min")
        XCTAssertEqual(LoopCommand.describe(3600), "hour")
        XCTAssertEqual(LoopCommand.describe(5400), "90 min")
        XCTAssertEqual(LoopCommand.describe(2 * 86400), "2 days")
    }

    func testAFixedLoopRunsNowThenOnScheduleWithBoundedJitterAndNoCatchUp() throws {
        let bench = Bench()
        let start = bench.clock
        let loop = try bench.loops.start(chat: "42", agent: nil, session: "42", prompt: "check the deploy", interval: 300).get()
        bench.loops.tick()
        XCTAssertEqual(bench.prompts.count, 1, "the first run starts right away")
        XCTAssertTrue(bench.prompts[0].contains("/loop"), "the first run explains what a loop is")
        XCTAssertTrue(bench.prompts[0].hasSuffix("check the deploy"))
        var stored = try XCTUnwrap(bench.loops.all.first)
        XCTAssertEqual(stored.scheduled, start.addingTimeInterval(300))
        XCTAssertEqual(stored.nextRun, start.addingTimeInterval(330), "jitter is at most a tenth of the interval")
        XCTAssertEqual(bench.posts.map(\.text), ["🔁 **check the deploy**\n\nnews"])

        bench.advance(200)
        bench.loops.tick()
        XCTAssertEqual(bench.prompts.count, 1)

        bench.advance(140)
        bench.busy.insert("42")
        bench.loops.tick()
        XCTAssertEqual(bench.prompts.count, 1, "a chat in the middle of a turn waits")
        bench.busy.removeAll()
        bench.loops.tick()
        XCTAssertEqual(bench.prompts.count, 2)
        XCTAssertTrue(bench.prompts[1].hasPrefix("[Loop #\(loop.id), run 2."))

        bench.advance(1000)
        bench.loops.tick()
        XCTAssertEqual(bench.prompts.count, 3, "missed runs don't pile up")
        stored = try XCTUnwrap(bench.loops.all.first)
        XCTAssertGreaterThan(stored.scheduled, bench.clock)
        XCTAssertEqual(stored.scheduled, start.addingTimeInterval(1500))
        bench.loops.tick()
        XCTAssertEqual(bench.prompts.count, 3)

        let jitterBench = Bench()
        jitterBench.jitter = { _ in 10_000 }
        _ = try jitterBench.loops.start(chat: "7", agent: nil, session: "7", prompt: "hourly", interval: 3600).get()
        jitterBench.loops.tick()
        let hourly = try XCTUnwrap(jitterBench.loops.all.first)
        XCTAssertEqual(hourly.nextRun, jitterBench.clock.addingTimeInterval(3600 + 120), "jitter is capped at 2 minutes")
        let minute = Bench()
        _ = try minute.loops.start(chat: "8", agent: nil, session: "8", prompt: "every minute", interval: 60).get()
        minute.loops.tick()
        let everyMinute = try XCTUnwrap(minute.loops.all.first)
        XCTAssertEqual(everyMinute.nextRun, minute.clock.addingTimeInterval(60), "one-minute loops get no jitter")
    }

    func testASelfPacedLoopFollowsLoopNextAndEndsAfterTheFallback() throws {
        let bench = Bench()
        _ = try bench.loops.start(chat: "42", agent: nil, session: "42", prompt: "watch CI", interval: nil).get()
        XCTAssertNotNil(bench.loops.next(session: "42", delay: 120, reason: nil, stop: false, quiet: false).failureMessage, "loop_next works only inside a run")
        bench.during = { loops, _ in
            let reply = try? loops.next(session: "42", delay: 20, reason: "build has 4 min left", stop: false, quiet: false).get()
            XCTAssertEqual(reply?["delay_seconds"] as? Int, 60, "delays are kept within 60 to 3600")
        }
        bench.loops.tick()
        XCTAssertTrue(bench.prompts[0].contains("mcp__tasks__loop_next"))
        var stored = try XCTUnwrap(bench.loops.all.first)
        XCTAssertEqual(stored.nextRun, bench.clock.addingTimeInterval(60))
        XCTAssertEqual(stored.reason, "build has 4 min left")
        XCTAssertFalse(stored.fallback)

        bench.during = nil
        bench.advance(60)
        bench.loops.tick()
        stored = try XCTUnwrap(bench.loops.all.first)
        XCTAssertTrue(stored.fallback, "a run without loop_next gets one fallback run")
        XCTAssertEqual(stored.nextRun, bench.clock.addingTimeInterval(20 * 60))

        bench.advance(20 * 60)
        bench.loops.tick()
        XCTAssertTrue(bench.loops.all.isEmpty, "the fallback run didn't reschedule either, so the loop ends")
        XCTAssertTrue(bench.posts.last?.text.contains("didn't choose when to run it again") ?? false)

        let stopping = Bench()
        _ = try stopping.loops.start(chat: "5", agent: nil, session: "5", prompt: "wait for the release", interval: nil).get()
        stopping.during = { loops, _ in
            _ = loops.next(session: "5", delay: nil, reason: "it shipped", stop: true, quiet: false)
        }
        stopping.loops.tick()
        XCTAssertTrue(stopping.loops.all.isEmpty)
        XCTAssertEqual(stopping.posts.last?.text, "🔁 Loop #1 is done: it shipped")
    }

    func testQuietRunsAreNotPostedButCounted() throws {
        let bench = Bench()
        _ = try bench.loops.start(chat: "42", agent: nil, session: "42", prompt: "check mail", interval: 300).get()
        bench.replies = [.success(SilentReplyFilter.token), .success("NOTHING")]
        bench.loops.tick()
        bench.advance(330)
        bench.loops.tick()
        XCTAssertTrue(bench.posts.isEmpty)
        XCTAssertEqual(bench.loops.all.first?.quiet, 2)
        bench.during = { loops, _ in
            _ = loops.next(session: "42", delay: nil, reason: nil, stop: false, quiet: true)
        }
        bench.replies = [.success("nothing changed since last time")]
        bench.advance(330)
        bench.loops.tick()
        XCTAssertTrue(bench.posts.isEmpty, "quiet: true keeps the answer out of the chat")
        XCTAssertEqual(bench.loops.all.first?.quiet, 3)
        bench.during = nil
        bench.replies = [.success("Anna replied about the contract")]
        bench.advance(330)
        bench.loops.tick()
        XCTAssertEqual(bench.posts.count, 1)
        XCTAssertEqual(bench.loops.all.first?.quiet, 0)
    }

    func testLoopsEndAfterSevenDaysWithAFinalRun() throws {
        let bench = Bench()
        _ = try bench.loops.start(chat: "42", agent: nil, session: "42", prompt: "daily digest", interval: 86400).get()
        bench.loops.tick()
        bench.advance(7 * 86400 + 60)
        bench.loops.tick()
        XCTAssertTrue(bench.prompts.last?.contains("last run") ?? false)
        XCTAssertTrue(bench.loops.all.isEmpty)
        XCTAssertTrue(bench.posts.last?.text.contains("7 days") ?? false)
    }

    func testRepeatedFailuresEndTheLoop() throws {
        let bench = Bench()
        _ = try bench.loops.start(chat: "42", agent: nil, session: "42", prompt: "ping", interval: 60).get()
        bench.replies = [.failure(HarnessFailure("model down")), .failure(HarnessFailure("model down")), .failure(HarnessFailure("model down"))]
        for _ in 0 ..< 3 {
            bench.loops.tick()
            bench.advance(60)
        }
        XCTAssertTrue(bench.loops.all.isEmpty)
        XCTAssertTrue(bench.posts.last?.text.contains("3 failed runs") ?? false)
    }

    func testARestartingAgentOrAProviderLimitDoesNotUseUpTheLoopsFailures() throws {
        let bench = Bench()
        _ = try bench.loops.start(chat: "42", agent: nil, session: "42", prompt: "watch CI", interval: nil).get()
        bench.replies = Array(repeating: .failure(HarnessFailure("the agent isn't running", retryable: true)), count: 4) + [.failure(HarnessFailure("HTTP 429: rate limit exceeded"))]
        for _ in 0 ..< 4 {
            bench.loops.tick()
            let stored = try XCTUnwrap(bench.loops.all.first, "the loop keeps going")
            XCTAssertEqual(stored.nextRun, bench.clock.addingTimeInterval(ChatLoops.restartRetryDelay))
            XCTAssertFalse(stored.fallback, "a failed run isn't the agent forgetting to pick a time")
            bench.advance(ChatLoops.restartRetryDelay)
        }
        bench.loops.tick()
        XCTAssertEqual(bench.loops.all.first?.nextRun, bench.clock.addingTimeInterval(ChatLoops.limitRetryDelay), "a provider limit waits longer")
        XCTAssertEqual(bench.loops.all.first?.failures, 0)
        XCTAssertTrue(bench.posts.isEmpty, "the chat isn't filled with failure notes while the agent restarts")
    }

    func testARealFailureInASelfPacedLoopTriesAgainBeforeEndingIt() throws {
        let bench = Bench()
        _ = try bench.loops.start(chat: "42", agent: nil, session: "42", prompt: "watch CI", interval: nil).get()
        bench.replies = [.failure(HarnessFailure("bad request"))]
        bench.loops.tick()
        let stored = try XCTUnwrap(bench.loops.all.first)
        XCTAssertEqual(stored.failures, 1)
        XCTAssertEqual(stored.nextRun, bench.clock.addingTimeInterval(ChatLoops.fallbackDelay))
        XCTAssertFalse(bench.posts.contains { $0.text.contains("didn't choose") })
    }

    func testAnAbsurdIntervalIsRefusedInsteadOfCrashing() {
        XCTAssertNil(LoopCommand.interval("99999999999999999d"), "a huge number typed in a chat can't overflow")
        XCTAssertNil(LoopCommand.seconds(Int.max, unit: "m"))
        XCTAssertEqual(LoopCommand.interval("5m"), 300)
        XCTAssertEqual(LoopCommand.interval("2h"), 7200)
    }

    func testTheSchedulerSleepsUntilTheNextLoopIsDue() throws {
        let bench = Bench()
        XCTAssertEqual(bench.loops.sleepAfterTick(), ChatLoops.idleTick, "no loops: wake once a minute, not every 5 s")
        _ = try bench.loops.start(chat: "42", agent: nil, session: "42", prompt: "ping", interval: 3600).get()
        XCTAssertEqual(bench.loops.sleepAfterTick(), ChatLoops.tickInterval, "a loop that is due now runs right away")
        bench.loops.tick()
        XCTAssertEqual(bench.loops.sleepAfterTick(), ChatLoops.idleTick, "the next run is an hour away")
        let next = try XCTUnwrap(bench.loops.all.first?.nextRun)
        bench.advance(next.timeIntervalSince(bench.clock) - 20)
        XCTAssertEqual(bench.loops.sleepAfterTick(), 20, accuracy: 1, "it wakes when the next run is due")
    }

    func testLoopsSurviveARestartAndRespectLimits() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("loops-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let bench = Bench(url: url)
        let loop = try bench.loops.start(chat: "42", agent: 3, session: "agent-3-42", prompt: "watch", interval: nil).get()
        let reloaded = Bench(url: url)
        XCTAssertEqual(reloaded.loops.all, [loop])
        for index in 1 ..< ChatLoops.maximumPerChat {
            _ = try bench.loops.start(chat: "42", agent: nil, session: "42", prompt: "loop \(index)", interval: 300).get()
        }
        XCTAssertNotNil(bench.loops.start(chat: "42", agent: nil, session: "42", prompt: "one too many", interval: 300).failureMessage)
        XCTAssertNoThrow(try bench.loops.start(chat: "43", agent: nil, session: "43", prompt: "other chat", interval: 300).get())
        XCTAssertEqual(bench.loops.stopAll(chat: "42").count, ChatLoops.maximumPerChat)
        XCTAssertEqual(bench.loops.loops(chat: "43").count, 1)
    }

    func testStoppingTheRunningTurnOrRemovingTheAgentEndsTheLoop() throws {
        let bench = Bench()
        _ = try bench.loops.start(chat: "42", agent: nil, session: "42", prompt: "watch", interval: 300).get()
        bench.during = { loops, _ in
            XCTAssertNotNil(loops.stopRunning(session: "42"))
        }
        bench.loops.tick()
        XCTAssertTrue(bench.loops.all.isEmpty)
        XCTAssertTrue(bench.posts.isEmpty, "a run the user stopped posts nothing")

        let agents = Bench()
        _ = try agents.loops.start(chat: "42", agent: 9, session: "agent-9", prompt: "watch", interval: 300).get()
        agents.loops.agentExists = { _ in false }
        agents.loops.tick()
        XCTAssertTrue(agents.loops.all.isEmpty)
        XCTAssertTrue(agents.prompts.isEmpty)
        XCTAssertEqual(agents.posts.last?.text, "🔁 Loop #1 ended: its agent was removed.")
    }

    func testTheLoopCommandStartsListsAndStopsLoopsInItsChat() {
        let loops = ChatLoops(url: nil, journal: Journal(url: nil), dispatch: { _ in }, run: { _, _ in .success("") }, deliver: { _, _ in })
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }, status: { [:] }), journal: Journal(url: nil))
        server.loops = loops
        XCTAssertTrue(server.command("/loop 5m check the deploy")?.contains("works in an AI chat") ?? false, "without a chat there is nothing to loop in")
        let started = server.command("/loop 5m check the deploy", chat: "42")
        XCTAssertEqual(started?.hasPrefix("🔁 Loop #1 started, every 5 min: check the deploy"), true)
        XCTAssertEqual(server.command("/loop 30s ping", chat: "42")?.contains("closest the loop can do to 30 seconds"), true)
        XCTAssertTrue(server.command("/loop", chat: "42")?.contains("#1 every 5 min · check the deploy") ?? false)
        XCTAssertTrue(server.command("/loop stop", chat: "42")?.hasPrefix("Which one?") ?? false)
        XCTAssertEqual(server.command("/loop stop 1", chat: "42"), "🔁 Loop #1 stopped: check the deploy")
        XCTAssertEqual(server.command("/loop stop", chat: "42"), "🔁 Loop #2 stopped: ping")
        XCTAssertEqual(server.command("/loop stop all", chat: "42"), "No loops run in this chat.")
        XCTAssertTrue(ClientServer.suggestedCommands.contains { $0.command == "loop" })
    }
}

private extension Result where Failure == HarnessFailure {
    var failureMessage: String? {
        if case let .failure(error) = self {
            return error.message
        }
        return nil
    }
}
