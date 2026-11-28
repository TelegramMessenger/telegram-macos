import XCTest
@testable import HarnessCore

final class MissionsTests: XCTestCase {
    private final class Clock {
        var date = Date(timeIntervalSince1970: 1_800_000_000)
    }

    private final class Box<T> {
        private let lock = NSLock()
        private var items: [T] = []

        func add(_ item: T) {
            lock.lock()
            items.append(item)
            lock.unlock()
        }

        var all: [T] {
            lock.lock()
            defer { lock.unlock() }
            return items
        }
    }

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

    private func call(_ handler: TaskToolHandler, _ tool: String, _ body: [String: Any]) -> [String: Any] {
        return handler.call(tool, body: try! JSONSerialization.data(withJSONObject: body)).body
    }

    func testMissionKeepsContactsOffersAndALog() throws {
        let clock = Clock()
        let missions = Missions(url: nil, journal: Journal(url: nil), now: { clock.date })
        guard case .failure = missions.create(title: "x", goal: "y", kind: nil, chat: nil) else {
            return XCTFail("a mission needs a chat")
        }
        let mission = try missions.create(title: "Lisbon hotel", goal: "2 nights 12-14 May under 150 EUR", kind: "booking", chat: "42").get()
        XCTAssertEqual(mission.autonomy, .draft)
        XCTAssertEqual(mission.kind, "booking")
        _ = try missions.contact(mission.id, .init(name: "Hotel Avenida", channel: "email", address: "info@avenida.example")).get()
        let contacted = try missions.contact(mission.id, .init(name: "hotel avenida", contacted: true, followUpMinutes: 1440, followUp: "ask again politely")).get()
        XCTAssertEqual(contacted.contacts.count, 1, "found by name, any case")
        XCTAssertEqual(contacted.contacts[0].status, "contacted")
        XCTAssertEqual(contacted.contacts[0].followUpAt, clock.date.addingTimeInterval(86400))
        let offered = try missions.contact(mission.id, .init(name: "Hotel Avenida", status: "offer", offer: "290 EUR total, free cancellation until 10 May")).get()
        XCTAssertEqual(offered.contacts[0].offer, "290 EUR total, free cancellation until 10 May")
        let replied = try missions.contact(mission.id, .init(name: "Hotel Avenida", status: "replied")).get()
        XCTAssertNil(replied.contacts[0].followUpAt, "a reply stops the follow-up")
        guard case let .failure(bad) = missions.contact(mission.id, .init(name: "X", status: "maybe")) else {
            return XCTFail("unknown statuses are refused")
        }
        XCTAssertTrue(bad.message.contains("status is one of"))
        let done = try missions.update(mission.id, status: "done", note: "Booked, confirmation 7781").get()
        XCTAssertEqual(done.status, .done)
        XCTAssertTrue(done.events.contains { $0.text.contains("confirmation 7781") })
        XCTAssertTrue(done.events.contains { $0.text.contains("contacted → offer") })
        XCTAssertTrue((done.json["safety"] as? String)?.contains("show_review") == true)
        XCTAssertEqual((done.summary["by_status"] as? [String: Int])?["replied"], 1)
    }

