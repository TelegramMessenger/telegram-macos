@testable import ClientApp
import ClientTestSupport
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientSuggestionsTests: XCTestCase {
    private func open(_ chat: String, _ text: String) throws -> SampleApp {
        let sample = try SampleApp(self, opensSettings: false)
        try sample.chat(chat)
        try sample.settle("history") { sample.history != nil }
        sample.draw(5)
        sample.type(text)
        try sample.settle("suggestions") { self.height(sample) > 0 }
        sample.draw(5)
        return sample
    }

    private func height(_ sample: SampleApp) -> Double { sample.app.window?.value("suggestions").asDouble ?? 0 }
    private func rows(_ sample: SampleApp) -> [[String: Value]] { sample.app.screens[ClientSuggestions.name]?.value("rows").asList?.compactMap(\.fields) ?? [] }
    private func draft(_ sample: SampleApp) -> String { sample.app.window?.value("draft").asString ?? "" }

    func testMembersComeByTheirLastMessageAndFillTheList() throws {
        let sample = try open("Design Review", "@")
        XCTAssertEqual(rows(sample).first?["title"], "Oskar Holm")
        XCTAssertEqual(height(sample), rows(sample).reduce(20) { $0 + ($1["height"]?.asDouble ?? 0) })
        sample.type("to")
        try sample.settle("one member") { self.rows(sample).count == 1 }
        XCTAssertEqual(rows(sample).first?["title"], "Tomas Berg")
    }

    func testAMentionWithoutAUsernameKeepsThePerson() throws {
        let sample = try open("Design Review", "ask @tom")
        sample.press("enter")
        sample.draw(3)
        XCTAssertEqual(draft(sample), "ask Tomas ")
        XCTAssertEqual(height(sample), 0)
        let entities = sample.app.main?.composer.input.formatted.entities
        guard case let .TextMention(id)? = entities?.first?.type else { return XCTFail("\(String(describing: entities))") }
        XCTAssertEqual(entities?.first?.range, 4 ..< 9)
        XCTAssertEqual(id, ClientSample.people.first { $0.peer.firstName == "Tomas" }?.peer.id)
    }

    func testAClickOnAMemberPutsTheMentionIn() throws {
        let sample = try open("Design Review", "@")
        try sample.tap("Ada Park")
        sample.draw(3)
        XCTAssertEqual(draft(sample), "Ada ")
        sample.type("hi")
        sample.draw(3)
        XCTAssertEqual(draft(sample), "Ada hi")
        XCTAssertEqual(sample.app.main?.composer.input.formatted.entities.map(\.range), [0 ..< 3])
    }

    func testACommandIsSentAtOnceAndTabOnlyCompletesIt() throws {
        let sample = try open("Lake Weekend", "/w")
        XCTAssertEqual(rows(sample).compactMap { $0["command"]?.asString }, ["weather", "wake"])
        _ = sample.app.main?.suggests("tab")
        sample.draw(3)
        XCTAssertEqual(draft(sample), "/weather ")
    }

    func testAWordBringsEmojiAndReturnStillSends() throws {
        let sample = try open("Design Review", "smil")
        XCTAssertEqual(rows(sample).first?["plainEmoji"]?.asList?.first?.fields?["text"], "😀")
        XCTAssertFalse(sample.app.main?.suggestions?.key("enter") == true)
        sample.press("down")
        sample.press("enter")
        sample.draw(3)
        XCTAssertEqual(draft(sample), "😀")
    }

    func testAStickerForASingleEmojiIsSentInstead() throws {
        let sample = try open("Design Review", "🦆")
        let main = try XCTUnwrap(sample.app.main), peer = try XCTUnwrap(sample.history?.place.peerId)
        func stored() -> String? { (first(main.engine.peers.getOpaqueChatInterfaceState(peerId: peer, threadId: nil)) ?? nil)?.synchronizeableInputState?.text }
        main.draftStore.finish()
        XCTAssertEqual(stored(), "🦆")
        XCTAssertEqual(rows(sample).first?["kind"], "stickerRow")
        XCTAssertEqual(rows(sample).first?["cells"]?.asList?.count, 1)
        sample.press("down")
        sample.press("right")
        sample.press("enter")
        sample.draw(3)
        XCTAssertEqual(draft(sample), "")
        try sample.settle("the sent sticker") { sample.history?.authors.first == sample.account.peerId }
        main.draftStore.finish()
        XCTAssertNil(stored())
    }

    func testAClickOnAnEmojiPutsItInTheMiddleOfTheText() throws {
        let sample = try open("Design Review", "one :fire")
        try sample.tap("🔥")
        sample.draw(3)
        XCTAssertEqual(draft(sample), "one 🔥")
        sample.type("!")
        sample.draw(3)
        XCTAssertEqual(draft(sample), "one 🔥!")
    }

    func testAUsedHashtagIsOfferedAgain() throws {
        let sample = try SampleApp(self, opensSettings: false)
        try sample.chat("Design Review")
        try sample.settle("history") { sample.history != nil }
        sample.draw(5)
        sample.type("see #weekend")
        sample.press("enter")
        sample.draw(5)
        sample.type("#we")
        try sample.settle("hashtags") { self.rows(sample).first?["hashtag"] == "weekend" }
        XCTAssertFalse(sample.app.main?.suggestions?.key("enter") == true)
        sample.press("down")
        sample.press("enter")
        sample.draw(3)
        XCTAssertEqual(draft(sample), "#weekend ")
    }

    func testTheListFollowsTheWidthOfTheWindow() throws {
        let sample = try open("Design Review", "@"), before = sample.app.screens[ClientSuggestions.name]?.value("width").asDouble ?? 0
        sample.size.width -= 200
        try sample.settle("the new width") { sample.app.screens[ClientSuggestions.name]?.value("width").asDouble == before - 200 }
    }

    func testEscapeClosesTheListUntilTheTextChanges() throws {
        let sample = try open("Design Review", "@")
        XCTAssertTrue(sample.app.main?.suggests("escape") == true)
        sample.draw(3)
        XCTAssertEqual(height(sample), 0)
        XCTAssertEqual(draft(sample), "@")
        sample.type("a")
        try sample.settle("the list again") { self.height(sample) > 0 }
    }

    func testOnlyRealHashtagsAreMarked() {
        func tags(_ text: String, _ entities: [MessageTextEntity] = []) -> [String] {
            ClientFormatting.tagged(ClientFormattedText(text: text, entities: entities)).entities.filter { $0.type == .Hashtag }.map { (text as NSString).substring(with: NSRange($0.range)) }
        }
        XCTAssertEqual(tags("#lake and #погода_2, not #42, a#b or https://t.me/#x"), ["#lake", "#погода_2"])
        XCTAssertEqual(tags("run #lake", [MessageTextEntity(range: 0 ..< 9, type: .Code)]), [])
    }

    func testPeopleAreOrderedByTheirLastMessage() {
        let peers = ClientSample.people.map(\.peer) as [Peer]
        XCTAssertEqual(ClientSuggestions.ordered(peers, by: [peers[2].id, peers[0].id]).prefix(2).map(\.id), [peers[2].id, peers[0].id])
        XCTAssertTrue(ClientSuggestions.matches(peers[0], ""))
    }
}
