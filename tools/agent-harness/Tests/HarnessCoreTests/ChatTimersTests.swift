import XCTest
@testable import HarnessCore

final class ChatTimersTests: XCTestCase {
    private func journal() -> Journal {
        return Journal(url: nil)
    }

    func testATimerRingsOnTimeCountedFromTheUsersMessage() {
        let rang = expectation(description: "rang")
        var delivered: (chat: String, text: String, at: Date)?
        let timers = ChatTimers(url: nil, journal: journal()) { params in
            delivered = (params["chat"] as? String ?? "", params["text"] as? String ?? "", Date())
            rang.fulfill()
            return true
        }
        timers.start()
        let asked = Date().addingTimeInterval(-0.6)
        TurnClock.note("42-7", at: asked)
        let timer = try? timers.set(seconds: 1, message: "⏰ 1 second", chat: "42-7").get()
        XCTAssertNotNil(timer)
        wait(for: [rang], timeout: 2)
        XCTAssertEqual(delivered?.chat, "42-7")
        XCTAssertEqual(delivered?.text, "⏰ 1 second")
        XCTAssertEqual(delivered!.at.timeIntervalSince(asked), 1, accuracy: 0.15, "the model's thinking time counts toward the timer")
        XCTAssertTrue(timers.all.isEmpty)
    }

    func testAnOldTurnStartIsIgnored() {
        TurnClock.note("42-8", at: Date().addingTimeInterval(-TurnClock.latencyAllowance - 5))
        XCTAssertNil(TurnClock.started("42-8"))
        let timers = ChatTimers(url: nil, journal: journal()) { _ in true }
        let timer = try? timers.set(seconds: 60, message: "x", chat: "42-8").get()
        XCTAssertEqual(timer!.due.timeIntervalSinceNow, 60, accuracy: 1)
    }

    func testALongTurnDoesNotEatIntoTheTimer() throws {
        let timers = ChatTimers(url: nil, journal: journal()) { _ in true }
        let asked = Date().addingTimeInterval(-1000)
        TurnClock.note("42-9", at: asked)
        for (age, seconds) in [(358.0, 3600), (422.0, 600), (500.0, 300), (605.0, 1200)] {
            let now = asked.addingTimeInterval(age)
            let timer = try timers.set(seconds: seconds, message: "x", chat: "42-9", now: now).get()
            XCTAssertEqual(timer.due.timeIntervalSince(now), TimeInterval(seconds), accuracy: 0.01, "\(seconds)s set \(Int(age))s into the turn")
        }
        XCTAssertEqual(timers.list(chat: "42-9").count, 4, "none of them rang at once")
    }

    func testOnlyTheModelsShortThinkingTimeCounts() throws {
        let timers = ChatTimers(url: nil, journal: journal()) { _ in true }
        let asked = Date().addingTimeInterval(-100)
        TurnClock.note("42-10", at: asked)
        let quick = try timers.set(seconds: 10, message: "x", chat: "42-10", now: asked.addingTimeInterval(4)).get()
        XCTAssertEqual(quick.due.timeIntervalSince(asked), 10, accuracy: 0.01)
        let late = try timers.set(seconds: 60, message: "x", chat: "42-10", now: asked.addingTimeInterval(TurnClock.latencyAllowance + 1)).get()
        XCTAssertEqual(late.due.timeIntervalSince(late.created), 60, accuracy: 0.01)
    }

    func testATimerWhoseTimeAlreadyPassedSaysSo() throws {
        let timers = ChatTimers(url: nil, journal: journal()) { _ in true }
        let asked = Date().addingTimeInterval(-100)
        TurnClock.note("42-11", at: asked)
        let timer = try timers.set(seconds: 5, message: "x", chat: "42-11", now: asked.addingTimeInterval(8)).get()
        XCTAssertTrue(timer.ringsAtOnce)
        XCTAssertEqual(timers.list(chat: "42-11").map(\.id), [timer.id], "it waits in the list until it has rung")
    }

    func testBadInputIsRefused() {
        let timers = ChatTimers(url: nil, journal: journal()) { _ in true }
        XCTAssertThrowsError(try timers.set(seconds: 0, message: "x", chat: "1-1").get())
        XCTAssertThrowsError(try timers.set(seconds: ChatTimers.maximumSeconds + 1, message: "x", chat: "1-1").get())
        XCTAssertThrowsError(try timers.set(seconds: 5, message: "  ", chat: "1-1").get())
        XCTAssertThrowsError(try timers.set(seconds: 5, message: "x", chat: nil).get())
    }

