@testable import ClientApp
import ClientTestSupport
import Foundation
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientInlineResultsTests: XCTestCase {
    private let bot = PeerId(1), chat = PeerId(2)

    private func open(_ text: String) throws -> SampleApp {
        let sample = try SampleApp(self, opensSettings: false)
        try sample.chat("Design Review")
        try sample.settle("history") { sample.history != nil }
        sample.draw(5)
        sample.type(text)
        try sample.settle("results") { !self.rows(sample).isEmpty }
        sample.draw(5)
        return sample
    }

    private func rows(_ sample: SampleApp) -> [[String: Value]] { sample.app.screens[ClientSuggestions.name]?.value("rows").asList?.compactMap(\.fields) ?? [] }
    private func kinds(_ sample: SampleApp) -> Set<String> { Set(rows(sample).compactMap { $0["kind"]?.asString }) }

    func testPicturesOfABotAreAGridAndAClickSendsOne() throws {
        let sample = try open("@find cat")
        XCTAssertEqual(kinds(sample), ["mediaRow"])
        let cell = try XCTUnwrap(rows(sample).first?["cells"]?.asList?.first?.fields?["id"]?.asString)
        try sample.tap(cell)
        try sample.settle("the sent picture") { sample.history?.authors.first == sample.account.peerId }
        XCTAssertEqual(sample.app.window?.value("draft"), "")
        XCTAssertEqual(sample.app.window?.value("suggestions"), 0)
    }

    func testArticlesAreAListAndReturnSendsTheChosenOne() throws {
        let sample = try open("@find article")
        XCTAssertEqual(kinds(sample), ["inlineResult"])
        XCTAssertEqual(rows(sample).prefix(3).map { $0["fallback"] }, [.null, .null, "Article 3"])
        XCTAssertFalse(sample.app.main?.suggestions?.key("enter") == true)
        sample.press("down")
        sample.press("enter")
        try sample.settle("the sent article") { sample.texts().contains("Article 1") && sample.app.window?.value("draft") == "" }
    }

    func testMoreResultsComeWhileTheListIsScrolled() throws {
        let sample = try open("@find article"), before = rows(sample).count, screen = try XCTUnwrap(sample.app.screens[ClientSuggestions.name])
        let list = try XCTUnwrap(screen.scroller)
        list.scrollOffset.y = list.maxScrollOffset
        try sample.settle("the next page") { self.rows(sample).count > before }
        XCTAssertGreaterThan(screen.scroller?.scrollOffset.y ?? 0, 0)
    }

    func testTheRowAboveTheResultsOpensTheBot() throws {
        let sample = try open("@find ")
        XCTAssertEqual(rows(sample).first?["kind"], "switchPeer")
        try sample.tap("Choose what to search")
        try sample.settle("the chat with the bot") { sample.history?.peerId == ClientSample.inlineBot("find")?.id }
    }

    func testANameThatIsNoBotStaysText() throws {
        let sample = try SampleApp(self, opensSettings: false)
        try sample.chat("Design Review")
        try sample.settle("history") { sample.history != nil }
        sample.draw(5)
        sample.type("@mira hello")
        sample.draw(30)
        XCTAssertEqual(rows(sample).count, 0)
    }

    func testTilesFillTheWidthAndALastOneJoinsTheRowAbove() {
        let results = ClientSample.inline(bot, chat, "cat", "").results
        XCTAssertEqual(ClientInlineResults.tiles(Array(results.prefix(7)), width: 610).map(\.results.count), [6, 1])
        let wide = ClientInlineResults.tiles(Array(results.prefix(4)), width: 299)
        XCTAssertEqual(wide.map(\.widths), [[149, 149], [149, 149]])
        XCTAssertEqual(ClientInlineResults.tiles([], width: 300), [])
        XCTAssertEqual(ClientInlineResults.tiles(results, width: 0), [])
    }

    func testPagesAreJoinedWithoutRepeatsAndEndWithAnEmptyOne() {
        var found = ClientInlineResults(ClientSample.inline(bot, chat, "cat", ""))
        XCTAssertEqual(found.next, "20")
        found.append(ClientSample.inline(bot, chat, "cat", "20"))
        XCTAssertEqual(found.results.map(\.id), (0 ..< 40).map(String.init))
        found.append(ClientSample.inline(bot, chat, "cat", "20"))
        XCTAssertEqual(found.results.count, 40)
        XCTAssertNil(found.next)
    }

    func testABanOnInlineResultsIsNoticed() {
        let group = TelegramGroup(id: chat, title: "", photo: [], participantCount: 1, role: .member, membership: .Member, flags: [],
                                  defaultBannedRights: TelegramChatBannedRights(flags: [.banSendInline], untilDate: .max), migrationReference: nil, creationDate: 0, version: 0)
        XCTAssertEqual(ClientSuggestions.banned(group)?.isPersonal, false)
        XCTAssertNil(ClientSuggestions.banned(nil))
    }
}
