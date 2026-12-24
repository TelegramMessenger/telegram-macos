@testable import TelegramLinks
import XCTest

final class InAppPageTests: XCTestCase {
    private func page(_ link: String) -> InAppPage? {
        guard case let .unsupportedScheme(_, path) = parseInAppLink(link as NSString, options: InAppLinkParsingOptions(hasContext: true, hasOpenInfo: true)) else { return nil }
        return InAppPage(path: path)
    }

    func testDocumentedLinksNameTheirPage() {
        let links: [(String, InAppPage)] = [
            ("tg://new", .contacts), ("tg://new/group", .newGroup), ("tg://new/channel", .newChannel),
            ("tg://contacts", .contacts), ("tg://contacts/new", .addContact), ("tg://contacts/search", .contacts), ("tg://contacts/unknown", .contacts),
            ("tg://chats", .chats), ("tg://chats/search", .search), ("tg://chats/edit", .chats), ("tg://chats/emoji-status", .chats),
            ("tg:new/group", .newGroup), ("tg://new/group/", .newGroup), ("tg://new/group?source=site", .newGroup), ("tg://contacts#top", .contacts)
        ]
        for (link, expected) in links {
            XCTAssertEqual(page(link), expected, link)
        }
    }

    func testOtherLinksNameNoPage() {
        for link in ["tg://newbot?manager=examplebot", "tg://news", "tg://contact?token=abc", "tg://contactsync", "tg://unknown", "tg://settings", "https://t.me/new", "https://t.me/contacts"] {
            XCTAssertNil(page(link), link)
        }
        XCTAssertNil(InAppPage(path: ""))
    }
}
