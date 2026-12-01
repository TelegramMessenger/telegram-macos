import XCTest
@testable import HarnessCore

final class ChatGoalsTests: XCTestCase {
    func testAGoalAboutRateLimitsOrHTTP401IsNotPausedByItsOwnReply() {
        XCTAssertNil(GoalFailure.replyPauseReason("Rate limiting added to the API, 42 tests pass."))
        XCTAssertNil(GoalFailure.replyPauseReason("The endpoint now returns HTTP 401 Unauthorized for bad tokens."))
        XCTAssertNil(GoalFailure.replyPauseReason("I raised the storage quota to 5 GB."))
        XCTAssertNotNil(GoalFailure.replyPauseReason("❌ custom rejected the request and retrying won't help: HTTP 401: Couldn't reach ChatGPT to renew the sign-in."))
        XCTAssertNotNil(GoalFailure.replyPauseReason("OpenAI rejected the model key. Paste a working key in Dictator → Model."))
        XCTAssertNotNil(GoalFailure.replyPauseReason("ChatGPT is rate limiting requests. Try again in a minute."))
        XCTAssertNotNil(GoalFailure.replyPauseReason("Your ChatGPT plan's usage limit for Dictator is reached. See ChatGPT → Settings → Usage."))
        XCTAssertNotNil(GoalFailure.replyPauseReason("Your ChatGPT plan's usage limit for Teleharness is reached. See ChatGPT → Settings → Usage."))
        XCTAssertEqual(GoalFailure.replyPauseReason(ChatGoals.lockdownPause), ChatGoals.lockdownPause)
        XCTAssertNil(GoalFailure.replyPauseReason("✅ Rate limiting added\n❌ quota test still fails"), "a status report with ❌ isn't an error")
        XCTAssertNil(GoalFailure.replyPauseReason("❌ /admin still returns 401 Unauthorized"))
        XCTAssertNotNil(GoalFailure.replyPauseReason("💡 Your API key was rejected by the provider. Check: the key in Dictator."))
    }

    private final class Fake {
        let lock = NSLock()
        var verdicts: [String] = []
        var turns: [Result<ChatGoals.TurnResult, Error>] = []
        var prompts: [String] = []
        var evaluations: [String] = []
        var posts: [String] = []
        var scheduled: [(TimeInterval, () -> Void)] = []
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        var busy = false

        func goals(url: URL? = nil) -> ChatGoals {
            let goals = ChatGoals(url: url, journal: Journal(url: nil))
            goals.now = { [unowned self] in
                self.lock.lock()
                defer { self.lock.unlock() }
                return self.clock
            }
            goals.evaluate = { [unowned self] _, user in
                self.lock.lock()
                defer { self.lock.unlock() }
                self.evaluations.append(user)
                return .success(self.verdicts.isEmpty ? "{\"verdict\":\"not_met\",\"reason\":\"more\"}" : self.verdicts.removeFirst())
            }
            goals.runTurn = { [unowned self] _, text in
                self.lock.lock()
                defer { self.lock.unlock() }
                self.prompts.append(text)
                return self.turns.isEmpty ? .success(ChatGoals.TurnResult(reply: "worked", tools: ["bash"])) : self.turns.removeFirst()
            }
            goals.post = { [unowned self] _, text in
                self.lock.lock()
                self.posts.append(text)
                self.lock.unlock()
            }
            goals.schedule = { [unowned self] delay, work in
                self.lock.lock()
                self.scheduled.append((delay, work))
                self.lock.unlock()
            }
            goals.isBusy = { [unowned self] _ in
                self.lock.lock()
                defer { self.lock.unlock() }
                return self.busy
            }
            return goals
        }

        func read<T>(_ value: () -> T) -> T {
            lock.lock()
            defer { lock.unlock() }
            return value()
        }
    }

    private func waitFor(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return condition()
    }

