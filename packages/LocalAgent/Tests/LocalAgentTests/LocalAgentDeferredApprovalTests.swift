import XCTest
@testable import LocalAgent

final class FakeLongRemoteConfirmer: LocalAgentRemoteConfirming {
    private let lock = NSLock()
    private var answers: [String]
    private(set) var asked: [(lifetime: TimeInterval?, resume: Bool)] = []
    private(set) var resolved: [LocalAgentPendingConfirmation.Outcome] = []

    init(answers: [String]) {
        self.answers = answers
    }

    var calls: [(lifetime: TimeInterval?, resume: Bool)] {
        lock.lock()
        defer { lock.unlock() }
        return asked
    }

    private func next(lifetime: TimeInterval?, resume: Bool) -> Result<String, LocalAgentError> {
        lock.lock()
        defer { lock.unlock() }
        asked.append((lifetime, resume))
        return .success(answers.isEmpty ? "none" : answers.removeFirst())
    }

    func remoteConfirm(id: String, kind: String, title: String, text: String, action: String) -> Result<String, LocalAgentError> {
        return next(lifetime: nil, resume: false)
    }

    func remoteConfirm(id: String, kind: String, title: String, text: String, action: String, lifetime: TimeInterval, resume: Bool) -> Result<String, LocalAgentError> {
        return next(lifetime: lifetime, resume: resume)
    }

    func resolveRemoteConfirm(id: String, outcome: LocalAgentPendingConfirmation.Outcome) -> Result<Bool, LocalAgentError> {
        lock.lock()
        resolved.append(outcome)
        lock.unlock()
        return .success(true)
    }
}

final class ManualClock {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var timers: [(at: Date, body: () -> Void)] = []

    func schedule(_ delay: TimeInterval, _ body: @escaping () -> Void) {
        timers.append((now.addingTimeInterval(delay), body))
    }

    func advance(by seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
        while let index = timers.indices.filter({ timers[$0].at <= now }).min(by: { timers[$0].at < timers[$1].at }) {
            let timer = timers.remove(at: index)
            timer.body()
        }
    }
}

final class LocalAgentDeferredApprovalTests: LocalAgentTestCase {
    let react: [String: Any] = ["chat": "-100", "message_id": 7, "emoji": "👍"]

    private func limited(_ environment: FakeEnvironment) -> LocalAgentActionDispatcher {
        return LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
    }

    func testAnUnansweredCardEndsTheToolCallWithAPendingResultInsteadOfBlocking() throws {
        let environment = FakeEnvironment()
        environment.defers = true
        let result = try XCTUnwrap(limited(environment).authorizedDispatcher(chatKey: "438078-6").perform(action: "react", params: react).get() as? [String: Any])
        XCTAssertEqual(result["awaiting_approval"] as? Bool, true)
        XCTAssertEqual(result["note"] as? String, LocalAgentAwaitingApproval.note)
        XCTAssertNotNil(result["open_until"] as? String)
        XCTAssertFalse(environment.calls.contains { $0.hasPrefix("react") }, "nothing runs before the user answers")
        let call = try XCTUnwrap(environment.confirmations.last?.call, "the card carries the exact call so a late answer can run it")
        XCTAssertEqual(call.action, "react")
        XCTAssertEqual(call.chatKey, "438078-6")
        XCTAssertEqual(call.parameters?["chat"] as? String, "-100")
        XCTAssertEqual(call.parameters?["message_id"] as? Int, 7)
        XCTAssertTrue(LocalAgentAwaitingApproval.note.contains("12 hours"))
        XCTAssertTrue(LocalAgentAwaitingApproval.note.contains("Don't ask again"))
    }

    func testALateApprovalRunsTheShownCallExactlyOnceWithoutAskingAgain() throws {
        let environment = FakeEnvironment()
        environment.defers = true
        _ = limited(environment).perform(action: "react", params: react)
        let card = try XCTUnwrap(environment.confirmations.last)
        let call = try XCTUnwrap(card.call)
        environment.defers = false
        environment.approve = false
        let asked = environment.confirmations.count
        let late = LocalAgentActionDispatcher(environment: environment, approval: LocalAgentDraftApproval(approved: LocalAgentApprovalFingerprint(card)), permissions: { LocalAgentPermissions(fullAccess: false) })
        XCTAssertNoThrow(try late.perform(action: call.action, params: try XCTUnwrap(call.parameters)).get())
        XCTAssertEqual(environment.calls.filter { $0.hasPrefix("react") }, ["react -100 7 👍"])
        XCTAssertEqual(environment.confirmations.count, asked, "the user's earlier answer is used, no second card")
        XCTAssertEqual(late.perform(action: call.action, params: try XCTUnwrap(call.parameters)).failureValue, .approvalChanged, "an approval settles once")
        XCTAssertEqual(environment.calls.filter { $0.hasPrefix("react") }.count, 1)
    }

