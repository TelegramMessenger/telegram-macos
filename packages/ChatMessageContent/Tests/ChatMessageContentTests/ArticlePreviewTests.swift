import Foundation
import InstantPageRendering
@testable import LoomUI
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
        XCTAssertEqual(article.view.pageRect(id: "details-\(details.index)"), title)
        XCTAssertEqual(target(article, at: CGPoint(x: title.midX, y: title.midY)), "details-\(details.index)")
        XCTAssertEqual(try cursor(article, at: CGPoint(x: paragraph.frame.midX, y: paragraph.frame.midY)), "iBeam")
        let header = CGPoint(x: code.frame.midX, y: code.frame.minY + code.headerHeight / 2)
        XCTAssertEqual(target(article, at: header), "copy.2")
        let nested = CGPoint(x: inner.frame.midX, y: inner.frame.minY + inner.headerHeight / 2)
        XCTAssertEqual(target(section, at: nested), "copy.0")
        article.canCopy = false
        [article.view, section.view].forEach { $0.updateNow() }
        for (view, point) in [(article, header), (section, nested)] {
            var events: [String] = []
            view.screen.onEvent = { name, _ in events.append(name) }
            try press(view, at: point)
            XCTAssertEqual(events, ["pass"])
        }
    }

    func testLinksAndButtonsNameTheSiteThatOpens() throws {
        let address = "https://known.example%2F@other.example/a%20b", button = InstantPageButton(text: .plain("Open"), action: .url(address), color: nil)
        let view = try host(layout([.paragraph(.url(text: .plain("Read more"), url: address, webpageId: nil)), .buttonRow(alignment: .left, buttons: [button])])).view
        XCTAssertEqual(tooltips(view).map(\.text), ["https://other.example/a b", "https://other.example/a b"])
    }

    func testTableWheelMovesLoomThumbAndClampsAtBothEnds() throws {
        let cell = InstantPageTableCell(text: .plain("Header"), header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1)
        let layout = layout([.table(title: .empty, rows: [.init(cells: Array(repeating: cell, count: 15))], bordered: true, striped: false, compact: false)])
        guard case let .table(table)? = layout.items.first, table.isHorizontallyScrollable else { return XCTFail("Missing wide table") }
        let view = try host(layout).view
        let preview = view.view
        preview.updateNow()
        let track = try XCTUnwrap(preview.pageRect(id: "track.0"))
        func thumb() throws -> CGRect { try XCTUnwrap(preview.pageRect(id: "thumb.0")) }
        XCTAssertEqual(try thumb().minX, track.minX, accuracy: 0.5)
        XCTAssertTrue(view.screen.handle("wheel", [.double(table.frame.midX), .double(table.frame.midY), .int(-10000), .int(0)]))
        preview.updateNow()
        XCTAssertEqual(try thumb().maxX, track.maxX, accuracy: 0.5)
        XCTAssertTrue(view.screen.handle("wheel", [.double(table.frame.midX), .double(table.frame.midY), .int(10000), .int(0)]))
        preview.updateNow()
        XCTAssertEqual(try thumb().minX, track.minX, accuracy: 0.5)
    }

    func testWordAndParagraphSelectionInTableCell() throws {
        let cell = InstantPageTableCell(text: .plain("First second"), header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1)
        let layout = layout([.table(title: .empty, rows: [.init(cells: [cell])], bordered: true, striped: false, compact: false)])
        guard case let .table(table)? = layout.items.first,
              let cell = table.cells.first,
              case let .text(text)? = cell.subLayout?.items.first else { return XCTFail("Missing selection text") }
        let line = try XCTUnwrap(text.textItem.lines.first)
        let frame = text.textItem.alignedLineFrame(line)
        let point = CGPoint(x: table.frame.minX + cell.frame.minX + text.frame.minX + frame.minX + 8,
                            y: table.frame.minY + cell.frame.minY + text.frame.minY + frame.midY)
        let view = try host(layout).view
        func drawn() -> CGRect? { view.view.pageRect(id: "article-paragraph/0/selection.0") }
        try press(view, at: point, clicks: 2)
        let word = try XCTUnwrap(drawn())
        XCTAssertEqual(word.size, line.selectRect.size)
        XCTAssertTrue(word.contains(point))
        try press(view, at: point, clicks: 3)
        XCTAssertGreaterThan(try XCTUnwrap(drawn()).width, word.width)
        try press(view, at: point)
        XCTAssertNil(drawn())
        XCTAssertEqual(line.selectRect, .zero)
    }

    func testSlideshowUsesLoomSelectionAndCentersDots() throws {
        let slides = try XCTUnwrap(ArticleSlides(frame: CGRect(x: 0, y: 0, width: 320, height: 180))), slider = slides.view
        XCTAssertFalse(slider.horizontalScrollClaim?(.zero) == true)
        XCTAssertTrue(slides.page.handle("configure", [.list([.int(8), .int(3), .int(9)]), .list([])]))
        XCTAssertTrue(slider.horizontalScrollClaim?(.zero) == true)
        slides.select(3)
        XCTAssertEqual(slides.page.value(of: "page")?.asInt, 1)
        XCTAssertEqual(slider.pageRect(id: "dot.1"), CGRect(x: 157, y: 165, width: 6, height: 6))
        XCTAssertTrue(slides.page.handle("configure", [.list([.int(8)]), .list([])]))
        slider.updateNow()
        XCTAssertEqual(slides.page.value(of: "page")?.asInt, 0)
        XCTAssertNil(slider.pageRect(id: "dot.0"))
        XCTAssertFalse(slider.horizontalScrollClaim?(.zero) == true)
    }

    func testThinkingShimmersFollowOccurrenceAcrossLayoutChanges() throws {
        let paragraph = InstantPageBlock.paragraph(.plain("Before"))
        let first = InstantPageBlock.thinking(.plain("First"))
        let second = InstantPageBlock.thinking(.plain("Second"))
        let view = try host(layout([first, paragraph, second])).view
        let preview = view.view
        preview.updateNow()
        XCTAssertNotNil(preview.pageRect(id: "article-thinking/0/shimmer"))
        XCTAssertNotNil(preview.pageRect(id: "article-thinking/1/shimmer"))

        view.update(layout: layout([paragraph, second]), theme: pageTheme)
        preview.updateNow()
        XCTAssertNotNil(preview.pageRect(id: "article-thinking/0/shimmer"))
        XCTAssertNil(preview.pageRect(id: "article-thinking/1/shimmer"))
        view.update(layout: layout([paragraph]), theme: pageTheme)
        preview.updateNow()
        XCTAssertNil(preview.pageRect(id: "article-thinking/0/shimmer"))
    }
}