    func testTheCommandParsesBudgetsAliasesAndLimits() {
        XCTAssertEqual(GoalCommand.parse("/goal"), .status)
        XCTAssertEqual(GoalCommand.parse("/goal status"), .status)
        for word in ["clear", "stop", "off", "reset", "cancel", "none", "CLEAR"] {
            XCTAssertEqual(GoalCommand.parse("/goal \(word)"), .clear, word)
        }
        XCTAssertEqual(GoalCommand.parse("/goal resume"), .resume)
        XCTAssertNil(GoalCommand.parse("/goals"))
        XCTAssertNil(GoalCommand.parse("set a goal"))
        XCTAssertEqual(GoalCommand.parse("/goal the tests pass --turns 20 --time 2h"), .set(condition: "the tests pass", turns: 20, seconds: 7200))
        XCTAssertEqual(GoalCommand.parse("/goal fix the build within 10 turns"), .set(condition: "fix the build within 10 turns", turns: 10, seconds: GoalCommand.defaultSeconds), "a natural clause stays in the condition")
        XCTAssertEqual(GoalCommand.parse("/goal ship it, stop after 30 minutes"), .set(condition: "ship it, stop after 30 minutes", turns: GoalCommand.defaultTurns, seconds: 1800))
        XCTAssertEqual(GoalCommand.parse("/goal x --turns 500 --time 3d"), .set(condition: "x", turns: GoalCommand.maxTurns, seconds: GoalCommand.maxSeconds))
        XCTAssertEqual(GoalCommand.parse("/goal x --time=10s"), .set(condition: "x", turns: GoalCommand.defaultTurns, seconds: GoalCommand.minSeconds))
        if case .invalid = GoalCommand.parse("/goal --turns 5") {} else {
            XCTFail("a goal needs a condition")
        }
        if case .invalid = GoalCommand.parse("/goal x --time soon") {} else {
            XCTFail("an unreadable time is refused")
        }
        if case .invalid = GoalCommand.parse("/goal " + String(repeating: "a", count: GoalCommand.maxCondition + 1)) {} else {
            XCTFail("a condition over 4000 characters is refused")
        }
        let appended = "/goal the tests pass --turns 5\n\n[This conversation belongs to the Telegram chat \"Dev\" (chat id 7).]"
        XCTAssertEqual(GoalCommand.parse(appended), .set(condition: "the tests pass", turns: 5, seconds: GoalCommand.defaultSeconds), "context Telegram appends isn't part of the goal")
        XCTAssertTrue(GoalCommand.context(appended).hasPrefix("\n\n[This conversation"))
        XCTAssertEqual(GoalCommand.parse("/goal clear\n\n[Asked from the floating assistant]"), .clear)
        XCTAssertEqual(GoalCommand.duration("1h30m"), 5400)
        XCTAssertEqual(GoalCommand.duration("90m"), 5400)
        XCTAssertNil(GoalCommand.duration("later"))
    }

    func testVerdictsParseFromLooseJSON() {
        XCTAssertEqual(GoalVerdict.parse("{\"verdict\":\"met\",\"reason\":\"tests pass\"}"), .met("tests pass"))
        XCTAssertEqual(GoalVerdict.parse("Here you go:\n```json\n{\"verdict\": \"not met\", \"reason\": \"no output yet\"}\n```"), .notMet("no output yet"))
        XCTAssertEqual(GoalVerdict.parse("{\"verdict\":\"impossible\",\"reason\":\"needs a password\"}"), .impossible("needs a password"))
        XCTAssertNil(GoalVerdict.parse("I think it's done"))
        XCTAssertNil(GoalVerdict.parse("{\"verdict\":\"maybe\"}"))
    }

    func testAbsurdTimesInAGoalAreCappedInsteadOfCrashing() {
        XCTAssertNotNil(GoalCommand.duration("99999999999999999999999d"), "a huge --time can't overflow")
        XCTAssertEqual(GoalCommand.duration("90m"), 5400)
        XCTAssertNotNil(GoalCommand.clauses("tests pass within 99999999999999999999999 days").seconds)
    }

