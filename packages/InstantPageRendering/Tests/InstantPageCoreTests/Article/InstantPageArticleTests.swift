import Postbox
import TelegramCore
import XCTest
@testable import InstantPageCore

final class InstantPageArticleTests: XCTestCase {
    func testReaderSpacingFollowsBothNeighboursAndTheEdges() {
        let raw = InstantPageBlock.slideshow(items: [], caption: InstantPageCaption(text: .empty, credit: .empty))
        let text = InstantPageBlock.paragraph(.plain("text"))
        XCTAssertEqual(spacingBetweenBlocks(upper: raw, lower: nil), 0)
        XCTAssertEqual(spacingBetweenBlocks(upper: text, lower: nil), 5)
        XCTAssertEqual(spacingBetweenBlocks(upper: nil, lower: .heading(text: .empty, level: 3)), 6)
        XCTAssertEqual(spacingBetweenBlocks(upper: text, lower: text), 2)
        XCTAssertEqual(spacingBetweenBlocks(upper: .title(.empty), lower: text), 34)
        XCTAssertEqual(spacingBetweenBlocks(upper: text, lower: .divider), 16)
    }

    func testSuspiciousSenderKeepsTheTextAndDropsLinksAndButtons() {
        let link = RichText.url(text: .bold(.plain("bank")), url: "https://example.com", webpageId: nil)
        let button = InstantPageButton(text: .plain("Open"), action: .url("https://example.com"), color: nil)
        let table = InstantPageTableRow(cells: [InstantPageTableCell(text: link, header: true, alignment: .left, verticalAlignment: .top, colspan: 2, rowspan: 1)])
        let page = InstantPage(blocks: [
            .paragraph(link), .buttonRow(alignment: .left, buttons: [button]),
            .details(title: link, blocks: [.list(items: [.text(link, nil, nil)], ordered: true)], expanded: true),
            .table(title: link, rows: [table], bordered: true, striped: false, compact: false),
        ], media: [:], isComplete: true, rtl: true, url: "https://t.me", views: 7)
        let text = RichText.bold(.plain("bank"))
        let cell = InstantPageTableCell(text: text, header: true, alignment: .left, verticalAlignment: .top, colspan: 2, rowspan: 1)
        XCTAssertEqual(instantPageForSuspiciousSender(page), InstantPage(blocks: [
            .paragraph(text), .buttonRow(alignment: .left, buttons: []),
            .details(title: text, blocks: [.list(items: [.text(text, nil, nil)], ordered: true)], expanded: true),
            .table(title: text, rows: [InstantPageTableRow(cells: [cell])], bordered: true, striped: false, compact: false),
        ], media: [:], isComplete: true, rtl: true, url: "https://t.me", views: 7))
    }
}
