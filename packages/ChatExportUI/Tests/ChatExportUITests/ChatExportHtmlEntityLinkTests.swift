import Foundation
import TelegramCore
import XCTest
@testable import ChatExportUI

final class ChatExportHtmlEntityLinkTests: XCTestCase {
    private func hrefs(_ html: String) -> [String] {
        let pattern = try! NSRegularExpression(pattern: "(?:href=\"|Show(?:Hashtag|BotCommand)\\(')([^\"']*)")
        return pattern.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap { Range($0.range(at: 1), in: html).map { String(html[$0]) } }
    }

    func testAMentionSplitByFormattingLinksEveryPieceToTheWholeUsername() {
        let html = ChatExportHtmlWriter.renderEntities(text: "ask @durov", entities: [
            MessageTextEntity(range: 4 ..< 10, type: .Mention),
            MessageTextEntity(range: 4 ..< 7, type: .Bold),
        ])
        XCTAssertEqual(hrefs(html), ["https://t.me/durov", "https://t.me/durov"])
    }

    func testAUrlSplitByFormattingKeepsTheWholeAddress() {
        let html = ChatExportHtmlWriter.renderEntities(text: "https://telegram.org/blog", entities: [
            MessageTextEntity(range: 0 ..< 25, type: .Url),
            MessageTextEntity(range: 8 ..< 16, type: .Italic),
        ])
        XCTAssertEqual(hrefs(html), Array(repeating: "https://telegram.org/blog", count: 3))
    }

    func testHashtagsCommandsEmailsAndPhonesUseTheWholeEntity() {
        let text = "#telegram /start me@example.com +1 555 0100"
        let html = ChatExportHtmlWriter.renderEntities(text: text, entities: [
            MessageTextEntity(range: 0 ..< 9, type: .Hashtag),
            MessageTextEntity(range: 10 ..< 16, type: .BotCommand),
            MessageTextEntity(range: 17 ..< 31, type: .Email),
            MessageTextEntity(range: 32 ..< 43, type: .PhoneNumber),
            MessageTextEntity(range: 3 ..< 37, type: .Underline),
        ])
        XCTAssertEqual(Set(hrefs(html)), ["telegram", "start", "mailto:me@example.com", "tel:+15550100", "#"])
    }

    func testUnsplitEntitiesAreUnchanged() {
        let html = ChatExportHtmlWriter.renderEntities(text: "hi @user", entities: [MessageTextEntity(range: 3 ..< 8, type: .Mention)])
        XCTAssertEqual(html, "hi <a href=\"https://t.me/user\">@user</a>")
    }
}
