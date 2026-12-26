import Postbox
import TelegramCore
import XCTest
import MessageTypes

final class InstantViewMarkTests: XCTestCase {
    private func content(type: String? = nil, site: String? = nil, blocks: [InstantPageBlock]?) -> TelegramMediaWebpageLoadedContent {
        TelegramMediaWebpageLoadedContent(
            url: "https://example.org", displayUrl: "", hash: 0, type: type, websiteName: site, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false,
            image: nil, file: nil, story: nil, attributes: [], instantPage: blocks.map { InstantPage(blocks: $0, media: [:], isComplete: true, rtl: false, url: "https://example.org", views: nil) })
    }

    private func article(_ last: InstantPageBlock, type: String? = nil, site: String? = nil) -> TelegramMediaWebpageLoadedContent {
        content(type: type, site: site, blocks: [.title(.plain("Kites")), .paragraph(.plain("Text")), last])
    }

    func testOnlyAPageWithWordsGetsTheMark() {
        let bare = InstantPageCaption(text: .empty, credit: .empty), told = InstantPageCaption(text: .plain("Three kites"), credit: .empty)
        XCTAssertFalse(content(blocks: nil).showsInstantViewMark)
        XCTAssertTrue(content(blocks: []).showsInstantViewMark)
        XCTAssertTrue(article(.paragraph(.empty)).showsInstantViewMark)
        XCTAssertFalse(article(.collage(items: [], caption: bare)).showsInstantViewMark)
        XCTAssertFalse(article(.slideshow(items: [], caption: bare)).showsInstantViewMark)
        XCTAssertTrue(article(.collage(items: [], caption: told)).showsInstantViewMark)
        XCTAssertFalse(article(.paragraph(.empty), type: "telegram_album").showsInstantViewMark)
    }

    func testTheNameOfTheSiteDecidesTheSameEverywhere() {
        for site in ["Instagram", "twitter", "TWITTER"] {
            XCTAssertFalse(article(.paragraph(.empty), site: site).showsInstantViewMark, site)
        }
        for site in ["Telegram", "telegram", "Telegraph", "Example"] {
            XCTAssertTrue(article(.paragraph(.empty), site: site).showsInstantViewMark, site)
        }
    }
}
