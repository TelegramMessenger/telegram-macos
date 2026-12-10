import AppKit
import CoreText
import XCTest
import InstantPageRendering
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
@testable import ChatUI

final class ChatLoomDrawnRichTextTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func layout(_ blocks: [InstantPageBlock], width: CGFloat = 280) -> (InstantPageV2Layout, InstantPageTheme) {
        let pageTheme = ChatInstantPageTheme.buildInstantPageTheme(for: theme, isIncoming: true, isBubbled: true)
        let page = InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Loaded(TelegramMediaWebpageLoadedContent(
            url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil,
            embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil,
            story: nil, attributes: [], instantPage: page)))
        return (layoutInstantPageV2(webpage: webpage, instantPage: page, boundingWidth: width, horizontalInset: 0, theme: pageTheme), pageTheme)
    }

    private func content(_ blocks: [InstantPageBlock], origin: CGPoint = CGPoint(x: 10, y: 20)) -> ChatLoomDrawnRichTextContent? {
        let (layout, theme) = self.layout(blocks)
        var content = ChatLoomDrawnRichTextContent(theme: theme)
        return content.map(layout, at: origin) ? content : nil
    }

    private func texts(_ content: ChatLoomDrawnRichTextContent) -> [(ChatLoomDrawnRichTextHost.Entry, CGPoint)] {
        content.pieces.compactMap { piece in
            if case let .text(entry, origin, _) = piece { return (entry, origin) }
            return nil
        }
    }

    private func elements(_ content: ChatLoomDrawnRichTextContent) -> [ChatLoomDrawnElement] {
        content.pieces.compactMap { piece in
            if case let .element(element) = piece { return element }
            return nil
        }
    }

    func testParagraphBecomesOneHostTextAtItsLegacyBaselines() throws {
        let prefix = "A rich paragraph that wraps across more than one line of the chat bubble width. "
        let url = "https://telegram.org"
        let (layout, theme) = self.layout([.paragraph(.concat([.plain(prefix), .textAutoUrl(text: .plain(url))]))])
        var content = ChatLoomDrawnRichTextContent(theme: theme)
        XCTAssertTrue(content.map(layout, at: CGPoint(x: 10, y: 20)))
        guard case let .text(item)? = layout.items.first(where: { if case .text = $0 { return true }; return false }) else {
            return XCTFail("no text item")
        }
        let entries = texts(content)
        XCTAssertEqual(entries.count, 1)
        let (entry, origin) = try XCTUnwrap(entries.first)
        XCTAssertEqual(entry.links.map(\.range), [NSRange(location: prefix.utf16.count, length: url.utf16.count)])
        XCTAssertEqual(entry.links.map { $0.value.url }, [url])
        let scale = System.backingScale
        XCTAssertEqual(origin.x * scale, (origin.x * scale).rounded(.down))
        XCTAssertEqual(origin.y * scale, (origin.y * scale).rounded(.down))
        XCTAssertEqual(entry.lines.count, item.textItem.lines.count)
        for (line, point) in zip(item.textItem.lines, entry.origins) {
            let frame = item.textItem.alignedLineFrame(line)
            XCTAssertEqual(origin.x + point.x, 10 + item.frame.minX + frame.minX, accuracy: 0.0001)
            XCTAssertEqual(origin.y + point.y, 20 + item.frame.minY + frame.minY + frame.height, accuracy: 0.0001)
        }
    }

    func testPrebuiltHostLayoutRoundTripsThroughThePlaceholder() throws {
        let string = NSAttributedString(string: "Link", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black,
                                                                       .URL: InstantPageUrlItem(url: "https://telegram.org", webpageId: nil)])
        let line = CTLineCreateWithAttributedString(string)
        let entry = ChatLoomDrawnRichTextHost.Entry(lines: [line], origins: [CGPoint(x: 0, y: 14)], size: CGSize(width: 40, height: 18),
                                                    lineHeight: 16, string: string, links: [(NSRange(location: 0, length: 4), InstantPageUrlItem(url: "https://telegram.org", webpageId: nil))])
        let placeholder = try XCTUnwrap(ChatLoomDrawnRichTextHost.placeholder(entry))
        XCTAssertNotNil(ChatLoomTextBubble.textFamilies(placeholder))
        let prebuilt = try XCTUnwrap(ChatLoomDrawnRichTextHost.prebuilt(placeholder, id: "row.rt1", palette: 7))
        XCTAssertEqual(prebuilt.layout.paletteIdentity, 7)
        XCTAssertEqual(prebuilt.layout.origins, [CGPoint(x: 0, y: 14)])
        XCTAssertEqual(prebuilt.layout.links.map { $0.target }, ["row.rt1#0"])
        XCTAssertEqual((prebuilt.links["row.rt1#0"]?.value as? InstantPageUrlItem)?.url, "https://telegram.org")
        XCTAssertNil(ChatLoomDrawnRichTextHost.prebuilt(TextViewLayout(NSAttributedString(string: "x")), id: "row.t", palette: 7))
    }

    func testParagraphRetainsInlineCustomEmojiInLoomHostText() throws {
        let blocks: [InstantPageBlock] = [.paragraph(.concat([.plain("Before "), .textCustomEmoji(fileId: 123456, alt: "⭐"), .plain(" after")]))]
        let content = try XCTUnwrap(self.content(blocks))
        let (entry, origin) = try XCTUnwrap(texts(content).first)
        let placeholder = try XCTUnwrap(ChatLoomDrawnRichTextHost.placeholder(entry))
        let prebuilt = try XCTUnwrap(ChatLoomDrawnRichTextHost.prebuilt(placeholder, id: "row.t", palette: 7))
        let emoji = try XCTUnwrap(prebuilt.layout.emojis.first)
        XCTAssertEqual(prebuilt.layout.emojis.count, 1)
        XCTAssertEqual(emoji.range, NSRange(location: 7, length: 1))
        XCTAssertTrue(emoji.id.contains(":123456:"))

        let (layout, _) = self.layout(blocks)
        guard case let .text(item)? = layout.items.first else { return XCTFail("Missing paragraph") }
        let line = try XCTUnwrap(item.textItem.lines.first)
        let expected = try XCTUnwrap(line.emojiItems.first).frame
        XCTAssertEqual(origin.x + emoji.rect.minX, 10 + item.frame.minX + item.textItem.alignedLineFrame(line).minX + expected.minX, accuracy: 0.0001)
        XCTAssertEqual(origin.y + emoji.rect.minY, 20 + item.frame.minY + expected.minY, accuracy: 0.0001)
    }

    func testRichSpoilerConcealsItsInlineEmojiAndLinkUntilRevealed() throws {
        let url = RichText.url(text: .plain("hidden"), url: "https://telegram.org", webpageId: nil)
        let (layout, theme) = self.layout([.paragraph(.concat([
            .plain("Before "),
            .textSpoiler(text: .concat([url, .textCustomEmoji(fileId: 123456, alt: "⭐")])),
            .plain(" after")
        ]))])
        var concealed = ChatLoomDrawnRichTextContent(theme: theme)
        XCTAssertTrue(concealed.map(layout, at: .zero))
        let (concealedEntry, _) = try XCTUnwrap(texts(concealed).first)
        let placeholder = try XCTUnwrap(ChatLoomDrawnRichTextHost.placeholder(concealedEntry))
        let hidden = try XCTUnwrap(ChatLoomDrawnRichTextHost.prebuilt(placeholder, id: "row.t", palette: 7)).layout
        XCTAssertFalse(hidden.spoilers.isEmpty)
        XCTAssertTrue(hidden.spoilers.contains { NSLocationInRange(7, $0.range) && !$0.rect.isEmpty })
        XCTAssertTrue(hidden.emojis.isEmpty)
        XCTAssertTrue(hidden.links.isEmpty)

        var revealed = ChatLoomDrawnRichTextContent(theme: theme, spoilersRevealed: true)
        XCTAssertTrue(revealed.map(layout, at: .zero))
        let (revealedEntry, _) = try XCTUnwrap(texts(revealed).first)
        XCTAssertTrue(revealedEntry.spoilers.isEmpty)
        XCTAssertEqual(revealedEntry.emojis.count, 1)
        XCTAssertEqual((revealedEntry.links.first?.value as? InstantPageUrlItem)?.url, "https://telegram.org")
    }

    func testEachPlaceholderKeepsItsOwnEntry() throws {
        func entry(_ text: String, y: CGFloat) -> ChatLoomDrawnRichTextHost.Entry {
            let string = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black])
            return ChatLoomDrawnRichTextHost.Entry(lines: [CTLineCreateWithAttributedString(string)], origins: [CGPoint(x: 0, y: y)],
                                                   size: CGSize(width: 60, height: 18), lineHeight: 16, string: string)
        }
        let heading = try XCTUnwrap(ChatLoomDrawnRichTextHost.placeholder(entry("Heading", y: 14)))
        let cell = try XCTUnwrap(ChatLoomDrawnRichTextHost.placeholder(entry("44", y: 15)))
        XCTAssertTrue(heading == cell)
        XCTAssertEqual(ChatLoomDrawnRichTextHost.entry(heading)?.string.string, "Heading")
        XCTAssertEqual(ChatLoomDrawnRichTextHost.entry(cell)?.string.string, "44")
        XCTAssertEqual(ChatLoomDrawnRichTextHost.prebuilt(heading, id: "row.h", palette: 1)?.layout.origins, [CGPoint(x: 0, y: 14)])
        XCTAssertEqual(ChatLoomDrawnRichTextHost.prebuilt(cell, id: "row.c", palette: 1)?.layout.origins, [CGPoint(x: 0, y: 15)])
        let stranger = TextViewLayout(NSAttributedString(string: "\u{200B}"), maximumNumberOfLines: 1)
        stranger.measure(width: .greatestFiniteMagnitude)
        XCTAssertTrue(stranger == cell)
        XCTAssertNil(ChatLoomDrawnRichTextHost.entry(stranger))
    }

    func testListsQuotesDividersAndCodeMapToElementsAndText() throws {
        let content = try XCTUnwrap(self.content([
            .list(items: [.text(.plain("First"), nil, nil), .text(.plain("Second"), nil, nil)], ordered: false),
            .list(items: [.text(.plain("One"), "1.", nil)], ordered: true),
            .divider,
            .blockQuote(blocks: [.paragraph(.plain("Quoted"))], caption: .empty, collapsed: nil),
            .preformatted(text: .plain("let x = 1"), language: nil)
        ]))
        XCTAssertFalse(elements(content).isEmpty)
        XCTAssertTrue(elements(content).contains { $0.kind == .circle })
        XCTAssertGreaterThanOrEqual(texts(content).count, 5)
        XCTAssertTrue(elements(content).allSatisfy { $0.valid })
    }

    func testBorderedTableKeepsCellsInsideTheRoundedOuterFrame() throws {
        let cell: (String, Bool) -> InstantPageTableCell = { text, header in
            InstantPageTableCell(text: .plain(text), header: header, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1)
        }
        let content = try XCTUnwrap(self.content([.table(title: .empty, rows: [
            InstantPageTableRow(cells: [cell("Key", true), cell("Value", true)]),
            InstantPageTableRow(cells: [cell("A", false), cell("B", false)])
        ], bordered: true, striped: false, compact: false)]))
        XCTAssertTrue(elements(content).contains { $0.borderColor != nil && $0.borderWidth == 1 })
        XCTAssertEqual(texts(content).count, 4)
    }

    private func ids(_ content: ChatLoomDrawnRichTextContent) -> [String] {
        content.pieces.compactMap { piece in
            switch piece {
            case let .element(element): return element.id
            case let .text(_, _, id): return id
            case let .group(element, _): return element.id
            case .anchor: return nil
            }
        }
    }

    private func groups(_ content: ChatLoomDrawnRichTextContent) -> [(ChatLoomDrawnElement, [ChatLoomDrawnRichTextContent.Piece])] {
        content.pieces.compactMap { piece in
            if case let .group(element, children) = piece { return (element, children) }
            return nil
        }
    }

    private func anchors(_ content: ChatLoomDrawnRichTextContent) -> [String] {
        content.pieces.compactMap { piece in
            if case let .anchor(id, _) = piece { return id }
            return nil
        }
    }

    func testCodeBlockHeadersAreCopyAnchorsForTheirOwnText() throws {
        let origin = CGPoint(x: 10, y: 20)
        let (layout, theme) = self.layout([
            .preformatted(text: .plain("let x = 1"), language: "swift"),
            .details(title: .plain("More"), blocks: [.preformatted(text: .plain("print(x)"), language: "swift")], expanded: true),
            .preformatted(text: .plain("no header"), language: nil)
        ])
        var content = ChatLoomDrawnRichTextContent(theme: theme)
        XCTAssertTrue(content.map(layout, at: origin))
        let codeAnchors = content.pieces.compactMap { piece -> (String, CGRect)? in
            if case let .anchor(id, frame) = piece, id.hasPrefix("richtext:code:") { return (id, frame) }
            return nil
        }
        XCTAssertEqual(codeAnchors.map(\.0), ["richtext:code:0", "richtext:code:1"])
        XCTAssertEqual(content.codes, ["let x = 1", "print(x)"])
        guard case let .codeBlock(first)? = layout.items.first else { return XCTFail("the first item is not a code block") }
        XCTAssertEqual(codeAnchors[0].1, CGRect(x: first.frame.minX + origin.x, y: first.frame.minY + origin.y, width: first.frame.width, height: first.headerHeight))
    }

    func testCollapsedDetailsDrawTitleAndADownChevron() throws {
        let content = try XCTUnwrap(self.content([.details(title: .plain("More"), blocks: [.paragraph(.plain("Body"))], expanded: false)]))
        let chevron = try XCTUnwrap(elements(content).first { $0.custom == "rtChevron" })
        XCTAssertEqual(chevron.extra["s"], .double(1))
        XCTAssertEqual(chevron.frame.size, CGSize(width: 10, height: 5))
        XCTAssertEqual(texts(content).count, 1)
        XCTAssertTrue(anchors(content).contains { $0.hasPrefix("richtext:details:") })
    }

    func testExpandedDetailsFlipTheChevronAndDrawTheBody() throws {
        let content = try XCTUnwrap(self.content([.details(title: .plain("More"), blocks: [.paragraph(.plain("Body"))], expanded: true)]))
        let chevron = try XCTUnwrap(elements(content).first { $0.custom == "rtChevron" })
        XCTAssertEqual(chevron.extra["s"], .double(-1))
        XCTAssertEqual(texts(content).count, 2)
    }

    func testButtonsWithCustomEmojiLabelsDrawTheEmojiInsteadOfRejectingThePost() throws {
        let label = RichText.concat([.textCustomEmoji(fileId: 123456, alt: "⭐"), .plain(" Buy")])
        let row = InstantPageBlock.buttonRow(alignment: .left, buttons: [InstantPageButton(text: label, action: .url("https://telegram.org"), color: nil)])
        let inline = InstantPageBlock.paragraph(.concat([.plain("Open "), .textButton(InstantPageButton(text: label, action: .url("https://telegram.org"), color: nil))]))
        for blocks in [[row], [inline], [.details(title: .plain("More"), blocks: [row, inline], expanded: true)]] as [[InstantPageBlock]] {
            let content = try XCTUnwrap(self.content(blocks))
            let labels = texts(content).filter { $0.0.string.string.hasSuffix(" Buy") }
            XCTAssertFalse(labels.isEmpty)
            for (entry, _) in labels {
                XCTAssertEqual(entry.emojis.count, 1)
                XCTAssertEqual(entry.emojis.first?.range, NSRange(location: 0, length: 1))
                XCTAssertTrue(entry.emojis.first?.id.contains(":123456:") == true)
                XCTAssertEqual(entry.string.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, NSColor.clear)
            }
        }
    }

    func testIdsAreStableAcrossRebuilds() throws {
        let blocks: [InstantPageBlock] = [.paragraph(.plain("One")), .divider, .list(items: [.text(.plain("A"), nil, nil)], ordered: false)]
        let first = try XCTUnwrap(self.content(blocks))
        let second = try XCTUnwrap(self.content(blocks))
        XCTAssertEqual(ids(first), ids(second))
        XCTAssertEqual(Set(ids(first)).count, ids(first).count)
    }

    func testGeneratedImagesNeverUseTheBubbleImageTable() throws {
        let content = try XCTUnwrap(self.content([
            .list(items: [.text(.plain("Done"), nil, nil)], ordered: false),
            .preformatted(text: .plain("let x = 1"), language: "swift"),
            .blockQuote(blocks: [.paragraph(.plain("Quoted"))], caption: .empty, collapsed: nil)
        ]))
        XCTAssertTrue(elements(content).allSatisfy { $0.image == nil })
        XCTAssertTrue(elements(content).filter { $0.kind == .image }.allSatisfy { $0.name?.hasPrefix(ChatLoomDrawnGeneratedImages.prefix) == true })
    }

    func testWideTablesScrollInsideAViewportGroup() throws {
        let cell: (RichText) -> InstantPageTableCell = { text in
            InstantPageTableCell(text: text, header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1)
        }
        let wide = RichText.plain(String(repeating: "wide ", count: 30))
        let url = "https://telegram.org"
        let link = cell(.url(text: .plain("Telegram"), url: url, webpageId: nil))
        let (layout, theme) = self.layout([.table(title: .empty, rows: [InstantPageTableRow(cells: [cell(wide), cell(wide), link])],
                                                  bordered: true, striped: false, compact: false)], width: 200)
        var content = ChatLoomDrawnRichTextContent(theme: theme)
        XCTAssertTrue(content.map(layout, at: CGPoint(x: 10, y: 20)))
        XCTAssertTrue(content.hasText)
        guard case let .table(table)? = layout.items.first(where: { if case .table = $0 { return true }; return false }), table.isHorizontallyScrollable else {
            return XCTFail("expected a scrollable table")
        }
        let (scroll, children) = try XCTUnwrap(groups(content).first)
        XCTAssertEqual(scroll.custom, "rtScroll")
        XCTAssertEqual(scroll.frame.width, table.frame.width - 1)
        XCTAssertEqual(scroll.extra["cw"], .double(Double(table.contentSize.width - 1)))
        XCTAssertFalse(children.isEmpty)
        let childIds = children.compactMap(ChatLoomDrawnRichTextReveal.pieceId)
        XCTAssertEqual(Set(childIds).count, childIds.count)
        XCTAssertTrue(anchors(content).contains("richtext:tableScroller"))

        let backdrop = try XCTUnwrap(ChatLoomBubbleBackdrop.list(width: 220, height: layout.contentSize.height + 20))
        var chrome = ChatLoomDrawnChrome(rowItem: nil, rowContext: nil, width: 220, textOffset: 0, backdrop: backdrop,
                                        content: backdrop.frame, stamp: .zero, time: nil, edit: nil, state: nil, read: nil,
                                        fillMode: ChatLoomTextBubble.stretchFill, families: .richDocument)
        var body: ChatLoomTextBubble.Text?
        for piece in content.pieces {
            XCTAssertTrue(ChatLoomDrawnRichText.place(piece, body: &body, chrome: &chrome))
        }
        let text = try XCTUnwrap(chrome.extras.texts.first)
        let entry = try XCTUnwrap(text.richText)
        let baseline = try XCTUnwrap(entry.origins.first)
        let point = CGPoint(x: text.frame.minX + baseline.x + 8, y: text.frame.minY + baseline.y - 5)
        XCTAssertNil(ChatLoomDrawnRowInteraction.link(at: point, over: [text.hover(selecting: false) { _ in 0 }]))
        let offset = table.contentSize.width - table.frame.width
        let hover = text.hover(selecting: false) { id in
            XCTAssertEqual(id, scroll.id)
            return offset
        }
        let visiblePoint = CGPoint(x: point.x - offset, y: point.y)
        let hit = try XCTUnwrap(ChatLoomDrawnRowInteraction.link(at: visiblePoint, over: [hover]))
        XCTAssertEqual((hit.value as? ChatLoomDrawnRichTextHost.Link)?.copyText, url)
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: visiblePoint, over: [hover]), .pointingHand)
    }

    func testViewportCornersRoundOnlyEdgeCells() {
        let outer = CGRect(x: 0, y: 0, width: 100, height: 40)
        XCTAssertEqual(ChatLoomDrawnRichTextContent.viewportCorners(CGRect(x: 0, y: 0, width: 50, height: 20), outer: outer, radius: 8), .init(8, 0, 0, 0))
        XCTAssertEqual(ChatLoomDrawnRichTextContent.viewportCorners(CGRect(x: 80, y: 20, width: 60, height: 20), outer: outer, radius: 8), .init(0, 0, 0, 8))
        XCTAssertEqual(ChatLoomDrawnRichTextContent.viewportCorners(CGRect(x: 20, y: 5, width: 20, height: 10), outer: outer, radius: 8), .init(0, 0, 0, 0))
    }

    func testFormulasRenderThroughTheBoundedRegistry() throws {
        let content = try XCTUnwrap(self.content([.formula(latex: "x^2")]))
        let images = elements(content).filter { $0.kind == .image } + groups(content).flatMap { group in
            group.1.compactMap { piece -> ChatLoomDrawnElement? in
                if case let .element(element) = piece { return element }
                return nil
            }
        }
        XCTAssertTrue(images.allSatisfy { $0.name?.hasPrefix(ChatLoomDrawnGeneratedImages.prefix) == true })
    }

    func testCornerFitRoundsOnlyCellsThatOwnAnOuterCorner() {
        let outer = CGRect(x: 0, y: 0, width: 100, height: 60)
        XCTAssertEqual(ChatLoomDrawnRichTextContent.corners(of: CGRect(x: 0, y: 0, width: 50, height: 30), in: outer, radius: 8),
                       ChatLoomDrawnElement.Corners(8, 0, 0, 0))
        XCTAssertEqual(ChatLoomDrawnRichTextContent.corners(of: CGRect(x: 50, y: 30, width: 50, height: 30), in: outer, radius: 8),
                       ChatLoomDrawnElement.Corners(0, 0, 0, 8))
        XCTAssertNil(ChatLoomDrawnRichTextContent.corners(of: CGRect(x: 0, y: 4, width: 50, height: 20), in: outer, radius: 8))
        XCTAssertNil(ChatLoomDrawnRichTextContent.corners(of: CGRect(x: 0, y: 0, width: 4, height: 30), in: outer, radius: 8))
        XCTAssertEqual(ChatLoomDrawnRichTextContent.corners(of: CGRect(x: 20, y: 20, width: 60, height: 1), in: outer, radius: 8),
                       ChatLoomDrawnElement.Corners(0, 0, 0, 0))
    }

    func testCorpusPagesAreComplete() {
        for i in Int32(0) ..< 6 {
            let (text, attributes) = ChatLoomDrawnRichText.corpusText(i)
            XCTAssertEqual(text, "")
            XCTAssertTrue(attributes.first is RichTextMessageAttribute)
            XCTAssertTrue(ChatLoomDrawnRichText.corpusPage(i).isComplete)
        }
    }

    func testBarCapsAreCachedByIdentity() {
        let a = ChatLoomDrawnRichTextImages.cap(width: 3, radius: 6, trailing: false, bottom: false, color: .red)
        let b = ChatLoomDrawnRichTextImages.cap(width: 3, radius: 6, trailing: false, bottom: false, color: .red)
        XCTAssertNotNil(a)
        XCTAssertTrue(a === b)
    }

    func testEngineRevealIsOn() {
        XCTAssertTrue(ChatLoomDrawnRichText.engineReveal)
    }

    func testRevealPiecesMapToTopLevelItems() {
        XCTAssertEqual(ChatLoomDrawnRichTextReveal.topIndex("rt3.1"), 3)
        XCTAssertEqual(ChatLoomDrawnRichTextReveal.topIndex("rt12.4.2"), 12)
        XCTAssertNil(ChatLoomDrawnRichTextReveal.topIndex("richtext:showMore"))
        XCTAssertNil(ChatLoomDrawnRichTextReveal.topIndex("rtPanel1"))
        XCTAssertEqual(ChatLoomDrawnRichTextReveal.characters(.full), ChatLoomDrawnRichTextReveal.fullCount)
        XCTAssertEqual(ChatLoomDrawnRichTextReveal.characters(.hidden), 0)
        XCTAssertEqual(ChatLoomDrawnRichTextReveal.characters(.clipText(charCount: 7)), 7)
    }

    func testSimulatedRevealMatchesTheLegacyControllerAndFinishes() {
        let start = 100.0
        var stream = ChatLoomDrawnRichTextReveal.Stream(start: start, initialCount: 0, initialLength: 40, observations: [(start, 40), (start + 0.5, 90)],
                                                        finalized: nil, latest: 90, noAnimate: false)
        let now = start + 1
        let live = ChatLoomDrawnRichTextReveal.simulate(stream, now: now)
        XCTAssertFalse(live.complete)
        XCTAssertEqual(live.samples.map(\.count), live.samples.map(\.count).sorted())

        let controller = TextRevealController(initialRevealedCount: 0, initialLength: 40, durationMultiplier: ChatLoomDrawnRichTextReveal.durationMultiplier)
        var t = start
        var applied = 0
        let observations = [(start, 40), (start + 0.5, 90)]
        while t < now {
            while applied < observations.count, observations[applied].0 <= t {
                controller.observeUpdate(latestLength: observations[applied].1, at: observations[applied].0)
                applied += 1
            }
            _ = controller.tick(now: t)
            t += ChatLoomDrawnRichTextReveal.frame
        }
        XCTAssertEqual(live.samples.first?.count, controller.tick(now: t).revealedGlyphCount)

        stream.finalized = (now, 90)
        let finished = ChatLoomDrawnRichTextReveal.simulate(stream, now: now)
        XCTAssertTrue(finished.complete)
        XCTAssertEqual(finished.samples.last?.count, 90)
    }

    func testNoAnimateSegmentsRevealAtOnce() {
        let stream = ChatLoomDrawnRichTextReveal.Stream(start: 0, initialCount: 12, initialLength: 12, observations: [], finalized: nil, latest: 12, noAnimate: true)
        let run = ChatLoomDrawnRichTextReveal.simulate(stream, now: 5)
        XCTAssertTrue(run.complete)
        XCTAssertEqual(run.samples, [ChatLoomDrawnRichTextReveal.Keyframe(time: 0, count: 12)])
    }

    func testBlankBodyIsAReusedPlaceholder() {
        let first = ChatLoomDrawnRichTextReveal.blank()
        XCTAssertNotNil(first)
        XCTAssertTrue(first === ChatLoomDrawnRichTextReveal.blank())
        XCTAssertNotNil(first.flatMap(ChatLoomDrawnRichTextHost.entry))
    }

    private func plainEntry(_ text: String) -> ChatLoomDrawnRichTextHost.Entry {
        let string = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black])
        return ChatLoomDrawnRichTextHost.Entry(lines: [CTLineCreateWithAttributedString(string)], origins: [CGPoint(x: 0, y: 14)],
                                               size: CGSize(width: 120, height: 18), lineHeight: 16, string: string)
    }

    func testEveryRichBlockSelectsItsRealTextAndOnlyThePlaceholderBodyIsSkipped() throws {
        let entry = plainEntry("Memory in idle: 526 to 120 MB")
        let placeholder = try XCTUnwrap(ChatLoomDrawnRichTextHost.placeholder(entry))
        let host = try XCTUnwrap(entry.host(id: "selectable", palette: 0, layout: placeholder)?.layout)
        let block = ChatHostSelectableText(host: host, string: entry.string, interactions: TextViewInteractions(), alwaysStaticItems: true, disableTooltips: true)
        block.selectAll(at: CGPoint(x: 10, y: 8))
        XCTAssertGreaterThan(block.selectedRange.range.length, 0)
        XCTAssertFalse(block.drawnSelectionRects(size: entry.size).isEmpty)
        let hover = ChatLoomDrawnRowInteraction.HoverText(frame: CGRect(x: 10, y: 20, width: 120, height: 18), layout: block, selectable: true, richText: entry)
        XCTAssertTrue(hover.contains(CGPoint(x: 60, y: 30)))
        XCTAssertFalse(hover.contains(CGPoint(x: 60, y: 60)))
        let linkOnly = ChatLoomDrawnRowInteraction.HoverText(frame: hover.frame, layout: placeholder, selectable: false, richText: entry)
        XCTAssertFalse(linkOnly.contains(CGPoint(x: 60, y: 30)))

        let body = ChatLoomTextBubble.Text(placeholder, drawingSize: entry.size, origin: .zero)
        let texts = ChatLoomTextBubble.drawnTexts(body: body, time: nil, stamp: .zero, parts: [], richTexts: [ChatLoomDrawnText(frame: hover.frame, layout: block, role: .other, richText: entry)], chrome: nil)
        XCTAssertEqual(texts.filter { $0.role == .body }.map(\.selectable), [false])
        XCTAssertEqual(texts.filter { $0.role == .other }.map(\.selectable), [true])
        let plain = TextViewLayout(NSAttributedString(string: "plain"))
        plain.measure(width: 100)
        let plainTexts = ChatLoomTextBubble.drawnTexts(body: ChatLoomTextBubble.Text(plain, drawingSize: plain.layoutSize, origin: .zero), time: nil, stamp: .zero, parts: [], richTexts: [], chrome: nil)
        XCTAssertEqual(plainTexts.filter { $0.role == .body }.map(\.selectable), [true])
    }

    func testNumberedListMarkersAreFlaggedSoSelectionCopiesOnlyTheItems() throws {
        let blocks: [InstantPageBlock] = [.list(items: [.text(.plain("One"), "1.", nil), .text(.plain("Two"), "2.", nil)], ordered: true), .paragraph(.plain("After"))]
        let rich = try XCTUnwrap(content(blocks))
        let entries = texts(rich).map(\.0)
        XCTAssertEqual(entries.filter(\.isListMarker).count, 2)
        XCTAssertEqual(entries.filter { !$0.isListMarker }.map { $0.string.string }, ["One", "Two", "After"])
    }

    func testButtonsCodeHeadersAndDetailsTitlesAreNotSelectableAndExcludeInlineButtons() throws {
        let payload = MemoryBuffer(data: Data("tap".utf8))
        let rowButton = InstantPageButton(text: .plain("Real Estate"), action: .callback(requiresPassword: false, data: payload), color: nil)
        let inlineButton = InstantPageButton(text: .plain("Open"), action: .callback(requiresPassword: false, data: payload), color: nil)
        let blocks: [InstantPageBlock] = [
            .buttonRow(alignment: .justify, buttons: [rowButton]),
            .paragraph(.concat([.plain("Before "), .textButton(inlineButton), .plain(" after")])),
            .preformatted(text: .plain("let x = 1"), language: "swift"),
            .details(title: .plain("Summary"), blocks: [.paragraph(.plain("Expanded body"))], expanded: true)
        ]
        let rich = try XCTUnwrap(content(blocks, origin: .zero))
        let entries = texts(rich)
        let byString: (String) -> (ChatLoomDrawnRichTextHost.Entry, CGPoint)? = { target in
            entries.first { $0.0.string.string == target }
        }
        XCTAssertEqual(byString("Real Estate")?.0.isSelectable, false)
        XCTAssertEqual(byString("Open")?.0.isSelectable, false)
        XCTAssertEqual(byString("swift")?.0.isSelectable, false)
        XCTAssertEqual(byString("Summary")?.0.isSelectable, false)
        XCTAssertEqual(byString("let x = 1")?.0.isSelectable, true)
        XCTAssertEqual(byString("Expanded body")?.0.isSelectable, true)

        let paragraph = try XCTUnwrap(entries.first { $0.0.string.string.contains("Before ") })
        XCTAssertTrue(paragraph.0.isSelectable)
        XCTAssertEqual(paragraph.0.excludedRects.count, 1)
        let excluded = try XCTUnwrap(paragraph.0.excludedRects.first)
        let placeholder = try XCTUnwrap(ChatLoomDrawnRichTextHost.placeholder(paragraph.0))
        let hover = ChatLoomDrawnRowInteraction.HoverText(frame: CGRect(origin: paragraph.1, size: paragraph.0.size), layout: placeholder, selectable: true, richText: paragraph.0)
        let buttonPoint = CGPoint(x: hover.frame.minX + excluded.midX, y: hover.frame.minY + excluded.midY)
        let textPoint = CGPoint(x: hover.frame.minX + 6, y: hover.frame.minY + excluded.midY)
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: textPoint, over: [hover]), .iBeam)
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: buttonPoint, over: [hover]), .arrow)
    }
}