    func testAnEvalChatTimerRingsWithoutPostingAnything() {
        var posted = false
        let timers = ChatTimers(url: nil, journal: journal()) { _ in
            posted = true
            return true
        }
        timers.start()
        let chat = EvalChats.chat(run: 1, index: 1)
        XCTAssertNotNil(try? timers.set(seconds: 1, message: "x", chat: chat).get())
        let done = expectation(description: "finished")
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.3) {
            done.fulfill()
        }
        wait(for: [done], timeout: 3)
        XCTAssertTrue(timers.all.isEmpty)
        XCTAssertFalse(posted)
    }

    func testTimersSurviveARestartAndCanBeCancelled() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("timers-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let first = ChatTimers(url: url, journal: journal()) { _ in true }
        let timer = try first.set(seconds: 3600, message: "later", chat: "1-2").get()
        let second = ChatTimers(url: url, journal: journal()) { _ in true }
        XCTAssertEqual(second.list(chat: "1-2").map(\.id), [timer.id])
        XCTAssertFalse(second.cancel(id: timer.id, chat: "1-3"), "another chat can't cancel it")
        XCTAssertTrue(second.cancel(id: timer.id, chat: "1-2"))
        XCTAssertTrue(ChatTimers(url: url, journal: journal()) { _ in true }.all.isEmpty)
    }

    func testAnOverdueTimerRingsRightAfterARestart() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("timers-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let stored = [ChatTimer(id: 1, chat: "1-4", message: "missed", due: Date().addingTimeInterval(-30), created: Date().addingTimeInterval(-40))]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(stored).write(to: url)
        let rang = expectation(description: "rang")
        let timers = ChatTimers(url: url, journal: journal()) { params in
            XCTAssertEqual(params["text"] as? String, "missed")
            rang.fulfill()
            return true
        }
        timers.start()
        wait(for: [rang], timeout: 1)
    }

    func testATimerOverdueForAnHourStillGetsItsRetries() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("timers-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let stored = [ChatTimer(id: 1, chat: "1-4", message: "call Anna", due: Date().addingTimeInterval(-3600), created: Date().addingTimeInterval(-7200))]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(stored).write(to: url)
        let rang = expectation(description: "rang")
        var attempts = 0
        let timers = ChatTimers(url: url, journal: journal()) { _ in
            attempts += 1
            if attempts == 2 {
                rang.fulfill()
                return true
            }
            return false
        }
        timers.start()
        wait(for: [rang], timeout: ChatTimers.retryInterval + 2)
        XCTAssertTrue(timers.all.isEmpty)
    }

    func testATimerTelegramCantTakeGoesToTheOutboxInsteadOfBeingDropped() {
        let handedOff = expectation(description: "handed off")
        var posted: (String, String)?
        let timers = ChatTimers(url: nil, journal: journal()) { _ in false }
        timers.handOffAfter = 0
        timers.postLater = { chat, text in
            posted = (chat, text)
            handedOff.fulfill()
        }
        timers.start()
        _ = timers.set(seconds: 1, message: "⏰ stand-up", chat: "1-6", now: Date().addingTimeInterval(-1))
        wait(for: [handedOff], timeout: 3)
        XCTAssertEqual(posted?.0, "1-6")
        XCTAssertTrue(posted?.1.hasPrefix("⏰ stand-up") ?? false)
        XCTAssertTrue(posted?.1.contains("Telegram wasn't open") ?? false, "a late reminder says when it was due")
        XCTAssertTrue(timers.all.isEmpty)
    }

    func testDeliveryIsRetriedWhileTelegramIsOffline() {
        let rang = expectation(description: "rang")
        var attempts = 0
        let timers = ChatTimers(url: nil, journal: journal()) { _ in
            attempts += 1
            if attempts == 2 {
                rang.fulfill()
                return true
            }
            return false
        }
        timers.start()
        _ = timers.set(seconds: 1, message: "x", chat: "1-5", now: Date().addingTimeInterval(-1))
        wait(for: [rang], timeout: ChatTimers.retryInterval + 2)
        XCTAssertTrue(timers.all.isEmpty)
    }

    func testARingReachesTelegramThroughTheBrokerAndWaitsForTheAppToComeBack() throws {
        let broker = ActionBroker(journal: journal(), connectionGrace: 40, reconnectWait: 0, timeouts: [BackgroundTasks.assistantEvent: 5])
        let delivered = expectation(description: "delivered")
        var received: ActionRequest?
        let timers = ChatTimers(url: nil, journal: journal(), deliver: ChatTimers.telegram(broker))
        timers.start()
        XCTAssertFalse(ChatTimers.telegram(broker)(["chat": "1-9", "text": "x"]), "nothing is posted while Telegram is away")
        _ = try timers.set(seconds: 1, message: "⏰ time", chat: "1-9").get()
        DispatchQueue.global().asyncAfter(deadline: .now() + 2.5) {
            while let request = broker.next(wait: 8) {
                received = request
                _ = broker.complete(id: request.id, result: .success(Data("{}".utf8)))
                delivered.fulfill()
                return
            }
        }
        wait(for: [delivered], timeout: 15)
        XCTAssertEqual(received?.action, BackgroundTasks.assistantEvent)
        let params = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(received?.paramsJSON)) as? [String: Any])
        XCTAssertEqual(params["chat"] as? String, "1-9")
        XCTAssertEqual(params["text"] as? String, "⏰ time")
        let settled = expectation(description: "settled")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { settled.fulfill() }
        wait(for: [settled], timeout: 2)
        XCTAssertTrue(timers.all.isEmpty)
    }
}
