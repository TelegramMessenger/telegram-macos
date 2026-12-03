import XCTest
import LockdownMode
@testable import LocalAgent

final class FakeRemoteConfirmer: LocalAgentRemoteConfirming {
    let answer: Result<String, LocalAgentError>
    let lock = NSLock()
    var asked: [(id: String, kind: String, title: String)] = []
    var resolved: [(id: String, outcome: LocalAgentPendingConfirmation.Outcome)] = []
    let release = DispatchSemaphore(value: 0)
    var holds = false

    init(answer: Result<String, LocalAgentError>, holds: Bool = false) {
        self.answer = answer
        self.holds = holds
    }

    func remoteConfirm(id: String, kind: String, title: String, text: String, action: String) -> Result<String, LocalAgentError> {
        lock.lock()
        asked.append((id, kind, title))
        lock.unlock()
        if holds {
            release.wait()
        }
        return answer
    }

    func resolveRemoteConfirm(id: String, outcome: LocalAgentPendingConfirmation.Outcome) -> Result<Bool, LocalAgentError> {
        lock.lock()
        resolved.append((id, outcome))
        lock.unlock()
        release.signal()
        return .success(true)
    }
}

final class LocalAgentPendingConfirmationTests: LocalAgentTestCase {
    let send = LocalAgentConfirmation(title: "Send as you?", text: "The agent wants to send this message to “Saved Messages”: hi", actionTitle: "Send", draft: LocalAgentConfirmation.Draft(chat: "Saved Messages", text: "hi", peer: 9, tool: "send_message", params: nil))

