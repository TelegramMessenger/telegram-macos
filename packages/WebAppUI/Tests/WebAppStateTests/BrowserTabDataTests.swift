import TelegramCore
import XCTest
@testable import WebAppState

final class BrowserTabDataTests: XCTestCase {
    private typealias Tab = BrowserTabData.Data

    private func result(_ url: String, queryId: Int64? = 1, flags: RequestWebViewResult.Flags = []) -> RequestWebViewResult {
        RequestWebViewResult(flags: flags, queryId: queryId, url: url, keepAliveSignal: nil)
    }

    private func different() -> [Tab] {
        let one = bot(1), two = bot(2), chat = personId(9)
        let page = { (id: Int64) in TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: id), content: .Pending(0, nil)) }
        let message = { (id: Int32) in EngineMessage.Id(peerId: chat, namespace: 0, id: id) }
        func webapp(_ bot: EnginePeer = one, _ peerId: EnginePeer.Id = chat, _ text: String = "a", _ url: String? = "u", _ payload: String? = "p", _ thread: Int64? = 1, _ reply: EngineMessage.Id? = nil, _ menu: Bool = false) -> Tab {
            .webapp(bot: bot, peerId: peerId, buttonText: text, url: url, payload: payload, threadId: thread, replyTo: reply, fromMenu: menu)
        }
        return [
            .mainapp(bot: one, source: .generic), .mainapp(bot: two, source: .generic), .mainapp(bot: one, source: .settings),
            webapp(), webapp(two), webapp(one, personId(8)), webapp(one, chat, "b"), webapp(one, chat, "a", nil), webapp(one, chat, "a", "u", nil),
            webapp(one, chat, "a", "u", "p", 2), webapp(one, chat, "a", "u", "p", 1, message(1)), webapp(one, chat, "a", "u", "p", 1, nil, true),
            .simple(bot: one, url: nil, buttonText: "", source: .generic), .simple(bot: two, url: nil, buttonText: "", source: .generic),
            .simple(bot: one, url: "u", buttonText: "", source: .generic), .simple(bot: one, url: nil, buttonText: "a", source: .generic), .simple(bot: one, url: nil, buttonText: "", source: .settings),
            .straight(bot: one, peerId: chat, title: "t", result: result("u")), .straight(bot: two, peerId: chat, title: "t", result: result("u")),
            .straight(bot: one, peerId: personId(8), title: "t", result: result("u")), .straight(bot: one, peerId: chat, title: "s", result: result("u")),
            .straight(bot: one, peerId: chat, title: "t", result: result("v")), .straight(bot: one, peerId: chat, title: "t", result: result("u", queryId: 2)),
            .straight(bot: one, peerId: chat, title: "t", result: result("u", flags: .fullSize)),
            .tonsite(url: "a"), .tonsite(url: "b"),
            .instantView(url: "a", webPage: page(1), anchor: nil), .instantView(url: "b", webPage: page(1), anchor: nil),
            .instantView(url: "a", webPage: page(2), anchor: nil), .instantView(url: "a", webPage: page(1), anchor: "x"),
            .game(url: "a", peerId: chat, messageId: message(1)), .game(url: "b", peerId: chat, messageId: message(1)),
            .game(url: "a", peerId: personId(8), messageId: message(1)), .game(url: "a", peerId: chat, messageId: message(2)),
        ]
    }

    func testTabsAreEqualOnlyWhenEveryPartIs() {
        let left = different(), right = different()
        for (i, a) in left.enumerated() {
            for (j, b) in right.enumerated() { XCTAssertEqual(a == b, i == j, "\(i) and \(j)") }
        }
    }

    func testAnAppOfABotOpensOnceAndAPageOfAButtonEachTime() {
        let menu = Tab.webapp(bot: bot(1), peerId: personId(9), buttonText: "", url: nil, payload: nil, threadId: nil, replyTo: nil, fromMenu: true)
        XCTAssertEqual(menu.newUniqueId, .webapp(personId(1).toInt64()))
        XCTAssertEqual(Tab.mainapp(bot: bot(1), source: .generic).newUniqueId, menu.newUniqueId)
        let button = Tab.simple(bot: bot(1), url: "u", buttonText: "", source: .generic)
        XCTAssertNotEqual(button.newUniqueId, button.newUniqueId)
        XCTAssertEqual(Tab.tonsite(url: "a.ton").newUniqueId, .url("a.ton"))
    }

    func testAnArticleIsReadAsText() {
        let blocks: [InstantPageBlock] = [
            .paragraph(.plain(" Hello ")), .header(.plain("Part")), .preformatted(text: .plain("let a = 1"), language: "swift"),
            .list(items: [.text(.plain("one"), nil, nil), .text(.plain("two"), nil, true)], ordered: true),
        ]
        let page = InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil)
        XCTAssertEqual(InstantPageAgentText.text(page, title: "Title"), "# Title\nHello\n## Part\n```swift\nlet a = 1\n```\n1. one\n[x] two")
    }
}
