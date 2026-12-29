import Foundation
import InstantPageRendering
import LoomCore
import LoomUI
import TelegramCore
import XCTest
@testable import ChatMessageContent

final class ArticlePreviewTests: ArticleTestCase {
    func testPreviewRoutesDetailsAndCodeToLoomWithoutStealingParagraphSelection() throws {
        let layout = layout([.paragraph(.plain("Introduction")), .details(title: .plain("Read more"), blocks: [.paragraph(.plain("Expanded"))], expanded: false),
                             .preformatted(text: .plain("let n = 3"), language: "swift"),
                             .details(title: .plain("Open"), blocks: [.preformatted(text: .plain("let k = 4"), language: "swift")], expanded: true)])
        let article = try host(layout).view
        article.view.updateNow()
        guard case let .text(paragraph) = layout.items[0], case let .details(details) = layout.items[1],
              case let .codeBlock(code) = layout.items[2], case let .details(open) = layout.items[3],
              case let .codeBlock(inner)? = open.innerLayout?.items.first, let section = article.bodies[open.index] else { return XCTFail("Missing article blocks") }
        let title = details.titleFrame.offsetBy(dx: details.frame.minX, dy: details.frame.minY)
        XCTAssertEqual(article.view.rect(of: try XCTUnwrap(article.view.element(id: "details-\(details.index)"))), title)
        XCTAssertEqual(target(article, at: CGPoint(x: title.midX, y: title.midY))?.style.id, "details-\(details.index)")
        XCTAssertEqual(target(article, at: CGPoint(x: paragraph.frame.midX, y: paragraph.frame.midY))?.style.cursor, "iBeam")
        let header = CGPoint(x: code.frame.midX, y: code.frame.minY + code.headerHeight / 2)
        XCTAssertEqual(target(article, at: header)?.style.id, "copy.2")
        let nested = CGPoint(x: inner.frame.midX, y: inner.frame.minY + inner.headerHeight / 2)
        XCTAssertEqual(target(section, at: nested)?.style.id, "copy.0")
        article.canCopy = false
        [article.view, section.view].forEach { $0.updateNow() }
        XCTAssertNil(target(article, at: header))
        XCTAssertNil(target(section, at: nested))
    }

    func testLinksAndButtonsNameTheSiteThatOpens() throws {
        let address = "https://known.example%2F@other.example/a%20b", button = InstantPageButton(text: .plain("Open"), action: .url(address), color: nil)
        let view = try host(layout([.paragraph(.url(text: .plain("Read more"), url: address, webpageId: nil)), .buttonRow(alignment: .left, buttons: [button])])).view.view
        var tooltips: [String] = []
        view.updateNow()
        view.runtime.root.forEachDescendant { if !$0.style.tooltip.isEmpty { tooltips.append($0.style.tooltip) } }
        XCTAssertEqual(tooltips, ["https://other.example/a b", "https://other.example/a b"])
    }

    func testTableWheelMovesLoomThumbAndClampsAtBothEnds() throws {
        let cell = InstantPageTableCell(text: .plain("Header"), header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1)
        let layout = layout([.table(title: .empty, rows: [.init(cells: Array(repeating: cell, count: 15))], bordered: true, striped: false, compact: false)])
        guard case let .table(table)? = layout.items.first, table.isHorizontallyScrollable else { return XCTFail("Missing wide table") }
        let view = try host(layout).view
        let preview = view.view
        preview.updateNow()
        let track = preview.rect(of: try XCTUnwrap(preview.element(id: "track.0")))
        let thumb = try XCTUnwrap(preview.element(id: "thumb.0"))
        XCTAssertEqual(preview.rect(of: thumb).minX, track.minX, accuracy: 0.5)
        XCTAssertTrue(preview.runtime.handle("wheel", [.double(table.frame.midX), .double(table.frame.midY), .int(-10000), .int(0)]))
        preview.updateNow()
        XCTAssertEqual(preview.rect(of: thumb).maxX, track.maxX, accuracy: 0.5)
        XCTAssertTrue(preview.runtime.handle("wheel", [.double(table.frame.midX), .double(table.frame.midY), .int(10000), .int(0)]))
        preview.updateNow()
        XCTAssertEqual(preview.rect(of: thumb).minX, track.minX, accuracy: 0.5)
    }

    func testSlideshowUsesLoomSelectionAndCentersDots() throws {
        let slider = try XCTUnwrap(ArticleSlides.make(frame: CGRect(x: 0, y: 0, width: 320, height: 180)))
        XCTAssertFalse(slider.consumesHorizontalScroll(atWindowPoint: .zero))
        XCTAssertTrue(slider.runtime.handle("configure", [.list([.int(8), .int(3), .int(9)])]))
        XCTAssertTrue(slider.consumesHorizontalScroll(atWindowPoint: .zero))
        ArticleSlides.of(slider)?.select(3)
        XCTAssertEqual(slider.runtime.value(of: "page")?.asInt, 1)
        let dot = try XCTUnwrap(slider.element(id: "dot.1"))
        XCTAssertEqual(slider.rect(of: dot), CGRect(x: 157, y: 165, width: 6, height: 6))
        XCTAssertTrue(slider.runtime.handle("configure", [.list([.int(8)])]))
        slider.updateNow()
        XCTAssertEqual(slider.runtime.value(of: "page")?.asInt, 0)
        XCTAssertTrue(slider.element(id: "dot.0") == nil)
        XCTAssertFalse(slider.consumesHorizontalScroll(atWindowPoint: .zero))
    }

    func testThinkingShimmersFollowOccurrenceAcrossLayoutChanges() throws {
        let paragraph = InstantPageBlock.paragraph(.plain("Before"))
        let first = InstantPageBlock.thinking(.plain("First"))
        let second = InstantPageBlock.thinking(.plain("Second"))
        let view = try host(layout([first, paragraph, second])).view
        let preview = view.view
        preview.updateNow()
        XCTAssertNotNil(preview.element(id: "article-thinking/0/shimmer"))
        XCTAssertNotNil(preview.element(id: "article-thinking/1/shimmer"))

        view.update(layout: layout([paragraph, second]), theme: pageTheme)
        preview.updateNow()
        XCTAssertNotNil(preview.element(id: "article-thinking/0/shimmer"))
        XCTAssertNil(preview.element(id: "article-thinking/1/shimmer"))
        view.update(layout: layout([paragraph]), theme: pageTheme)
        preview.updateNow()
        XCTAssertNil(preview.element(id: "article-thinking/0/shimmer"))
    }
}