    func testErrorsSortIntoRetryPauseStopAndClear() {
        XCTAssertEqual(GoalFailure.classify(AgentLinkError.agentNotReady), .retry)
        XCTAssertEqual(GoalFailure.classify(AgentLinkError.transport("reset")), .retry)
        XCTAssertEqual(GoalFailure.classify(AgentLinkError.agent(status: 502, message: "upstream")), .retry)
        XCTAssertEqual(GoalFailure.classify(AgentLinkError.cancelled), .stop)
        if case .pause = GoalFailure.classify(AgentLinkError.agent(status: 502, message: "HTTP 429: rate limit exceeded")) {} else {
            XCTFail("a rate limit pauses")
        }
        if case .pause = GoalFailure.classify(HarnessFailure("Your ChatGPT plan's usage limit for Dictator is reached.")) {} else {
            XCTFail("a usage limit pauses")
        }
        XCTAssertEqual(GoalFailure.classify(AgentLinkError.agent(status: 400, message: "bad request")), .clear("bad request"))
        XCTAssertEqual(GoalFailure.classify(AgentLinkError.agent(status: 500, message: "internal error")), .retry, "an agent error that can pass on a second try")
        XCTAssertEqual(GoalFailure.classify(HarnessFailure("the model didn't answer", retryable: true)), .retry, "a goal check that timed out is tried again, not the end of the goal")
        XCTAssertEqual(GoalFailure.classify(HarnessFailure("The agent isn't running. Start it in Dictator.", retryable: true)), .retry)
        XCTAssertEqual(GoalFailure.classify(HarnessFailure(ChatGoals.lockdownPause)), .pause(ChatGoals.lockdownPause), "Lockdown Mode pauses a goal instead of failing it")
        XCTAssertEqual(GoalFailure.classify(HarnessFailure("the model's answer was unreadable")), .clear("the model's answer was unreadable"))
    }

    func testANotMetVerdictKeepsWorkingUntilTheCheckSaysMet() {
        let fake = Fake()
        let goals = fake.goals()
        fake.verdicts = ["{\"verdict\":\"not_met\",\"reason\":\"run the tests\"}", "{\"verdict\":\"not_met\",\"reason\":\"two still fail\"}", "{\"verdict\":\"met\",\"reason\":\"all 40 pass\"}"]
        let goal = goals.set(chat: "42", key: "42", agent: nil, condition: "all tests pass", turns: 10, seconds: 3600)
        XCTAssertTrue(ChatGoals.directive(goal).contains("all tests pass"))
        goals.userMessage(chat: "42", text: "all tests pass")
        goals.turnFinished(chat: "42", reply: "I looked at the repo", tools: ["bash"])
        XCTAssertTrue(waitFor { goals.goal(chat: "42") == nil })
        XCTAssertEqual(fake.read { fake.prompts.count }, 2)
        XCTAssertTrue(fake.read { fake.prompts[0] }.contains("run the tests"), "the reason guides the next turn")
        XCTAssertTrue(fake.read { fake.prompts[1] }.contains("two still fail"))
        let last = goals.lastFinished(chat: "42")
        XCTAssertEqual(last?.status, .achieved)
        XCTAssertEqual(last?.turns, 3)
        XCTAssertTrue(fake.read { fake.posts.last ?? "" }.hasPrefix("✅ Goal achieved"))
        XCTAssertEqual(fake.read { fake.posts.filter { $0 == "worked" }.count }, 2, "harness turns reach the chat")
        XCTAssertTrue(fake.read { fake.evaluations[0] }.contains("tools used: bash"))
    }

