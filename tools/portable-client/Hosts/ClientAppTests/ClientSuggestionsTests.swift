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
        let s = sample.app.screens[ClientSuggestions.name]
        for n in ["region", "field", "placing", "stage", "kind", "dismissed", "width"] { print("DBG", n, s?.value(n).text ?? "-") }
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

    func testStickersComeForASingleEmoji() throws {
        let sample = try open("Design Review", "🦆")
        XCTAssertEqual(rows(sample).first?["kind"], "stickerRow")
        XCTAssertEqual(rows(sample).first?["cells"]?.asList?.count, 1)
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

    func testPeopleAreOrderedByTheirLastMessage() {
        let peers = ClientSample.people.map(\.peer) as [Peer]
        XCTAssertEqual(ClientSuggestions.ordered(peers, by: [peers[2].id, peers[0].id]).prefix(2).map(\.id), [peers[2].id, peers[0].id])
        XCTAssertTrue(ClientSuggestions.matches(peers[0], ""))
    }
}