    func testALateApprovalRechecksPermissionsAndTheShownTextAtExecutionTime() throws {
        let environment = FakeEnvironment()
        environment.defers = true
        _ = limited(environment).perform(action: "react", params: react)
        let card = try XCTUnwrap(environment.confirmations.last)
        let call = try XCTUnwrap(card.call)
        environment.defers = false
        var denied = LocalAgentPermissions(fullAccess: false)
        denied.actions["react"] = .deny
        let blocked = LocalAgentActionDispatcher(environment: environment, approval: LocalAgentDraftApproval(approved: LocalAgentApprovalFingerprint(card)), permissions: { denied })
        XCTAssertEqual(blocked.perform(action: call.action, params: try XCTUnwrap(call.parameters)).failureValue, .notAllowed("react"), "permissions changed since: nothing runs")
        let other = LocalAgentApprovalFingerprint(title: card.title, text: card.text + " (changed)", action: card.actionTitle)
        let changed = LocalAgentActionDispatcher(environment: environment, approval: LocalAgentDraftApproval(approved: other), permissions: { LocalAgentPermissions(fullAccess: false) })
        XCTAssertEqual(changed.perform(action: call.action, params: try XCTUnwrap(call.parameters)).failureValue, .approvalChanged, "a request that no longer matches the card is not run")
        XCTAssertFalse(environment.calls.contains { $0.hasPrefix("react") })
    }

    func testHostApprovalsCallsAndScreenActionsKeepTheShortWindow() {
        let environment = FakeEnvironment()
        environment.unanswered = true
        _ = limited(environment).perform(action: "harness_approve", params: ["title": "Let the agent open evil.example?", "text": "why", "_host": true])
        XCTAssertNil(environment.confirmations.last?.call, "Dictator's own approvals belong to an operation that is waiting now")
        XCTAssertEqual(environment.confirmations.last?.dispatched, true)
        XCTAssertFalse(LocalAgentApprovalWindow.isDeferrable("call"))
        XCTAssertFalse(LocalAgentApprovalWindow.isDeferrable("ui_press"))
        XCTAssertFalse(LocalAgentApprovalWindow.isDeferrable("batch"))
        XCTAssertTrue(LocalAgentApprovalWindow.isDeferrable("send_message"))
        XCTAssertTrue(LocalAgentApprovalWindow.isDeferrable("addon_apply"))
        XCTAssertNil(LocalAgentDeferredCall(action: "react", params: ["data": Data([1, 2])], chatKey: nil), "a call that can't be stored can't wait")
        XCTAssertEqual(LocalAgentApprovalWindow.lifetime, 12 * 60 * 60)
    }