    func testACheckOfAReplacedGoalNeverTouchesTheNewGoal() {
        for verdict in ["{\"verdict\":\"met\",\"reason\":\"old goal done\"}", "{\"verdict\":\"not_met\",\"reason\":\"old goal needs more\"}"] {
            let fake = Fake()
            let goals = fake.goals()
            let judging = DispatchSemaphore(value: 0)
            let answer = DispatchSemaphore(value: 0)
            goals.evaluate = { _, _ in
                judging.signal()
                answer.wait()
                return .success(verdict)
            }
            goals.set(chat: "7", key: "7", agent: nil, condition: "old goal", turns: 10, seconds: 3600)
            goals.turnFinished(chat: "7", reply: "worked on the old goal", tools: ["bash"])
            XCTAssertEqual(judging.wait(timeout: .now() + 5), .success)
            let replacement = goals.set(chat: "7", key: "7", agent: nil, condition: "new goal", turns: 10, seconds: 3600)
            answer.signal()
            Thread.sleep(forTimeInterval: 0.2)
            let current = goals.goal(chat: "7")
            XCTAssertEqual(current?.id, replacement.id, verdict)
            XCTAssertEqual(current?.status, .active, verdict)
            XCTAssertNil(current?.lastReason, "the old goal's check isn't written into the new one")
            XCTAssertNil(goals.lastFinished(chat: "7"), "the new goal isn't filed with the old goal's verdict")
            XCTAssertTrue(fake.read { fake.prompts.isEmpty }, "no continuation turn runs for the new goal on the old goal's check")
            XCTAssertFalse(fake.read { fake.posts.contains { $0.hasPrefix("✅") } })
        }
    }

    func testAnImpossibleGoalEndsWithTheReason() {
        let fake = Fake()
        let goals = fake.goals()
        fake.verdicts = ["{\"verdict\":\"impossible\",\"reason\":\"the repo is private and no token is set\"}"]
        goals.set(chat: "1", key: "1", agent: nil, condition: "push the fix", turns: 10, seconds: 3600)
        goals.turnFinished(chat: "1", reply: "git push failed: 403", tools: ["bash"])
        XCTAssertTrue(waitFor { goals.lastFinished(chat: "1")?.status == .impossible })
        XCTAssertTrue(fake.read { fake.posts.last ?? "" }.contains("no token is set"))
        XCTAssertTrue(fake.read { fake.prompts.isEmpty })
    }

    func testAnUnreadableVerdictIsAskedAgainOnce() {
        let fake = Fake()
        let goals = fake.goals()
        fake.verdicts = ["it's fine", "{\"verdict\":\"met\",\"reason\":\"done\"}"]
        goals.set(chat: "1", key: "1", agent: nil, condition: "x", turns: 10, seconds: 3600)
        goals.turnFinished(chat: "1", reply: "done", tools: ["bash"])
        XCTAssertTrue(waitFor { goals.lastFinished(chat: "1")?.status == .achieved })
        XCTAssertEqual(fake.read { fake.evaluations.count }, 2)
    }

    func testTurnsWithoutToolsPauseTheGoal() {
        let fake = Fake()
        let goals = fake.goals()
        fake.turns = [.success(ChatGoals.TurnResult(reply: "thinking", tools: [])), .success(ChatGoals.TurnResult(reply: "still thinking", tools: []))]
        goals.set(chat: "1", key: "1", agent: nil, condition: "x", turns: 10, seconds: 3600)
        goals.turnFinished(chat: "1", reply: "hmm", tools: [])
        XCTAssertTrue(waitFor { goals.goal(chat: "1")?.status == .paused })
        XCTAssertEqual(fake.read { fake.prompts.count }, 2)
        XCTAssertTrue(fake.read { fake.posts.last ?? "" }.hasPrefix("⏸ Goal paused"))
        goals.userMessage(chat: "1", text: "try the other branch")
        XCTAssertEqual(goals.goal(chat: "1")?.status, .active, "a user message resumes it")
    }

    func testTheTurnBudgetStopsTheGoal() {
        let fake = Fake()
        let goals = fake.goals()
        goals.set(chat: "1", key: "1", agent: nil, condition: "x", turns: 2, seconds: 3600)
        goals.turnFinished(chat: "1", reply: "step", tools: ["bash"])
        XCTAssertTrue(waitFor { goals.lastFinished(chat: "1")?.status == .exhausted })
        XCTAssertEqual(fake.read { fake.prompts.count }, 1)
        XCTAssertTrue(fake.read { fake.posts.last ?? "" }.contains("Used all 2 turns"))
    }