    func testFollowUpsTheAgentReArmsDuringTheWakeStillCountTowardTheCap() throws {
        let clock = Clock()
        let missions = Missions(url: nil, journal: Journal(url: nil), now: { clock.date })
        let runs = Box<(String, String)>()
        var missionId = 0
        missions.run = { key, prompt in
            runs.add((key, prompt))
            _ = missions.contact(missionId, .init(name: "Avenida", contacted: true, followUpMinutes: 60))
            return .success("NO_REPLY")
        }
        missions.deliver = { _, _ in true }
        let mission = try missions.create(title: "Lisbon hotel", goal: "a room", kind: "booking", chat: "42-3").get()
        missionId = mission.id
        _ = try missions.contact(mission.id, .init(name: "Avenida", contacted: true, followUpMinutes: 60)).get()
        for wake in 1 ... Missions.maximumFollowUps + 1 {
            clock.date = clock.date.addingTimeInterval(3601)
            missions.tick()
            XCTAssertTrue(waitFor { runs.all.count == wake })
            XCTAssertTrue(waitFor { missions.mission(mission.id)?.contacts.first?.followUps == wake })
        }
        XCTAssertTrue(runs.all.last?.1.contains("stop chasing them") == true, "the cap is reached even though every wake set the next follow-up")
        _ = try missions.contact(mission.id, .init(name: "Avenida", status: "replied", followUpMinutes: 60)).get()
        XCTAssertNil(missions.mission(mission.id)?.contacts.first?.followUps, "an answer starts the count again")
        clock.date = clock.date.addingTimeInterval(3601)
        missions.tick()
        XCTAssertTrue(waitFor { missions.mission(mission.id)?.contacts.first?.followUps == 1 }, "a contact who answered once and went quiet is counted again")
    }

    func testANegotiationThatKeepsGoingIsNotCountedAsChasing() throws {
        let clock = Clock()
        let missions = Missions(url: nil, journal: Journal(url: nil), now: { clock.date })
        let runs = Box<(String, String)>()
        var missionId = 0
        var round = 0
        missions.run = { key, prompt in
            runs.add((key, prompt))
            round += 1
            _ = missions.contact(missionId, .init(name: "Avenida", status: "negotiating", offer: "room at \(300 - round * 10) EUR", followUpMinutes: 60))
            return .success("NO_REPLY")
        }
        missions.deliver = { _, _ in true }
        let mission = try missions.create(title: "Lisbon hotel", goal: "a room", kind: "booking", chat: "42-3").get()
        missionId = mission.id
        _ = try missions.contact(mission.id, .init(name: "Avenida", status: "negotiating", followUpMinutes: 60)).get()
        for wake in 1 ... Missions.maximumFollowUps + 1 {
            clock.date = clock.date.addingTimeInterval(3601)
            missions.tick()
            XCTAssertTrue(waitFor { runs.all.count == wake })
        }
        XCTAssertFalse(runs.all.contains { $0.1.contains("stop chasing them") }, "a contact who keeps making offers is answering")
    }

    func testFollowUpWakesTheMissionSessionOnceAndPostsOnlyUsefulReplies() throws {
        let clock = Clock()
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        let concierge = try agents.create(name: "Concierge", instructions: "Handle travel.").get()
        let missions = Missions(url: nil, journal: Journal(url: nil), now: { clock.date })
        missions.agents = agents
        let runs = Box<(String, String)>()
        let posts = Box<(String, String)>()
        var answer = "Avenida answered: 280 EUR. Want me to book?"
        missions.run = { key, prompt in
            runs.add((key, prompt))
            return .success(answer)
        }
        missions.deliver = { chat, text in
            posts.add((chat, text))
            return true
        }
        let mission = try missions.create(title: "Lisbon hotel", goal: "a room", kind: "booking", chat: "42-3", agent: concierge.id).get()
        _ = try missions.contact(mission.id, .init(name: "Avenida", contacted: true, followUpMinutes: 60)).get()
        missions.tick()
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertTrue(runs.all.isEmpty, "not due yet")
        clock.date = clock.date.addingTimeInterval(3601)
        missions.tick()
        missions.tick()
        XCTAssertTrue(waitFor { posts.all.count == 1 })
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(runs.all.count, 1, "a due follow-up runs once")
        XCTAssertEqual(runs.all.first?.0, mission.sessionKey)
        XCTAssertTrue(runs.all.first?.1.contains("You are \"Concierge\"") == true)
        XCTAssertTrue(runs.all.first?.1.contains("Follow-up due for Avenida") == true)
        XCTAssertTrue(runs.all.first?.1.contains("mission_get with id \(mission.id)") == true)
        XCTAssertEqual(posts.all.first?.0, "42-3")
        XCTAssertTrue(posts.all.first?.1.contains("280 EUR") == true)
        XCTAssertEqual(missions.mission(mission.id)?.contacts.first?.followUps, 1)
        XCTAssertNil(missions.mission(mission.id)?.contacts.first?.followUpAt)
        XCTAssertEqual(missions.chat(forSession: mission.sessionKey), "42-3")

        answer = "NO_REPLY"
        _ = try missions.contact(mission.id, .init(name: "Avenida", followUpMinutes: 1)).get()
        clock.date = clock.date.addingTimeInterval(61)
        missions.tick()
        XCTAssertTrue(waitFor { runs.all.count == 2 })
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(posts.all.count, 1, "silent follow-ups post nothing")
    }

