import ChatPollRules
@testable import ClientApp
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientInteractionsTests: XCTestCase {
    private func open() throws -> SampleApp {
        let sample = try SampleApp(self)
        try sample.tap("settings-close")
        XCTAssertEqual(sample.app.screens["chats"]?.send("open", [.string("chat-\(ClientSample.trip.toInt64())")]), true)
        try sample.settle("messages") { sample.app.screens["history"]?.count("rows") ?? 0 > 7 }
        return sample
    }

    private func message(_ id: Int32, _ sample: SampleApp) throws -> Message {
        let place = MessageId(peerId: ClientSample.trip, namespace: Namespaces.Message.Cloud, id: id)
        return try XCTUnwrap(first(sample.account.postbox.transaction { $0.getMessage(place) }) ?? nil)
    }

    private func press(_ title: String, _ id: Int32, _ sample: SampleApp) throws {
        let key = Int(try message(id, sample).stableId), history = try XCTUnwrap(sample.app.screens["history"])
        let titles = try XCTUnwrap(history.value("ix").fields?[String(key)]?.fields?["aa"]?.asList)
        let index = try XCTUnwrap(titles.firstIndex(of: .string(title)), "\(titles)")
        XCTAssertEqual(history.emitted?("drawnRow", [.int(key), "action", .int(index)]), true)
    }

    private func poll(_ id: Int32, _ sample: SampleApp) throws -> ChatPollRules {
        ChatPollRules(try XCTUnwrap(try message(id, sample).media.first as? TelegramMediaPoll))
    }

    func testVoteShowsResultsAndCanBeRetracted() throws {
        let sample = try open()
        try press("Saturday morning", 3, sample)
        try sample.settle("vote") { try! poll(3, sample).isVoted }
        XCTAssertEqual(try poll(3, sample).total, 12)
        XCTAssertEqual(try poll(3, sample).options[1].mark, .chosen)
        let history = try XCTUnwrap(sample.app.screens["history"]), key = Int(try message(3, sample).stableId)
        XCTAssertEqual(history.emitted?("drawnRow", [.int(key), "menu"]), true)
        try sample.pick(sample.app.strings.localized("Chat.Poll.Unvote"))
        try sample.settle("retracted") { try! !poll(3, sample).isVoted }
        XCTAssertEqual(try poll(3, sample).total, 11)
    }

    func testPollIsNamedByItsKindAndTotal() throws {
        let labels = try SamplePeers.labels()
        func name(_ votes: Int32, quiz: Int? = nil, isPublic: Bool = true, closed: Bool = false) -> [String] {
            let rules = ChatPollRules(ClientSample.poll(1, "Question", [("One", votes)], quiz: quiz, isPublic: isPublic, closed: closed))
            return [labels.kind(rules), labels.votes(rules)]
        }
        XCTAssertEqual(name(0), [labels.text("Chat.Poll.Type.Public"), labels.text("Chat.Poll.TotalVotesEmpty")])
        XCTAssertEqual(name(0, isPublic: false), [labels.text("Chat.Poll.Type.Anonymous"), labels.text("Chat.Poll.TotalVotesEmpty")])
        XCTAssertEqual(name(0, quiz: 0), [labels.text("Chat.Poll.Type.Quiz"), labels.text("Chat.Quiz.TotalVotesEmpty")])
        XCTAssertEqual(name(0, quiz: 0, isPublic: false, closed: true), [labels.text("Chat.Poll.Type.Closed"), labels.text("Chat.Quiz.TotalVotesResultEmpty")])
        XCTAssertEqual(name(0, quiz: 0, isPublic: false).first, labels.text("Chat.Poll.Type.AnonymousQuiz"))
        XCTAssertTrue(name(5)[1].contains("5"))
        XCTAssertTrue(name(5, quiz: 0)[1].contains("5"))
        XCTAssertNotEqual(name(5)[1], name(5, quiz: 0)[1])
    }

    func testSeveralAnswersNeedTheVoteButton() throws {
        let sample = try open()
        try press("Firewood", 4, sample)
        try press("A kayak", 4, sample)
        sample.draw(3)
        XCTAssertFalse(try poll(4, sample).isVoted)
        try press(sample.app.strings.localized("Chat.Poll.SubmitVote"), 4, sample)
        try sample.settle("votes") { try! poll(4, sample).isVoted }
        XCTAssertEqual(try poll(4, sample).options.map(\.isSelected), [true, false, true])
    }

    func testReactionIsToggledFromTheChipAndTheMenu() throws {
        let sample = try open(), history = try XCTUnwrap(sample.app.screens["history"]), key = Int(try message(1, sample).stableId)
        func chosen() -> [MessageReaction.Reaction] { (try? message(1, sample))?.effectiveReactions(isTags: false)?.filter(\.isSelected).map(\.value) ?? [] }
        XCTAssertEqual(chosen(), [.builtin("❤")])
        XCTAssertEqual(history.emitted?("drawnReaction", [.int(key), "👍", "tap"]), true)
        try sample.settle("like") { chosen() == [.builtin("👍")] }
        XCTAssertEqual(history.emitted?("drawnRow", [.int(key), "menu"]), true)
        try sample.tap("reaction-🔥")
        try sample.settle("fire") { chosen() == [.builtin("🔥")] }
        XCTAssertEqual(sample.app.window?.value("menu"), .null)
    }

    func testButtonsAnswer() throws {
        let sample = try open()
        try press("Check in", 7, sample)
        try sample.settle("toast") { sample.app.window?.value("toast").asString == "You are checked in" }
        try press("Cancel trip", 7, sample)
        try sample.settle("alert") { sample.dialog == "The trip can be cancelled until Friday." }
        try sample.tap("dialog-ok")
        try press("Ask here", 7, sample)
        try sample.settle("query") { sample.app.window?.value("draft").asString == "@trip_guide_sample weather" }
    }

    func testReplyKeyboardSendsItsTextAndCloses() throws {
        let sample = try open(), keyboard = try XCTUnwrap(sample.app.screens["keyboard"])
        func shown() -> Bool { sample.app.window?.value("keyboard").fields?["shown"] == .bool(true) }
        XCTAssertEqual(shown(), true)
        try sample.settle("keys") { keyboard.value("kb").fields?["revision"]?.asString?.isEmpty == false }
        let revision = try XCTUnwrap(keyboard.value("kb").fields?["revision"])
        XCTAssertEqual(keyboard.emitted?("partKeyboardPress", ["", 0, 0, "old"]), false)
        XCTAssertEqual(keyboard.emitted?("partKeyboardPress", ["", 0, 0, revision]), true)
        try sample.settle("closed") { !shown() }
        try sample.settle("sent") { sample.app.screens["history"]?.count("rows") ?? 0 > 8 }
        try sample.tap("keyboard-toggle")
        try sample.settle("reopened") { shown() }
    }
}
