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
                             .preformatted(text: .plain("let n = 3"), language: "swift")])
        let view = try host(layout).view
        let preview = view.view
        preview.updateNow()
        guard case let .text(paragraph) = layout.items[0], case let .details(details) = layout.items[1],
              case let .codeBlock(code) = layout.items[2] else { return XCTFail("Missing article blocks") }
        let title = details.titleFrame.offsetBy(dx: details.frame.minX, dy: details.frame.minY)
        let disclosure = try XCTUnwrap(preview.element(id: "details-\(details.index)"))
        XCTAssertEqual(preview.rect(of: disclosure), title)
        let label = CGPoint(x: title.midX, y: title.midY)
        XCTAssertEqual(target(view, at: label)?.style.id, "details-\(details.index)")
        let line = CGPoint(x: paragraph.frame.midX, y: paragraph.frame.midY)
        XCTAssertEqual(target(view, at: line)?.style.cursor, "iBeam")
        let header = CGPoint(x: code.frame.midX, y: code.frame.minY + code.headerHeight / 2)
        XCTAssertEqual(target(view, at: header)?.style.id, "copy.2")
        view.canCopy = false
        preview.updateNow()
        XCTAssertNil(target(view, at: header))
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
        let view = slider
        XCTAssertFalse(slider.consumesHorizontalScroll(atWindowPoint: .zero))
        XCTAssertTrue(view.runtime.handle("configure", [.list([.int(8), .int(3), .int(9)])]))
        XCTAssertTrue(slider.consumesHorizontalScroll(atWindowPoint: .zero))
        ArticleSlides.of(slider)?.select(3)
        XCTAssertEqual(view.runtime.value(of: "page")?.asInt, 1)
        let dot = try XCTUnwrap(view.element(id: "dot.1"))
        XCTAssertEqual(view.rect(of: dot), CGRect(x: 157, y: 165, width: 6, height: 6))
        XCTAssertTrue(view.runtime.handle("configure", [.list([.int(8)])]))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "page")?.asInt, 0)
        XCTAssertTrue(view.element(id: "dot.0") == nil)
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