    func testFailedFollowUpIsRetriedLaterAndDeadlinesWakeOnce() throws {
        let clock = Clock()
        let missions = Missions(url: nil, journal: Journal(url: nil), now: { clock.date })
        let posts = Box<String>()
        let runs = Box<String>()
        missions.run = { _, prompt in
            runs.add(prompt)
            return .failure(HarnessFailure("the agent isn't running"))
        }
        missions.deliver = { _, text in
            posts.add(text)
            return true
        }
        let mission = try missions.create(title: "Staff", goal: "clean rooms", kind: "staff", chat: "42", deadline: clock.date.addingTimeInterval(7200)).get()
        _ = try missions.contact(mission.id, .init(name: "Anna", status: "assigned", followUpMinutes: 120)).get()
        clock.date = clock.date.addingTimeInterval(7201)
        missions.tick()
        XCTAssertTrue(waitFor { posts.all.count == 1 })
        XCTAssertTrue(runs.all.first?.contains("deadline has passed") == true)
        XCTAssertTrue(posts.all.first?.contains("couldn't run") == true)
        let contact = try XCTUnwrap(missions.mission(mission.id)?.contacts.first)
        XCTAssertEqual(contact.followUpAt, clock.date.addingTimeInterval(1800))
        XCTAssertEqual(contact.followUps ?? 0, 0, "a follow-up that couldn't run isn't counted")
        XCTAssertNotEqual(missions.mission(mission.id)?.deadlineNoted, true, "a deadline wake that failed is tried again")
        XCTAssertEqual(missions.mission(mission.id)?.deadlineRetryAt, clock.date.addingTimeInterval(1800))
        missions.run = { _, prompt in
            runs.add(prompt)
            return .success("NO_REPLY")
        }
        clock.date = clock.date.addingTimeInterval(1801)
        missions.tick()
        XCTAssertTrue(waitFor { runs.all.count == 2 })
        XCTAssertTrue(runs.all[1].contains("deadline has passed"))
        XCTAssertTrue(waitFor { missions.mission(mission.id)?.deadlineNoted == true })
        XCTAssertEqual(missions.mission(mission.id)?.contacts.first?.followUps, 1)
        clock.date = clock.date.addingTimeInterval(7200)
        missions.tick()
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(runs.all.count, 2, "once it ran, the deadline wakes no more")
    }

    func testADeadlineMovedDuringItsWakeStillWakesTheMission() throws {
        let clock = Clock()
        let missions = Missions(url: nil, journal: Journal(url: nil), now: { clock.date })
        let runs = Box<String>()
        let mission = try missions.create(title: "Staff", goal: "clean rooms", kind: "staff", chat: "42", deadline: clock.date.addingTimeInterval(3600)).get()
        let later = clock.date.addingTimeInterval(3600 * 5)
        missions.run = { _, prompt in
            runs.add(prompt)
            if runs.all.count == 1 {
                _ = missions.update(mission.id, deadline: later)
            }
            return .success("NO_REPLY")
        }
        missions.deliver = { _, _ in true }
        clock.date = clock.date.addingTimeInterval(3601)
        missions.tick()
        XCTAssertTrue(waitFor { runs.all.count == 1 })
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertNotEqual(missions.mission(mission.id)?.deadlineNoted, true, "the deadline the agent set during the wake is still ahead")
        clock.date = later.addingTimeInterval(1)
        missions.tick()
        XCTAssertTrue(waitFor { runs.all.count == 2 }, "the new deadline wakes the mission")
        XCTAssertTrue(runs.all.last?.contains("deadline has passed") == true)
    }