    func testTheTimeBudgetStopsTheGoal() {
        let fake = Fake()
        let goals = fake.goals()
        goals.set(chat: "1", key: "1", agent: nil, condition: "x", turns: 50, seconds: 600)
        fake.read { fake.clock = fake.clock.addingTimeInterval(601) }
        goals.turnFinished(chat: "1", reply: "step", tools: ["bash"])
        XCTAssertTrue(waitFor { goals.lastFinished(chat: "1")?.status == .exhausted })
        XCTAssertTrue(fake.read { fake.prompts.isEmpty })
    }

    func testFailedTurnsRetryPauseOrClear() {
        let fake = Fake()
        let goals = fake.goals()
        fake.turns = [.failure(AgentLinkError.agentNotReady)]
        goals.set(chat: "1", key: "1", agent: nil, condition: "x", turns: 10, seconds: 3600)
        goals.turnFinished(chat: "1", reply: "step", tools: ["bash"])
        XCTAssertTrue(waitFor { fake.read { fake.scheduled.count } == 1 })
        XCTAssertEqual(fake.read { fake.scheduled[0].0 }, ChatGoals.retryDelays[0])
        XCTAssertEqual(goals.goal(chat: "1")?.retries, 1)
        XCTAssertEqual(goals.goal(chat: "1")?.status, .active)

        fake.read { fake.turns = [.failure(AgentLinkError.agent(status: 502, message: "HTTP 429: rate limit"))] }
        let retry = fake.read { fake.scheduled.removeFirst().1 }
        retry()
        XCTAssertTrue(waitFor { goals.goal(chat: "1")?.status == .paused })

        let other = fake.goals()
        fake.read { fake.turns = [.failure(AgentLinkError.agent(status: 400, message: "bad request"))] }
        other.set(chat: "2", key: "2", agent: nil, condition: "y", turns: 10, seconds: 3600)
        other.turnFinished(chat: "2", reply: "step", tools: ["bash"])
        XCTAssertTrue(waitFor { other.lastFinished(chat: "2")?.status == .failed })
    }

    func testAProviderErrorReplyPausesWithoutJudging() {
        let fake = Fake()
        let goals = fake.goals()
        goals.set(chat: "1", key: "1", agent: nil, condition: "x", turns: 10, seconds: 3600)
        goals.turnFinished(chat: "1", reply: "Your ChatGPT plan's usage limit for Dictator is reached. See ChatGPT → Settings → Usage.", tools: [])
        XCTAssertTrue(waitFor { goals.goal(chat: "1")?.status == .paused })
        XCTAssertTrue(fake.read { fake.evaluations.isEmpty })
        _ = goals.resume(chat: "1")
        goals.kickNow(chat: "1")
        XCTAssertTrue(waitFor { !fake.read { fake.evaluations.isEmpty } }, "after /goal resume the goal moves on instead of pausing again on the same reply")
        let error = "Your ChatGPT plan's usage limit for Dictator is reached. See ChatGPT → Settings → Usage."
        goals.set(chat: "3", key: "3", agent: nil, condition: "z", turns: 10, seconds: 3600)
        goals.turnFinished(chat: "3", reply: error, tools: [])
        XCTAssertTrue(waitFor { goals.goal(chat: "3")?.status == .paused })
        _ = goals.resume(chat: "3")
        goals.turnFinished(chat: "3", reply: error, tools: [])
        XCTAssertTrue(waitFor { goals.goal(chat: "3")?.status == .paused }, "the same error coming back after the resume pauses it again")
    }

    func testBackgroundWorkDefersTheCheckAndChecksInLater() {
        let fake = Fake()
        let goals = fake.goals()
        fake.busy = true
        goals.set(chat: "1", key: "1", agent: nil, condition: "x", turns: 10, seconds: 24 * 3600)
        goals.turnFinished(chat: "1", reply: "started a long build", tools: ["start_task"])
        XCTAssertTrue(waitFor { fake.read { fake.scheduled.count } == 1 })
        XCTAssertEqual(fake.read { fake.scheduled[0].0 }, ChatGoals.busyPoll)
        XCTAssertTrue(fake.read { fake.evaluations.isEmpty })
        XCTAssertNotNil(goals.goal(chat: "1")?.waitingSince)

        fake.read {
            fake.clock = fake.clock.addingTimeInterval(ChatGoals.firstCheckIn + 1)
            fake.scheduled.removeAll()
        }
        goals.kickNow(chat: "1")
        XCTAssertTrue(waitFor { fake.read { fake.prompts.first } == ChatGoals.checkInNote })
        XCTAssertEqual(goals.goal(chat: "1")?.checkIns, 1)
        XCTAssertEqual(ChatGoals.checkInDelay(after: 1), 3600)
        XCTAssertEqual(ChatGoals.checkInDelay(after: 3), ChatGoals.maxCheckInGap)
    }