    func testAnAddOnInstallThatWaitsForTheUserReturnsPendingNotDeclined() throws {
        let environment = FakeEnvironment()
        var seen: LocalAgentDeferredCall?
        environment.addonReply = { name, _ in
            seen = LocalAgentAmbientCall.shared.current
            if let seen {
                LocalAgentAmbientCall.shared.noteDeferred(seen, LocalAgentAwaitingApproval(title: "Install Лисёнок-почтальон?", expires: Date().addingTimeInterval(LocalAgentApprovalWindow.lifetime)))
            }
            return ["ok": false, "error": "The user declined", "kind": "declined"]
        }
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() }).authorizedDispatcher(chatKey: "438078-6")
        let params: [String: Any] = ["id": "assistant.fox", "summary": "Mail fox"]
        guard case let .failure(.awaitingApproval(awaiting))? = dispatcher.performAddons(action: "addon_apply", params: params, rule: .confirm, permissions: LocalAgentPermissions()) else {
            return XCTFail("the install waits for the user instead of reporting a decline")
        }
        XCTAssertEqual(awaiting.title, "Install Лисёнок-почтальон?")
        XCTAssertEqual(awaiting.json["awaiting_approval"] as? Bool, true)
        XCTAssertEqual(seen?.action, "addon_apply")
        XCTAssertEqual(seen?.chatKey, "438078-6", "the install card goes to the conversation that asked")
        XCTAssertNil(LocalAgentAmbientCall.shared.current, "nothing leaks past the call")

        environment.addonReply = { _, _ in ["ok": false, "error": "The user declined", "kind": "declined"] }
        XCTAssertEqual(dispatcher.performAddons(action: "addon_apply", params: params, rule: .confirm, permissions: LocalAgentPermissions())?.failureValue, .declined, "a real no is still a no")
        let late = LocalAgentActionDispatcher(environment: environment, approval: LocalAgentDraftApproval(approved: LocalAgentApprovalFingerprint(title: "Install Лисёнок-почтальон?", text: "", action: "Install")), permissions: { LocalAgentPermissions() }).authorizedDispatcher()
        environment.addonReply = { _, _ in
            XCTAssertNil(LocalAgentAmbientCall.shared.current, "a late run never defers again")
            return ["ok": true, "installed": "assistant.fox"]
        }
        XCTAssertNotNil(try late.performAddons(action: "addon_apply", params: params, rule: .confirm, permissions: LocalAgentPermissions())?.get())
    }

    func testALateApprovalGrantIsOneShortLivedMatchOnly() {
        let registry = LocalAgentLateApprovals()
        let install = LocalAgentConfirmation(title: "Install Лисёнок-почтальон?", text: "By Dictator", actionTitle: "Install")
        let now = Date()
        XCTAssertFalse(registry.take(install, now: now))
        registry.grant(LocalAgentApprovalFingerprint(install), now: now)
        XCTAssertFalse(registry.take(LocalAgentConfirmation(title: install.title, text: "By someone else", actionTitle: install.actionTitle), now: now))
        XCTAssertTrue(registry.take(install, now: now))
        XCTAssertFalse(registry.take(install, now: now), "approving twice is impossible")
        registry.grant(LocalAgentApprovalFingerprint(install), now: now)
        XCTAssertFalse(registry.take(install, now: now.addingTimeInterval(LocalAgentApprovalWindow.lateRunWindow + 1)), "an unused grant lapses")
    }

    func testTheCardDefersAfterTheShortWaitSettlesOnceAndExpiresOnlyAfterTwelveHours() {
        let clock = ManualClock()
        let tracker = LocalAgentApprovalTracker(now: { clock.now }, schedule: clock.schedule)
        var deferred: [(Int32, Bool)] = []
        var expired: [Int32] = []
        tracker.onShortWait = { deferred.append(($0, $1)) }
        tracker.onExpire = { expired.append($0) }
        tracker.begin(1, deferrable: true, expires: clock.now.addingTimeInterval(LocalAgentApprovalWindow.lifetime))
        tracker.begin(2, deferrable: false, expires: clock.now.addingTimeInterval(LocalAgentApprovalWindow.shortWait))
        tracker.begin(3, deferrable: true, expires: clock.now.addingTimeInterval(LocalAgentApprovalWindow.lifetime))
        clock.advance(by: LocalAgentApprovalWindow.shortWait - 1)
        XCTAssertTrue(deferred.isEmpty, "a quick answer stays inside the agent's turn")
        clock.advance(by: 1)
        XCTAssertEqual(deferred.map(\.0), [1, 2, 3])
        XCTAssertEqual(deferred.map(\.1), [true, false, true])
        XCTAssertEqual(tracker.phase(1), .deferred)
        XCTAssertNil(tracker.phase(2), "a kind that can't wait ends like before")
        clock.advance(by: 5 * 60 * 60)
        XCTAssertNotNil(tracker.settle(3), "answered hours later")
        XCTAssertNil(tracker.settle(3), "settles once")
        clock.advance(by: 6 * 60 * 60)
        XCTAssertTrue(expired.isEmpty, "still open after eleven hours")
        clock.advance(by: 60 * 60)
        XCTAssertEqual(expired, [1], "expires only after the long timeout")
        XCTAssertNil(tracker.phase(1))
    }

    func testAPendingApprovalSurvivesARelaunch() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("deferred-approval-\(UUID().uuidString)")
        AIAssistantTestStorage.configure(directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = AIAssistantHistory(directory: directory)
        let call = try XCTUnwrap(LocalAgentDeferredCall(action: "addon_apply", params: ["id": "assistant.fox", "summary": "Mail fox"], chatKey: "438078-6", agent: 4))
        let asked = Date()
        let approval = AIAssistantRecord.Approval(call: call, fingerprint: LocalAgentApprovalFingerprint(title: "Install Лисёнок-почтальон?", text: "By Dictator", action: "Install"), asked: Int32(asked.timeIntervalSince1970), expires: Int32(asked.addingTimeInterval(LocalAgentApprovalWindow.lifetime).timeIntervalSince1970), remote: "remote-0001")
        let record = history.append(outgoing: false, text: "")
        history.update(id: record.id) { $0.approval = approval }
        AIAssistantHistory.flushAll()

        let reopened = AIAssistantHistory(directory: directory)
        let restored = try XCTUnwrap(reopened.records.first { $0.id == record.id }?.approval)
        XCTAssertEqual(restored, approval)
        XCTAssertTrue(restored.isLive(now: asked.addingTimeInterval(11 * 60 * 60)))
        XCTAssertFalse(restored.isLive(now: asked.addingTimeInterval(LocalAgentApprovalWindow.lifetime + 1)))

        let clock = ManualClock()
        clock.now = asked.addingTimeInterval(3 * 60 * 60)
        let tracker = LocalAgentApprovalTracker(now: { clock.now }, schedule: clock.schedule)
        var expired: [Int32] = []
        tracker.onExpire = { expired.append($0) }
        XCTAssertTrue(tracker.restore(record.id, expires: Date(timeIntervalSince1970: TimeInterval(restored.expires))))
        XCTAssertEqual(tracker.phase(record.id), .deferred, "the buttons stay live after a relaunch")
        XCTAssertFalse(tracker.restore(99, expires: clock.now.addingTimeInterval(-1)), "an approval that lapsed while Telegram was closed is not restored")
        clock.advance(by: 9 * 60 * 60 + 1)
        XCTAssertEqual(expired, [record.id])
    }

    func testTheNoteToTheAgentSaysWhatHappenedAndNotToAskAgain() {
        let asked = Date(timeIntervalSinceNow: -3600)
        let approved = LocalAgentApprovalNote.approved("Install Лисёнок-почтальон?", at: Date(), asked: asked, result: .success(["installed": "assistant.fox"]))
        XCTAssertTrue(approved.contains("approved “Install Лисёнок-почтальон?”"))
        XCTAssertTrue(approved.contains("\"installed\":\"assistant.fox\""))
        XCTAssertTrue(approved.contains("don't ask for it again"))
        let failed = LocalAgentApprovalNote.approved("Send as you?", at: Date(), asked: asked, result: .failure(.notAllowed("send_message")))
        XCTAssertTrue(failed.contains("couldn't carry it out"))
        let declined = LocalAgentApprovalNote.declined("Send as you?", at: Date(), asked: asked)
        XCTAssertTrue(declined.contains("declined"))
        XCTAssertTrue(declined.contains("Nothing was done"))
    }

    func testTheBotQuestionStaysOpenAcrossShortWaitsAndALateAnswerSettlesIt() {
        let send = LocalAgentConfirmation(title: "Send as you?", text: "hi", actionTitle: "Send", draft: LocalAgentConfirmation.Draft(chat: "Saved Messages", text: "hi", peer: 9, tool: "send_message", params: "{}"))
        let pending = LocalAgentPendingConfirmation(send, timeout: LocalAgentApprovalWindow.lifetime)
        let remote = FakeLongRemoteConfirmer(answers: ["waiting", "approved"])
        let settled = expectation(description: "settled")
        pending.observe { outcome, source in
            XCTAssertEqual(outcome, .approved)
            XCTAssertEqual(source, .bot)
            settled.fulfill()
        }
        LocalAgentRemoteConfirmation.start(pending, client: { remote })
        wait(for: [settled], timeout: 10)
        XCTAssertEqual(remote.calls.map(\.resume), [false, true], "the second poll attaches to the same bot question")
        XCTAssertTrue(remote.calls.allSatisfy { ($0.lifetime ?? 0) > LocalAgentApprovalWindow.shortWait })
    }

    func testAnOlderDictatorThatGivesUpOnTheBotDoesNotExpireTheLongLivedCard() {
        let send = LocalAgentConfirmation(title: "Send as you?", text: "hi", actionTitle: "Send", draft: LocalAgentConfirmation.Draft(chat: "Saved Messages", text: "hi", peer: 9, tool: "send_message", params: "{}"))
        let pending = LocalAgentPendingConfirmation(send, timeout: LocalAgentApprovalWindow.lifetime)
        let remote = FakeLongRemoteConfirmer(answers: ["expired"])
        LocalAgentRemoteConfirmation.start(pending, client: { remote })
        let deadline = Date().addingTimeInterval(5)
        while remote.calls.isEmpty, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertNil(pending.outcome, "the Mac card keeps waiting")
    }
}