    func testFollowUpsThatKeepFailingPauseInsteadOfPostingForever() throws {
        let clock = Clock()
        let missions = Missions(url: nil, journal: Journal(url: nil), now: { clock.date })
        let posts = Box<String>()
        let runs = Box<String>()
        missions.run = { _, prompt in
            runs.add(prompt)
            return .failure(HarnessFailure("the model key was rejected"))
        }
        missions.deliver = { _, text in
            posts.add(text)
            return true
        }
        let mission = try missions.create(title: "Staff", goal: "clean rooms", kind: "staff", chat: "42").get()
        _ = try missions.contact(mission.id, .init(name: "Anna", status: "assigned", followUpMinutes: 10)).get()
        for attempt in 1 ... 6 {
            clock.date = clock.date.addingTimeInterval(Missions.wakeRetryDelay + 601)
            missions.tick()
            if attempt <= Missions.maximumFailedWakes {
                XCTAssertTrue(waitFor { runs.all.count == attempt }, "attempt \(attempt)")
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        XCTAssertEqual(runs.all.count, Missions.maximumFailedWakes, "after three failed wakes the mission stops waking")
        XCTAssertEqual(posts.all.count, 2, "one note on the first failure and one when follow-ups pause")
        XCTAssertTrue(posts.all.last?.contains("paused") == true)
        XCTAssertNil(missions.mission(mission.id)?.contacts.first?.followUpAt)
        _ = try missions.contact(mission.id, .init(name: "Anna", status: "assigned", followUpMinutes: 10)).get()
        missions.run = { _, prompt in
            runs.add(prompt)
            return .success("NO_REPLY")
        }
        clock.date = clock.date.addingTimeInterval(601)
        missions.tick()
        XCTAssertTrue(waitFor { runs.all.count == Missions.maximumFailedWakes + 1 }, "a follow-up set again wakes it")
        XCTAssertTrue(waitFor { missions.mission(mission.id)?.failedWakes == nil }, "a wake that runs clears the failure count")
    }

    func testAMissionPickedUpAgainGetsItsRetriesBack() throws {
        let clock = Clock()
        let missions = Missions(url: nil, journal: Journal(url: nil), now: { clock.date })
        let posts = Box<String>()
        let runs = Box<String>()
        missions.run = { _, prompt in
            runs.add(prompt)
            return .failure(HarnessFailure("the VM is restarting"))
        }
        missions.deliver = { _, text in
            posts.add(text)
            return true
        }
        let mission = try missions.create(title: "Staff", goal: "clean rooms", kind: "staff", chat: "42").get()
        _ = try missions.contact(mission.id, .init(name: "Anna", status: "assigned", followUpMinutes: 10)).get()
        for attempt in 1 ... Missions.maximumFailedWakes {
            clock.date = clock.date.addingTimeInterval(Missions.wakeRetryDelay + 601)
            missions.tick()
            XCTAssertTrue(waitFor { runs.all.count == attempt }, "attempt \(attempt)")
            Thread.sleep(forTimeInterval: 0.1)
        }
        XCTAssertTrue(waitFor { posts.all.last?.contains("paused") == true })
        _ = try missions.contact(mission.id, .init(name: "Anna", status: "assigned", followUpMinutes: 10)).get()
        XCTAssertNil(missions.mission(mission.id)?.failedWakes, "picking the mission up again starts its count afresh")
        clock.date = clock.date.addingTimeInterval(601)
        missions.tick()
        XCTAssertTrue(waitFor { runs.all.count == Missions.maximumFailedWakes + 1 })
        XCTAssertTrue(waitFor { posts.all.count == 3 })
        XCTAssertTrue(posts.all.last?.contains("try again") == true, "one passing failure gets a retry, not an instant pause: \(posts.all.last ?? "")")
        XCTAssertNotNil(missions.mission(mission.id)?.contacts.first?.followUpAt, "and the follow-up the agent just set is kept for that retry")
    }

    func testAFollowUpCutOffByAQuitIsStillDueAfterARestart() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("missions-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let clock = Clock()
        let missions = Missions(url: url, journal: Journal(url: nil), now: { clock.date })
        let gate = DispatchSemaphore(value: 0)
        let started = DispatchSemaphore(value: 0)
        missions.run = { _, _ in
            started.signal()
            gate.wait()
            return .success("NO_REPLY")
        }
        missions.deliver = { _, _ in true }
        let mission = try missions.create(title: "Staff", goal: "clean rooms", kind: "staff", chat: "42", deadline: nil).get()
        _ = try missions.contact(mission.id, .init(name: "Anna", status: "assigned", followUpMinutes: 10)).get()
        clock.date = clock.date.addingTimeInterval(601)
        missions.tick()
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        let afterCrash = Missions(url: url, journal: Journal(url: nil), now: { clock.date })
        XCTAssertNotNil(afterCrash.mission(mission.id)?.contacts.first?.followUpAt, "the follow-up isn't marked done before it ran")
        gate.signal()
    }

    func testClosedMissionsDontWakeAndChasingStopsAfterThreeTries() throws {
        let clock = Clock()
        let missions = Missions(url: nil, journal: Journal(url: nil), now: { clock.date })
        let runs = Box<String>()
        missions.run = { _, prompt in
            runs.add(prompt)
            return .success("NO_REPLY")
        }
        let open = try missions.create(title: "Open", goal: "g", kind: nil, chat: "42").get()
        let closed = try missions.create(title: "Closed", goal: "g", kind: nil, chat: "42").get()
        _ = try missions.contact(closed.id, .init(name: "B", followUpMinutes: 1)).get()
        _ = try missions.update(closed.id, status: "cancelled").get()
        XCTAssertNil(missions.mission(closed.id)?.contacts.first?.followUpAt, "closing clears follow-ups")
        for _ in 0 ..< Missions.maximumFollowUps {
            _ = try missions.contact(open.id, .init(name: "A", followUpMinutes: 1)).get()
            clock.date = clock.date.addingTimeInterval(61)
            let before = runs.all.count
            missions.tick()
            XCTAssertTrue(waitFor { runs.all.count == before + 1 })
            Thread.sleep(forTimeInterval: 0.05)
        }
        _ = try missions.contact(open.id, .init(name: "A", followUpMinutes: 1)).get()
        clock.date = clock.date.addingTimeInterval(61)
        missions.tick()
        XCTAssertTrue(waitFor { runs.all.count == Missions.maximumFollowUps + 1 })
        XCTAssertTrue(runs.all.last?.contains("stop chasing them") == true)
        XCTAssertFalse(runs.all.contains { $0.contains("\"Closed\"") })
    }

    func testMissionsSurviveARestart() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("missions-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let clock = Clock()
        let first = Missions(url: url, journal: Journal(url: nil), now: { clock.date })
        let mission = try first.create(title: "Quotes", goal: "three quotes", kind: "outreach", chat: "42", rules: "max 100 EUR").get()
        _ = try first.contact(mission.id, .init(name: "Seller", contacted: true, followUpMinutes: 30)).get()
        let second = Missions(url: url, journal: Journal(url: nil), now: { clock.date })
        let loaded = try XCTUnwrap(second.mission(mission.id))
        XCTAssertEqual(loaded.rules, "max 100 EUR")
        XCTAssertEqual(loaded.contacts.first?.followUpAt, clock.date.addingTimeInterval(1800))
        XCTAssertEqual(loaded, second.all.first)
    }

    func testMissionToolsFromTheChat() throws {
        let missions = Missions(url: nil, journal: Journal(url: nil))
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        _ = try agents.create(name: "Concierge", instructions: "Travel.").get()
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, missions: missions, account: { _ in "42" })
        let created = call(handler, "mission_create", ["title": "Lisbon", "goal": "room for 2", "kind": "booking", "autonomy": "send", "agent": "Concierge", "deadline": "2026-05-10T12:00:00+01:00"])
        let mission = try XCTUnwrap((created["result"] as? [String: Any])?["mission"] as? [String: Any], "\(created)")
        let id = try XCTUnwrap(mission["id"] as? Int)
        XCTAssertEqual(mission["autonomy"] as? String, "send")
        XCTAssertEqual(missions.mission(id)?.chat, "42")
        XCTAssertNotNil(missions.mission(id)?.agent)
        XCTAssertTrue((call(handler, "mission_create", ["title": "x", "goal": "y", "deadline": "tomorrow"])["error"] as? String)?.contains("ISO 8601") == true)
        XCTAssertTrue((call(handler, "mission_create", ["title": "x", "goal": "y", "agent": "Nobody"])["error"] as? String)?.contains("no such agent") == true)
        let contact = call(handler, "mission_contact", ["id": id, "name": "Avenida", "channel": "email", "contacted": true, "follow_up_minutes": 1440])
        XCTAssertEqual(((contact["result"] as? [String: Any])?["contact"] as? [String: Any])?["status"] as? String, "contacted")
        XCTAssertEqual(call(handler, "mission_contact", ["id": "\(id)", "name": "Avenida", "follow_up_minutes": -5])["error"] as? String, "follow_up_minutes is 0 (cancel) to 86400")
        let got = try XCTUnwrap((call(handler, "mission_get", ["id": id])["result"] as? [String: Any])?["mission"] as? [String: Any])
        XCTAssertEqual((got["contacts"] as? [[String: Any]])?.first?["name"] as? String, "Avenida")
        XCTAssertTrue((got["safety"] as? String)?.contains("Never pay") == true)
        XCTAssertEqual(((call(handler, "mission_list", [:])["result"] as? [String: Any])?["missions"] as? [[String: Any]])?.count, 1)
        _ = call(handler, "mission_update", ["id": id, "status": "done"])
        XCTAssertEqual(((call(handler, "mission_list", [:])["result"] as? [String: Any])?["missions"] as? [[String: Any]])?.count, 0)
        XCTAssertEqual(((call(handler, "mission_list", ["status": "all"])["result"] as? [String: Any])?["missions"] as? [[String: Any]])?.count, 1)
        XCTAssertTrue((call(handler, "mission_update", ["id": id, "status": "paused"])["error"] as? String)?.contains("status is one of") == true)
        XCTAssertEqual(call(handler, "mission_get", ["id": 99])["error"] as? String, "no such mission; call mission_list")
        XCTAssertTrue(GuestSkills.skills["missions"]?.contains("name: missions") == true)
        XCTAssertTrue(GuestFiles.soul(config: .default).contains("mcp__tasks__mission_"))
    }
}

final class EvalMissionTests: XCTestCase {
    func testEvaluationMissionsDisappearWhenClosed() throws {
        let missions = Missions(url: nil, journal: Journal(url: nil))
        let chat = EvalChats.chat(run: 1, index: 1)
        let mission = try missions.create(title: "Eval", goal: "test", kind: nil, chat: chat).get()
        _ = try missions.update(mission.id, status: "cancelled").get()
        XCTAssertNil(missions.mission(mission.id))
        let real = try missions.create(title: "Real", goal: "test", kind: nil, chat: "42").get()
        _ = try missions.update(real.id, status: "cancelled").get()
        XCTAssertNotNil(missions.mission(real.id))
    }
}