    func testWaitingOnBackgroundWorkStillEndsWithTheTimeBudget() {
        let fake = Fake()
        let goals = fake.goals()
        fake.busy = true
        goals.set(chat: "1", key: "1", agent: nil, condition: "x", turns: 10, seconds: 3600)
        goals.turnFinished(chat: "1", reply: "started a long build", tools: ["start_task"])
        XCTAssertTrue(waitFor { fake.read { fake.scheduled.count } == 1 })
        fake.read {
            fake.clock = fake.clock.addingTimeInterval(3601)
            fake.scheduled.removeAll()
        }
        goals.kickNow(chat: "1")
        XCTAssertTrue(waitFor { goals.goal(chat: "1") == nil }, "a goal doesn't wait on a build past its own budget")
        XCTAssertTrue(goals.statusText(chat: "1").contains("background work was still running"), goals.statusText(chat: "1"))
        XCTAssertTrue(fake.read { fake.scheduled.isEmpty })
    }

    func testAGoalWhoseMessageIsBeingReplayedIsNotResumedAlongsideIt() {
        let fake = Fake()
        let goals = fake.goals()
        goals.set(chat: "1", key: "1", agent: nil, condition: "the deploy is green", turns: 10, seconds: 3600)
        goals.set(chat: "2", key: "2", agent: nil, condition: "the docs are written", turns: 10, seconds: 3600)
        goals.resumeAll(skipping: ["1"])
        XCTAssertTrue(waitFor { fake.read { fake.evaluations.contains { $0.contains("the docs are written") } } })
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertFalse(fake.read { fake.evaluations.contains { $0.contains("the deploy is green") } }, "the goal whose message is being replayed isn't checked or continued next to the replay")
    }

    func testAGoalSurvivesARestart() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("goals-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let fake = Fake()
        fake.busy = true
        let goals = fake.goals(url: url)
        goals.set(chat: "7", key: "agent-3", agent: 3, condition: "deploy is green", turns: 12, seconds: 7200)
        goals.turnFinished(chat: "7", reply: "deploying", tools: ["fly deploy"])
        XCTAssertTrue(waitFor { fake.read { fake.scheduled.count } == 1 })
        let reloaded = ChatGoals(url: url, journal: Journal(url: nil))
        let goal = try XCTUnwrap(reloaded.goal(chat: "7"))
        XCTAssertEqual(goal.condition, "deploy is green")
        XCTAssertEqual(goal.key, "agent-3")
        XCTAssertEqual(goal.agent, 3)
        XCTAssertEqual(goal.turns, 1)
        XCTAssertEqual(goal.maxTurns, 12)
        XCTAssertEqual(goal.log.last?.tools, ["fly deploy"])
        reloaded.forget(agent: 3)
        XCTAssertNil(reloaded.goal(chat: "7"), "removing the agent clears its goal")
    }

    func testClearAndStatus() {
        let fake = Fake()
        let goals = fake.goals()
        XCTAssertTrue(goals.statusText(chat: "1").hasPrefix("No goal is set"))
        goals.set(chat: "1", key: "1", agent: nil, condition: "write the changelog", turns: 20, seconds: 3600)
        XCTAssertTrue(goals.statusText(chat: "1").contains("turn 0 of 20"))
        XCTAssertEqual(goals.clear(chat: "1")?.condition, "write the changelog")
        XCTAssertNil(goals.goal(chat: "1"))
        XCTAssertTrue(goals.statusText(chat: "1").contains("The last one: write the changelog"))
        XCTAssertNil(goals.clear(chat: "1"))
    }
}
