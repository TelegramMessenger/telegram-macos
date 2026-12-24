import Foundation
import TelegramCore
import XCTest
@testable import InstantPageCore

final class MarkdownTextTests: XCTestCase {
    func testMarkdownContentKeepsWhitespaceAndAttachmentPolicies() {
        XCTAssertTrue(markdownHasDisplayableContent(.bold(.plain(" "))))
        XCTAssertTrue(markdownIsWhitespaceOnly(.bold(.plain(" "))))
        XCTAssertFalse(markdownHasDisplayableContent(.textCustomEmoji(fileId: 1, alt: "")))
        XCTAssertFalse(markdownIsWhitespaceOnly(.textCustomEmoji(fileId: 1, alt: "")))
        let text: RichText = .concat([.plain("prefix"), .concat([.plain("x"), .plain("y")]), .bold(.plain("z"))])
        XCTAssertEqual(markdownDroppingPrefixLength(7, from: text), .concat([.plain("y"), .bold(.plain("z"))]))
    }

    func testMarkdownLinkOffersWrittenTargetThenNormalizesSameDocumentAnchor() {
        let document = URL(fileURLWithPath: "/tmp/guide.md")
        let target = URL(string: "#intro", relativeTo: document)!
        var offered: [String] = []
        let result = markdownLink(target, documentURL: document) { value in
            offered.append(value)
            return value
        }
        XCTAssertEqual(offered, ["#intro"])
        XCTAssertEqual(result, "#intro")
        XCTAssertEqual(markdownLink(target, documentURL: document, filter: nil), "#intro")
    }

    func testMarkdownPrefixKeepsRemainingFormattingAndAttachmentAtoms() {
        let linked: RichText = .url(text: .bold(.plain("one")), url: "https://example.com", webpageId: nil)
        let text: RichText = .url(text: .bold(.plain("[ ] one")), url: "https://example.com", webpageId: nil)
        XCTAssertEqual(markdownDroppingPrefixLength(4, from: text), linked)
        XCTAssertEqual(markdownDroppingPrefixLength(7, from: text), .empty)
        XCTAssertEqual(markdownDroppingPrefixLength(2, from: .formula(latex: "xy+1")), .plain("+1"))
        let emoji: RichText = .textCustomEmoji(fileId: 1, alt: "")
        XCTAssertEqual(markdownDroppingPrefixLength(1, from: emoji), emoji)
        XCTAssertFalse(markdownHasDisplayableContent(emoji))
        XCTAssertFalse(markdownIsWhitespaceOnly(emoji))
        XCTAssertTrue(markdownHasDisplayableContent(.bold(.plain(" "))))
        XCTAssertTrue(markdownIsWhitespaceOnly(.bold(.plain(" "))))
    }
}