    func wait(_ check: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(5)
        while !check() {
            if Date() > deadline { return false }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return true
    }

    func testTheFirstAnswerWinsAndObserversHearItOnce() {
        let pending = LocalAgentPendingConfirmation(send, timeout: 160)
        var heard: [(LocalAgentPendingConfirmation.Outcome, LocalAgentPendingConfirmation.Source)] = []
        pending.observe { heard.append(($0, $1)) }
        XCTAssertTrue(pending.settle(.approved, from: .bot))
        XCTAssertFalse(pending.settle(.declined, from: .mac), "the Mac's late click changes nothing")
        XCTAssertEqual(heard.map(\.0), [.approved])
        XCTAssertEqual(heard.map(\.1), [.bot])
        var late: LocalAgentPendingConfirmation.Source?
        pending.observe { late = $1 }
        XCTAssertEqual(late, .bot, "a late observer still learns the outcome")
        XCTAssertEqual(pending.outcome?.outcome, .approved)
    }

    func testOnlySendsWithoutLockdownOrHandOffAreAskedRemotely() {
        XCTAssertTrue(LocalAgentPendingConfirmation(send, timeout: 1).mayAskRemotely)
        var locked = send
        locked.lockdownCategory = .assistant
        XCTAssertFalse(LocalAgentPendingConfirmation(locked, timeout: 1).mayAskRemotely)
        var handOff = send
        handOff.handsOff = true
        XCTAssertFalse(LocalAgentPendingConfirmation(handOff, timeout: 1).mayAskRemotely)
        let delete = LocalAgentConfirmation(title: "Delete 3 messages?", text: "", actionTitle: "Delete")
        XCTAssertFalse(LocalAgentPendingConfirmation(delete, timeout: 1).mayAskRemotely, "deleting is answered on the Mac only")
    }

    func testAPhoneAnswerSettlesThePendingConfirmation() {
        let fake = FakeRemoteConfirmer(answer: .success("approved"))
        let pending = LocalAgentPendingConfirmation(send, timeout: 160)
        LocalAgentRemoteConfirmation.start(pending, client: { fake })
        XCTAssertTrue(wait { pending.outcome != nil })
        XCTAssertEqual(pending.outcome?.outcome, .approved)
        XCTAssertEqual(pending.outcome?.source, .bot)
        XCTAssertEqual(fake.asked.map(\.kind), ["send_message"])
        XCTAssertEqual(fake.asked.first?.id, pending.id)
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertTrue(fake.resolved.isEmpty, "the phone's own answer isn't sent back")
    }

    func testAMacAnswerResolvesTheRemoteQuestion() {
        let fake = FakeRemoteConfirmer(answer: .success("mac"), holds: true)
        let pending = LocalAgentPendingConfirmation(send, timeout: 160)
        LocalAgentRemoteConfirmation.start(pending, client: { fake })
        XCTAssertTrue(wait { fake.lock.lock(); defer { fake.lock.unlock() }; return !fake.asked.isEmpty })
        XCTAssertTrue(pending.settle(.declined, from: .mac))
        XCTAssertTrue(wait { fake.lock.lock(); defer { fake.lock.unlock() }; return fake.resolved.count == 1 })
        XCTAssertEqual(fake.resolved.first?.id, pending.id)
        XCTAssertEqual(fake.resolved.first?.outcome, .declined)
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(pending.outcome?.source, .mac)
    }

    func testMacOnlyConfirmationsNeverReachTheHarness() {
        let fake = FakeRemoteConfirmer(answer: .success("approved"))
        let pending = LocalAgentPendingConfirmation(LocalAgentConfirmation(title: "Leave the group?", text: "", actionTitle: "Leave"), timeout: 160)
        LocalAgentRemoteConfirmation.start(pending, client: { fake })
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertTrue(fake.asked.isEmpty)
        XCTAssertNil(pending.outcome)
    }

    final class FakeAlerts {
        let lock = NSLock()
        var shown: [String] = []
        var dismissed: [String] = []
        var decide: [String: (Bool) -> Void] = [:]

        func show(_ name: String) -> (@escaping (Bool) -> Void) -> () -> Void {
            return { decide in
                self.lock.lock()
                self.shown.append(name)
                self.decide[name] = decide
                self.lock.unlock()
                return {
                    self.lock.lock()
                    self.dismissed.append(name)
                    self.lock.unlock()
                }
            }
        }

        func read<T>(_ body: (FakeAlerts) -> T) -> T {
            lock.lock()
            defer { lock.unlock() }
            return body(self)
        }
    }

    final class Answers {
        let lock = NSLock()
        var values: [LocalAgentPendingConfirmation.Outcome] = []

        func add(_ value: LocalAgentPendingConfirmation.Outcome) {
            lock.lock()
            values.append(value)
            lock.unlock()
        }

        var all: [LocalAgentPendingConfirmation.Outcome] {
            lock.lock()
            defer { lock.unlock() }
            return values
        }
    }

    let main = DispatchQueue(label: "test.main")

    func testAQuestionTheBotTookShowsNoMacAlertAndItsAnswerCompletes() {
        let fake = FakeRemoteConfirmer(answer: .success("approved"))
        let alerts = FakeAlerts()
        let answers = Answers()
        let pending = LocalAgentPendingConfirmation(send, timeout: 170)
        LocalAgentRemoteConfirmation.prompt(pending, client: { fake }, main: main, show: alerts.show("send"), completion: answers.add)
        XCTAssertTrue(wait { answers.all == [.approved] })
        main.sync {}
        XCTAssertTrue(alerts.read { $0.shown.isEmpty }, "the bot message's buttons are the only confirmation")
        XCTAssertEqual(pending.outcome?.source, .bot)
        XCTAssertTrue(fake.resolved.isEmpty)
    }

    func testAnUnansweredBotQuestionExpiresUnanswered() {
        let fake = FakeRemoteConfirmer(answer: .success("expired"))
        let alerts = FakeAlerts()
        let answers = Answers()
        let pending = LocalAgentPendingConfirmation(send, timeout: 170)
        LocalAgentRemoteConfirmation.prompt(pending, client: { fake }, main: main, show: alerts.show("send"), completion: answers.add)
        XCTAssertTrue(wait { answers.all == [.expired] }, "nobody said no, so it isn't reported as declined")
        XCTAssertEqual(pending.outcome?.outcome, .expired)
        main.sync {}
        XCTAssertTrue(alerts.read { $0.shown.isEmpty })
    }

    func testTheMacAlertIsTheFallbackWhenTheBotDoesNotTakeTheQuestion() {
        for answer: Result<String, LocalAgentError> in [.success("none"), .failure(.agent("Dictator isn't running"))] {
            let fake = FakeRemoteConfirmer(answer: answer)
            let alerts = FakeAlerts()
            let answers = Answers()
            let pending = LocalAgentPendingConfirmation(send, timeout: 170)
            LocalAgentRemoteConfirmation.prompt(pending, client: { fake }, main: main, show: alerts.show("send"), completion: answers.add)
            XCTAssertTrue(wait { alerts.read { $0.shown == ["send"] } })
            let decide = alerts.read { $0.decide["send"] }
            main.sync { decide?(true) }
            XCTAssertTrue(wait { answers.all == [.approved] })
            main.sync { decide?(false) }
            main.sync {}
            XCTAssertEqual(answers.all, [.approved], "the alert answers once")
            XCTAssertEqual(pending.outcome?.source, .mac)
            XCTAssertTrue(alerts.read { $0.dismissed.isEmpty }, "a Mac answer closes the alert by itself")
        }
    }

    func testMacOnlyConfirmationsShowTheAlertAtOnce() {
        let fake = FakeRemoteConfirmer(answer: .success("approved"))
        let alerts = FakeAlerts()
        let answers = Answers()
        let pending = LocalAgentPendingConfirmation(LocalAgentConfirmation(title: "Leave the group?", text: "", actionTitle: "Leave"), timeout: 170)
        LocalAgentRemoteConfirmation.prompt(pending, client: { fake }, main: main, show: alerts.show("leave"), completion: answers.add)
        XCTAssertEqual(alerts.read { $0.shown }, ["leave"])
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertTrue(fake.asked.isEmpty)
    }

    func testAnAnswerFromTheBotClosesOnlyItsOwnFallbackAlert() {
        let fake = FakeRemoteConfirmer(answer: .success("none"))
        let alerts = FakeAlerts()
        let first = Answers()
        let second = Answers()
        let one = LocalAgentPendingConfirmation(send, timeout: 170)
        let two = LocalAgentPendingConfirmation(send, timeout: 170)
        LocalAgentRemoteConfirmation.prompt(one, client: { fake }, main: main, show: alerts.show("one"), completion: first.add)
        LocalAgentRemoteConfirmation.prompt(two, client: { fake }, main: main, show: alerts.show("two"), completion: second.add)
        XCTAssertTrue(wait { alerts.read { $0.shown.count == 2 } })
        one.settle(.approved, from: .bot)
        XCTAssertTrue(wait { first.all == [.approved] })
        main.sync {}
        XCTAssertEqual(alerts.read { $0.dismissed }, ["one"], "exactly that alert closes")
        let decide = alerts.read { $0.decide["one"] }
        main.sync { decide?(false) }
        main.sync {}
        XCTAssertEqual(first.all, [.approved], "a later click on it does nothing")
        XCTAssertTrue(second.all.isEmpty)
    }

    func testAnAlertThatClosesBeforeItIsAttachedStillCloses() {
        let fake = FakeRemoteConfirmer(answer: .success("none"))
        let alerts = FakeAlerts()
        let answers = Answers()
        let pending = LocalAgentPendingConfirmation(send, timeout: 170)
        pending.settle(.declined, from: .bot)
        LocalAgentRemoteConfirmation.prompt(pending, client: { fake }, main: main, show: alerts.show("send"), completion: answers.add)
        XCTAssertTrue(wait { answers.all == [.declined] })
        main.sync {}
        XCTAssertTrue(alerts.read { $0.shown.isEmpty }, "nothing is shown for a settled confirmation")
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertTrue(fake.asked.isEmpty)
    }

    func testACardThatTimesOutTellsTheBotItExpired() {
        let fake = FakeRemoteConfirmer(answer: .success("mac"), holds: true)
        let pending = LocalAgentPendingConfirmation(send, timeout: 160)
        LocalAgentRemoteConfirmation.start(pending, client: { fake })
        XCTAssertTrue(wait { fake.lock.lock(); defer { fake.lock.unlock() }; return !fake.asked.isEmpty })
        pending.settle(.expired, from: .mac)
        XCTAssertTrue(wait { fake.lock.lock(); defer { fake.lock.unlock() }; return fake.resolved.first?.outcome == .expired })
    }
}
