import ChatPollRules
@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientPollsTests: XCTestCase {
    private func draft(_ changes: [String: Value] = [:]) -> Value {
        let options: Value = [["id": "opt_1", "text": " Yes ", "entities": [], "selected": false], ["id": "opt_2", "text": "", "entities": [], "selected": false], ["id": "opt_3", "text": "No", "entities": [], "selected": true]]
        let fields: [String: Value] = ["question": "Lunch? ", "questionEntities": [], "description": "By the lake", "descriptionEntities": [["type": "bold", "offset": 0, "length": 2]], "options": options, "mode": "normal", "isAnonymous": true]
        return .record(LoomRecord(fields.merging(changes) { $1 }))
    }

    private func sent(_ draft: Value) throws -> (text: String, attributes: [MessageAttribute], poll: TelegramMediaPoll, threadId: Int64?, reply: MessageId?) {
        let own = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1)), reply = MessageId(peerId: own, namespace: Namespaces.Message.Cloud, id: 7)
        guard case let .message(text, attributes, _, media, threadId, replyTo, _, _, _, _) = ClientPolls.message(draft, account: own, threadId: 5, reply: reply) else { throw Failure("no message") }
        return (text, attributes, try XCTUnwrap(media?.media as? TelegramMediaPoll), threadId, replyTo?.messageId)
    }

    func testDraftBecomesAnAnonymousPoll() throws {
        let message = try sent(draft())
        XCTAssertEqual(message.text, "By the lake")
        XCTAssertEqual((message.attributes.first as? TextEntitiesMessageAttribute)?.entities, [MessageTextEntity(range: 0 ..< 2, type: .Bold)])
        XCTAssertEqual(message.threadId, 5)
        XCTAssertEqual(message.reply?.id, 7)
        XCTAssertEqual(message.poll.text, "Lunch?")
        XCTAssertEqual(message.poll.options.map(\.text), ["Yes", "No"])
        XCTAssertEqual(message.poll.publicity, .anonymous)
        XCTAssertEqual(message.poll.kind, .poll(multipleAnswers: false))
        XCTAssertTrue(message.poll.revotingDisabled)
        XCTAssertNil(message.poll.deadlineTimeout)
        XCTAssertNil(message.poll.results.solution)
    }

    func testEverySettingReachesThePoll() throws {
        let quiz = try sent(draft(["mode": "quiz", "isAnonymous": false, "explanation": "Because", "limitDuration": true, "deadlineTimeout": 3600, "hideResults": true, "shuffleOptions": true, "allowRevoting": true])).poll
        XCTAssertEqual(quiz.kind, .quiz(multipleAnswers: false))
        XCTAssertEqual(quiz.publicity, .public)
        XCTAssertEqual(quiz.correctAnswers, [quiz.options[1].opaqueIdentifier])
        XCTAssertEqual(quiz.results.solution?.text, "Because")
        XCTAssertEqual(quiz.deadlineTimeout, 3600)
        XCTAssertTrue(quiz.hideResultsUntilClose && quiz.shuffleAnswers && !quiz.revotingDisabled)

        let channel = try sent(draft(["mode": "multiple", "restrictToSubscribers": true, "limitByCountry": true, "countries": ["DE", "PT"]])).poll
        XCTAssertEqual(channel.kind, .poll(multipleAnswers: true))
        XCTAssertTrue(channel.restrictToSubscribers)
        XCTAssertEqual(channel.countries, ["DE", "PT"])
        XCTAssertEqual(try sent(draft(["countries": ["DE"]])).poll.countries, [])
    }

    func testOnlyPublicPollsWithVotesOfferTheirVoters() {
        func offers(chosen: Set<Int> = [], closed: Bool = false, isPublic: Bool = true, votes: Int32 = 3) -> Bool {
            ChatPollRules(ClientSample.poll(1, "Question", [("One", votes), ("Two", 0)], isPublic: isPublic, chosen: chosen, closed: closed)).showsVoters
        }
        XCTAssertFalse(offers())
        XCTAssertTrue(offers(chosen: [0]))
        XCTAssertTrue(offers(closed: true))
        XCTAssertFalse(offers(closed: true, votes: 0))
        XCTAssertFalse(offers(chosen: [0], closed: true, isPublic: false))
    }

    private func open(_ peer: PeerId = ClientSample.trip, isEmpty: Bool = false) throws -> SampleApp {
        let sample = try SampleApp(self, opensSettings: false)
        try sample.settle("chats") { !sample.chats.isEmpty }
        XCTAssertEqual(sample.app.screens["chats"]?.send("open", [.string("chat-\(peer.toInt64())")]), true)
        try sample.settle("messages") { sample.history?.place.peerId == peer && (isEmpty || sample.app.screens["history"]?.count("rows") ?? 0 > 0) }
        return sample
    }

    private func menu(_ sample: SampleApp) throws -> [String] {
        _ = sample.app.window?.emitted?("attach", [])
        try sample.settle("attach menu") { sample.app.window?.value("menu").asList?.isEmpty == false }
        return sample.app.window?.value("menu").asList?.compactMap { $0.fields?["title"]?.asString } ?? []
    }

    private func compose(_ sample: SampleApp) throws -> Screen {
        XCTAssertEqual(try menu(sample), ["Photo", "File", "Poll"])
        try sample.pick("Poll")
        try sample.settle("new poll") { sample.sheet == "New Poll" }
        return try XCTUnwrap(sample.app.screens["modal"])
    }

    private func polls(_ sample: SampleApp) throws -> [Message] {
        let trip = ClientSample.trip
        let all = first(sample.account.postbox.transaction { transaction -> [Message] in
            var found: [Message] = []
            transaction.scanTopMessages(peerId: trip, namespace: Namespaces.Message.Local, limit: 20) { found.append($0); return true }
            return found
        })
        return (all ?? []).filter { ($0.media.first as? TelegramMediaPoll) != nil }
    }

    func testMenuFollowsTheRulesOfTheChat() throws {
        let person = try open(ClientSample.people[0].peer.id)
        XCTAssertEqual(try menu(person), ["Photo", "File"])
        let saved = try open(person.account.peerId, isEmpty: true)
        XCTAssertEqual(try menu(saved), ["Photo", "File", "Poll"])
    }

    func testWrittenPollIsSentOnce() throws {
        let sample = try open(), screen = try compose(sample)
        XCTAssertEqual(sample.app.window?.value("modal").fields?["enabled"], false)
        for (id, text) in [("question", "Who brings the tent?"), ("opt_1", "Mira"), ("opt_2", "Tomas")] {
            try sample.tap(id)
            sample.type(text)
            sample.draw(2)
        }
        try sample.settle("enabled button") { sample.app.window?.value("modal").fields?["enabled"] == true }
        _ = screen.send("open", ["showWhoVoted"])
        (0 ..< 3).forEach { _ in _ = sample.app.window?.emitted?("modalPrimary", []) }
        try sample.settle("closed page") { sample.sheet.isEmpty }
        try sample.settle("sent poll") { try! !polls(sample).isEmpty }
        sample.draw(5)
        let sent = try polls(sample)
        XCTAssertEqual(sent.count, 1)
        let poll = try XCTUnwrap(sent.first?.media.first as? TelegramMediaPoll)
        XCTAssertEqual(poll.text, "Who brings the tent?")
        XCTAssertEqual(poll.options.map(\.text), ["Mira", "Tomas"])
        XCTAssertEqual(poll.publicity, .public)
    }

    func testClosingAsksOnlyWhenSomethingIsWritten() throws {
        let sample = try open()
        _ = try compose(sample)
        try sample.tap("modal.left")
        try sample.settle("closed empty page") { sample.sheet.isEmpty }
        let screen = try compose(sample)
        XCTAssertTrue(screen.focus(on: "question"))
        sample.type("Half a question")
        sample.draw(2)
        try sample.tap("modal.left")
        try sample.settle("question") { !sample.dialog.isEmpty }
        XCTAssertEqual(sample.sheet, "New Poll")
        try sample.tap("primary")
        try sample.settle("discarded page") { sample.sheet.isEmpty }
        XCTAssertTrue(try polls(sample).isEmpty)
    }

    func testDeadlineIsPickedOnTheAppsOwnPage() throws {
        let sample = try open(), screen = try compose(sample)
        _ = screen.send("open", ["limitDuration"])
        _ = screen.send("deadlinePicked", ["custom"])
        try sample.settle("date page") { sample.sheet == "Deadline" || sample.app.screens["modal"] !== screen }
        let picker = try XCTUnwrap(sample.app.screens["modal"])
        try sample.settle("moment") { picker.value("moment").asDouble ?? 0 > 0 }
        _ = sample.app.window?.emitted?("modalPrimary", [])
        try sample.settle("poll page") { sample.app.screens["modal"] === screen }
        let picked = try XCTUnwrap(screen.value("deadlineDate").asDouble)
        XCTAssertEqual(picked, Date().timeIntervalSince1970 + 86400, accuracy: 120)
    }

    func testVotersArePagedAndOpenAProfile() throws {
        let sample = try open(), history = try XCTUnwrap(sample.app.screens["history"])
        let key = try XCTUnwrap(first(sample.account.postbox.transaction { transaction in
            transaction.getMessage(MessageId(peerId: ClientSample.trip, namespace: Namespaces.Message.Cloud, id: 5)).map { Int($0.stableId) }
        }) ?? nil)
        let titles = try XCTUnwrap(history.value("ix").fields?[String(key)]?.fields?["aa"]?.asList)
        let index = try XCTUnwrap(titles.firstIndex(of: "View Votes (11)"), "\(titles)")
        XCTAssertEqual(history.emitted?("drawnRow", [.int(key), "action", .int(index)]), true)
        try sample.settle("results") { sample.sheet == "Poll Results" }
        let screen = try XCTUnwrap(sample.app.screens["modal"]), option = Data([0]).base64EncodedString()
        func voters() -> Int { screen.value("data").fields?["pages"]?.fields?[option]?.fields?["voters"]?.asList?.count ?? 0 }
        try sample.settle("first page") { voters() == 5 }
        _ = screen.send("moreVoters", [.string(option)])
        try sample.settle("all voters") { voters() == 8 }
        try sample.tap("Marco Rossi")
        try sample.settle("profile") { sample.sheet.isEmpty && sample.page != nil }
        try sample.settle("name") { sample.texts().contains("Marco Rossi") }
    }
}
