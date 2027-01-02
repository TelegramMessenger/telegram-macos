import InstantPageRendering
import TelegramCore
@testable import ChatUI

final class ChatLoomDrawnRichTextTests: ChatUITestCase {
    private func layout(_ blocks: [InstantPageBlock], width: CGFloat = 280) -> (InstantPageV2Layout, InstantPageTheme) {
        let pageTheme = ChatInstantPageTheme.buildInstantPageTheme(for: theme, isIncoming: true, isBubbled: true)
        let page = InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil)
        return (layoutInstantPageV2(webpage: TelegramMediaWebpage(page: page), instantPage: page, boundingWidth: width, horizontalInset: 0, theme: pageTheme), pageTheme)
    }

    private func content(_ blocks: [InstantPageBlock], origin: CGPoint = CGPoint(x: 10, y: 20), spoilersRevealed: Bool = false) -> ChatLoomDrawnRichTextContent? {
        let (layout, theme) = self.layout(blocks)
        var content = ChatLoomDrawnRichTextContent(theme: theme, spoilersRevealed: spoilersRevealed)
        return content.map(MeasuredRichPieces(layout), at: origin) ? content : nil
    }

    private func texts(_ content: ChatLoomDrawnRichTextContent) -> [(ChatLoomDrawnRichTextHost.Entry, CGPoint)] {
        content.pieces.compactMap { if case let .text(entry, origin, _) = $0 { return (entry, origin) }; return nil }
    }

    private func elements(_ content: ChatLoomDrawnRichTextContent) -> [ChatLoomDrawnElement] {
        content.pieces.compactMap { if case let .element(element) = $0 { return element }; return nil }
    }

    private func groups(_ content: ChatLoomDrawnRichTextContent) -> [(ChatLoomDrawnElement, [ChatLoomDrawnRichTextContent.Piece])] {
        content.pieces.compactMap { if case let .group(element, children) = $0 { return (element, children) }; return nil }
    }

    private func anchors(_ content: ChatLoomDrawnRichTextContent) -> [String] {
        content.pieces.compactMap { if case let .anchor(id, _) = $0 { return id }; return nil }
    }

    private func ids(_ content: ChatLoomDrawnRichTextContent) -> [String] {
        content.pieces.compactMap(ChatLoomDrawnRichTextReveal.pieceId)
    }

    private func textEntry(_ text: String, y: CGFloat = 14, width: CGFloat = 120, links: [(NSRange, InstantPageUrlItem)] = []) -> ChatLoomDrawnRichTextHost.Entry {
        let label = LoomCoreTextBackend.Label(text, font: .systemFont(ofSize: 13), color: PlatformColor.black.cgColor)
        return .init(origins: [CGPoint(x: 0, y: y)], size: CGSize(width: width, height: 18), lineHeight: 16, label: label, links: links)
    }

    func testNestedRecordKeepsLineOriginsAndSelectionInReadingOrder() throws {
        let blocks: [InstantPageBlock] = [.paragraph(.plain("Before")), .details(title: .plain("More"), blocks: [
            .paragraph(.plain("זהו טקסט ארוך שנשבר על פני שורות רבות בשיחה הזאת")),
            .details(title: .plain("Folded"), blocks: [.paragraph(.plain("Hidden"))], expanded: false)
        ], expanded: true), .paragraph(.plain("After"))]
        let (source, theme) = layout(blocks, width: 140)
        let record = MeasuredRichPieces(source)
        XCTAssertEqual(record.collapsed, [1])
        XCTAssertEqual(record.revealCount, 3)
        guard case let .details(outer) = record.records[record.root.lowerBound + 1], let body = outer.body,
              case let .text(_, text, _) = record.records[body.lowerBound], case let .details(original) = source.items[1],
              case let .text(line)? = original.innerLayout?.items.first else { return XCTFail("Missing expanded text") }
        XCTAssertGreaterThan(text.lines.count, 1)
        XCTAssertEqual(text.aligned, line.textItem.lines.map(line.textItem.alignedLineFrame))
        var drawn = ChatLoomDrawnRichTextContent(theme: theme)
        XCTAssertTrue(drawn.map(record, at: .zero))
        let entries = texts(drawn).map { $0.0 }.filter(\.isSelectable)
        XCTAssertEqual(entries.map(\.label.string), ["Before", text.text.string, "After"])
    }

    func testWordsAreCoveredStruckMarkedAndClickedInEveryDirection() throws {
        for (before, word, after) in [("The price ", "48213", " is old"), ("המחיר ", "48213", " ירד היום"), ("شاهد ", "sunflower", " الآن"),
                                      ("My friend ", "דניאל", " is here"), ("המחיר ", "הישן", " ירד היום")] {
            let part = RichText.url(text: .strikethrough(.marked(.plain(word))), url: "https://telegram.org", webpageId: nil)
            let drawn = try [part, .concat([.plain(before), part, .plain(after)]), .concat([.plain(before), .textSpoiler(text: part), .plain(after)])].map { text in
                let content = try XCTUnwrap(content([.paragraph(text)], origin: .zero))
                return (entry: try XCTUnwrap(texts(content).first).0, mark: elements(content).first?.frame)
            }
            let shown = drawn[1].entry, cover = try XCTUnwrap(drawn[2].entry.spoilers.first).rect
            let link = try XCTUnwrap(shown.link(at: CGPoint(x: cover.midX, y: shown.origins[0].y - 4)), word).2
            for rect in [cover, try XCTUnwrap(shown.fills.first).rect, try XCTUnwrap(drawn[1].mark), link] {
                XCTAssertEqual(rect.width, drawn[0].entry.label.line.width, accuracy: 6, "\(word) \(rect)")
                XCTAssertTrue(rect.minX > 10 && rect.maxX < shown.label.line.width - 10, "\(word) \(rect)")
            }
        }
    }

    func testDrawingSourcePrebuiltLinksIndependenceAndBlankReuse() throws {
        let prefix = "A rich paragraph that wraps across more than one line of the chat bubble width. "
        let url = "https://telegram.org"
        let rich = try XCTUnwrap(content([.paragraph(.concat([.plain(prefix), .textAutoUrl(text: .plain(url))]))]))
        let (entry, _) = try XCTUnwrap(texts(rich).first)
        XCTAssertEqual(entry.links.map(\.range), [NSRange(location: prefix.utf16.count, length: url.utf16.count)])
        XCTAssertEqual(entry.links.map(\.value.url), [url])

        let linked = textEntry("Link", width: 40, links: [(NSRange(location: 0, length: 4), InstantPageUrlItem(url: url, webpageId: nil))])
        let source = try XCTUnwrap(linked.drawingSource())
        let prebuilt = try XCTUnwrap(ChatLoomDrawnRichTextHost.prebuilt(source, id: "row.rt1", palette: 7))
        XCTAssertEqual(prebuilt.layout.paletteIdentity, 7)
        XCTAssertEqual(prebuilt.layout.links.map(\.target), ["row.rt1#0"])
        XCTAssertEqual((prebuilt.links["row.rt1#0"]?.value as? InstantPageUrlItem)?.url, url)
        XCTAssertTrue(prebuilt.links["row.rt1#0"]?.layout === source && source.host.links.isEmpty)
        XCTAssertNil(ChatLoomDrawnRichTextHost.prebuilt(TelegramTextLayout(NSAttributedString(string: "\u{200B}"), lineLimit: 1), id: "row.s", palette: 1))

        let heading = try XCTUnwrap(textEntry("Heading", y: 14).drawingSource())
        let cell = try XCTUnwrap(textEntry("44", y: 15).drawingSource())
        XCTAssertFalse(heading === cell)
        XCTAssertEqual(heading.host.string as String, "Heading")
        XCTAssertEqual(cell.host.string as String, "44")

        let blank = ChatLoomDrawnRichTextReveal.blank()
        XCTAssertTrue(blank != nil && blank === ChatLoomDrawnRichTextReveal.blank() && (blank?.host.string as String?) == " ")
    }

    func testInlineEmojiAndSpoilerConcealment() throws {
        let plainEmoji = try XCTUnwrap(content([.paragraph(.concat([.plain("Before "), .textCustomEmoji(fileId: 123456, alt: "⭐"), .plain(" after")]))]))
        let emojiPrebuilt = try XCTUnwrap(ChatLoomDrawnRichTextHost.prebuilt(try XCTUnwrap(texts(plainEmoji).first?.0.drawingSource()), id: "row.t", palette: 7))
        XCTAssertEqual(emojiPrebuilt.layout.emojis.count, 1)
        XCTAssertEqual(emojiPrebuilt.layout.emojis.first?.range, NSRange(location: 7, length: 1))
        XCTAssertTrue(emojiPrebuilt.layout.emojis.first?.id.contains(":123456:") == true)

        let url = RichText.url(text: .plain("hidden"), url: "https://telegram.org", webpageId: nil)
        let spoilerBlocks: [InstantPageBlock] = [.paragraph(.concat([.plain("Before "), .textSpoiler(text: .concat([url, .textCustomEmoji(fileId: 123456, alt: "⭐")])), .plain(" after")]))]
        let concealed = try XCTUnwrap(content(spoilerBlocks, origin: .zero, spoilersRevealed: false))
        let hidden = try XCTUnwrap(ChatLoomDrawnRichTextHost.prebuilt(try XCTUnwrap(texts(concealed).first?.0.drawingSource()), id: "row.t", palette: 7)).layout
        XCTAssertTrue(hidden.spoilers.contains { NSLocationInRange(7, $0.range) && !$0.rect.isEmpty })
        XCTAssertTrue(hidden.emojis.isEmpty && hidden.links.isEmpty)

        let revealed = try XCTUnwrap(content(spoilerBlocks, origin: .zero, spoilersRevealed: true))
        let revealedEntry = try XCTUnwrap(texts(revealed).first?.0)
        XCTAssertTrue(revealedEntry.spoilers.isEmpty && revealedEntry.emojis.count == 1)
        XCTAssertEqual(revealedEntry.links.first?.value.url, "https://telegram.org")
    }

    func testBlockElementsTablesCodeAnchorsDetailsAndGeneratedImages() throws {
        let blocks: [InstantPageBlock] = [
            .list(items: [.text(.plain("First"), nil, nil), .text(.plain("Second"), nil, nil)], ordered: false),
            .list(items: [.text(.plain("One"), "1.", nil)], ordered: true),
            .divider,
            .blockQuote(blocks: [.paragraph(.plain("Quoted"))], caption: .empty, collapsed: nil),
            .preformatted(text: .plain("let x = 1"), language: "swift"),
            .formula(latex: "x^2")
        ]
        let first = try XCTUnwrap(content(blocks))
        let second = try XCTUnwrap(content(blocks))
        XCTAssertEqual(ids(first), ids(second))
        XCTAssertEqual(Set(ids(first)).count, ids(first).count)
        XCTAssertTrue(elements(first).contains { $0.kind == .circle })
        XCTAssertTrue(elements(first).allSatisfy { $0.valid && $0.image == nil })
        let allImages = elements(first).filter { $0.kind == .image } + groups(first).flatMap { $0.1.compactMap { if case let .element(e) = $0, e.kind == .image { return e }; return nil } }
        XCTAssertTrue(allImages.allSatisfy { $0.name?.hasPrefix(ChatLoomDrawnGeneratedImages.prefix) == true })
        let codeBars = elements(try XCTUnwrap(content([.preformatted(text: .plain("let x = 1"), language: "swift")]))).filter { $0.custom == "rtBar" }
        XCTAssertEqual(codeBars.count, 1)
        XCTAssertEqual(codeBars.first?.extra["trailing"], .bool(false))
        XCTAssertTrue(codeBars.first?.images.isEmpty == true)

        let divider = try XCTUnwrap(content([.divider]))
        XCTAssertTrue(divider.hasDrawable)
        XCTAssertFalse(ChatLoomDrawnRichTextContent(theme: layout([]).1).hasDrawable)

        let codeBlocks: [InstantPageBlock] = [
            .preformatted(text: .plain("let x = 1"), language: "swift"),
            .details(title: .plain("More"), blocks: [.preformatted(text: .plain("print(x)"), language: "swift")], expanded: true),
            .preformatted(text: .plain("no header"), language: nil)
        ]
        let codeContent = try XCTUnwrap(content(codeBlocks))
        let codeAnchors = codeContent.pieces.compactMap { if case let .anchor(id, _) = $0, id.hasPrefix("richtext:code:") { return id }; return nil }
        XCTAssertEqual(codeAnchors, ["richtext:code:0", "richtext:code:1"])
        XCTAssertEqual(codeContent.codes, ["let x = 1", "print(x)"])

        let collapsed = try XCTUnwrap(content([.details(title: .plain("More"), blocks: [.paragraph(.plain("Body"))], expanded: false)]))
        let expanded = try XCTUnwrap(content([.details(title: .plain("More"), blocks: [.paragraph(.plain("Body"))], expanded: true)]))
        XCTAssertEqual(elements(collapsed).first { $0.custom == "rtChevron" }?.extra["s"], .double(1))
        XCTAssertEqual(elements(expanded).first { $0.custom == "rtChevron" }?.extra["s"], .double(-1))
        XCTAssertEqual(texts(collapsed).count, 1)
        XCTAssertEqual(texts(expanded).count, 2)
        XCTAssertTrue(anchors(collapsed).contains { $0.hasPrefix("richtext:details:") })

        let label = RichText.concat([.textCustomEmoji(fileId: 123456, alt: "⭐"), .plain(" Buy")])
        let btnRow = InstantPageBlock.buttonRow(alignment: .left, buttons: [InstantPageButton(text: label, action: .url("https://telegram.org"), color: nil)])
        let inlineBtn = InstantPageBlock.paragraph(.concat([.plain("Open "), .textButton(InstantPageButton(text: label, action: .url("https://telegram.org"), color: nil))]))
        for btnBlocks in [[btnRow], [inlineBtn], [.details(title: .plain("More"), blocks: [btnRow, inlineBtn], expanded: true)]] as [[InstantPageBlock]] {
            let labels = texts(try XCTUnwrap(content(btnBlocks))).filter { $0.0.label.string.hasSuffix(" Buy") }
            XCTAssertTrue(!labels.isEmpty && labels.allSatisfy { $0.0.emojis.count == 1 && $0.0.label.firstColor == PlatformColor.clear.cgColor })
        }
    }

    func testWideScrollableTableHoverCornersAndRevealSimulation() throws {
        let cell: (RichText) -> InstantPageTableCell = { InstantPageTableCell(text: $0, header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1) }
        let wide = RichText.plain(String(repeating: "wide ", count: 30))
        let url = "https://telegram.org"
        let (tableLayout, pageTheme) = layout([.table(title: .empty, rows: [InstantPageTableRow(cells: [cell(wide), cell(wide), cell(.url(text: .plain("Telegram"), url: url, webpageId: nil))])], bordered: true, striped: false, compact: false)], width: 200)
        var tableContent = ChatLoomDrawnRichTextContent(theme: pageTheme)
        XCTAssertTrue(tableContent.map(MeasuredRichPieces(tableLayout), at: CGPoint(x: 10, y: 20)))
        guard case let .table(table)? = tableLayout.items.first(where: { if case .table = $0 { return true }; return false }), table.isHorizontallyScrollable else {
            return XCTFail("expected scrollable table")
        }
        let (scroll, children) = try XCTUnwrap(groups(tableContent).first)
        XCTAssertEqual(scroll.custom, "rtScroll")
        XCTAssertEqual(scroll.extra["cw"], .double(Double(table.contentSize.width - 1)))
        XCTAssertTrue(anchors(tableContent).contains("richtext:tableScroller") && !children.isEmpty)

        let backdrop = try XCTUnwrap(ChatLoomBubbleBackdrop.list(width: 220, height: tableLayout.contentSize.height + 20))
        var chrome = ChatLoomDrawnChrome(rowItem: nil, rowContext: nil, backdrop: backdrop, content: backdrop.frame, stamp: .zero, time: nil, state: nil, read: nil, fillMode: ChatLoomTextBubble.stretchFill, families: .richDocument)
        var body: ChatLoomTextBubble.Text?
        for piece in tableContent.pieces { XCTAssertTrue(ChatLoomDrawnRichText.place(piece, body: &body, chrome: &chrome)) }
        let placed = try XCTUnwrap(chrome.extras.texts.first)
        let baseline = try XCTUnwrap(placed.richText?.origins.first)
        let point = CGPoint(x: placed.frame.minX + baseline.x + 8, y: placed.frame.minY + baseline.y - 5)
        XCTAssertNil(ChatLoomDrawnRowInteraction.link(at: point, over: [placed.hover(selecting: false) { _ in 0 }]))
        let offset = table.contentSize.width - table.frame.width
        let hover = placed.hover(selecting: false) { XCTAssertEqual($0, scroll.id); return offset }
        let visiblePoint = CGPoint(x: point.x - offset, y: point.y)
        XCTAssertEqual((ChatLoomDrawnRowInteraction.link(at: visiblePoint, over: [hover])?.value as? ChatLoomDrawnRichTextHost.Link)?.copyText, url)
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: visiblePoint, over: [hover]), .pointingHand)

        let outer = CGRect(x: 0, y: 0, width: 100, height: 60)
        XCTAssertEqual(ChatLoomDrawnRichTextContent.viewportCorners(CGRect(x: 0, y: 0, width: 50, height: 20), outer: CGRect(x: 0, y: 0, width: 100, height: 40), radius: 8), .init(8, 0, 0, 0))
        XCTAssertEqual(ChatLoomDrawnRichTextContent.corners(of: CGRect(x: 50, y: 30, width: 50, height: 30), in: outer, radius: 8), .init(0, 0, 0, 8))
        XCTAssertNil(ChatLoomDrawnRichTextContent.corners(of: CGRect(x: 0, y: 4, width: 50, height: 20), in: outer, radius: 8))

        XCTAssertEqual(ChatLoomDrawnRichTextReveal.topIndex("rt12.4.2"), 12)
        XCTAssertNil(ChatLoomDrawnRichTextReveal.topIndex("richtext:showMore"))
        var stream = ChatLoomDrawnRichTextReveal.Stream(start: 100, initialCount: 0, initialLength: 40, observations: [(100, 40), (100.5, 90)], finalized: nil, latest: 90, noAnimate: false)
        let live = ChatLoomDrawnRichTextReveal.simulate(stream, now: 101)
        XCTAssertTrue(!live.complete && live.samples.map(\.count) == live.samples.map(\.count).sorted())
        stream.finalized = (101, 90)
        XCTAssertTrue(ChatLoomDrawnRichTextReveal.simulate(stream, now: 101).complete)
        let instant = ChatLoomDrawnRichTextReveal.simulate(.init(start: 0, initialCount: 12, initialLength: 12, observations: [], finalized: nil, latest: 12, noAnimate: true), now: 5)
        XCTAssertEqual(instant.samples, [ChatLoomDrawnRichTextReveal.Keyframe(time: 0, count: 12)])
    }

    func testRichTextSelectionEligibilityListMarkersAndCursorExclusions() throws {
        let entry = textEntry("Memory in idle: 526 to 120 MB")
        let source = try XCTUnwrap(entry.drawingSource())
        let block = ChatHostSelectableText(host: source.host.withLinks(entry.linkRanges(id: "selectable"), paletteIdentity: 0), label: entry.label, interactions: TextViewInteractions(), alwaysStaticItems: true)
        block.selectAll(at: CGPoint(x: 10, y: 8))
        XCTAssertTrue(block.selectedRange.range.length > 0 && !block.drawnSelectionRects(size: entry.size).isEmpty)
        let hover = ChatLoomDrawnRowInteraction.HoverText(frame: CGRect(x: 10, y: 20, width: 120, height: 18), layout: block, selectable: true, richText: entry)
        XCTAssertTrue(hover.contains(CGPoint(x: 60, y: 30)) && !hover.contains(CGPoint(x: 60, y: 60)))
        XCTAssertFalse(ChatLoomDrawnRowInteraction.HoverText(frame: hover.frame, layout: source, selectable: false, richText: entry).contains(CGPoint(x: 60, y: 30)))

        let drawnTexts = ChatLoomTextBubble.drawnTexts(body: ChatLoomTextBubble.Text(source, drawingSize: entry.size, origin: .zero), time: nil, stamp: .zero, parts: [], richTexts: [ChatLoomDrawnText(frame: hover.frame, layout: block, role: .other, richText: entry)], chrome: nil)
        XCTAssertEqual(drawnTexts.filter { $0.role == .body }.map(\.selectable), [false])
        XCTAssertEqual(drawnTexts.filter { $0.role == .other }.map(\.selectable), [true])

        let listRich = try XCTUnwrap(content([.heading(text: .plain("A heading long enough to wrap across two lines"), level: 1), .list(items: [.text(.plain("One"), "1.", nil), .text(.plain("Two"), "2.", nil)], ordered: true), .paragraph(.plain("After"))]))
        let listEntries = texts(listRich).map(\.0)
        let selectableEntries = listEntries.filter { !$0.isListMarker }
        XCTAssertEqual(listEntries.filter(\.isListMarker).count, 2)
        XCTAssertEqual(selectableEntries.map(\.label.string), ["A heading long enough to wrap across two lines", "One", "Two", "After"])
        let formulaEntry = try XCTUnwrap(texts(try XCTUnwrap(content([.paragraph(.concat([.plain("x = "), .formula(latex: "\\frac{\\frac{a}{b}}{\\frac{c}{d}}"), .plain(" end")]))]))).first?.0)
        XCTAssertGreaterThan(selectableEntries[0].origins.count, 1)
        for item in selectableEntries + [formulaEntry] {
            let text = ChatHostSelectableText(host: try XCTUnwrap(item.drawingSource()).host, label: item.label, interactions: TextViewInteractions(), alwaysStaticItems: true)
            text.selectedRange.range = NSRange(location: 0, length: text.value.length)
            let rects = text.drawnSelectionRects(size: item.size)
            XCTAssertEqual(rects.count, text.drawnLines.count)
            XCTAssertTrue(zip(rects, zip(text.drawnLines, text.drawnOrigins)).allSatisfy { $0.minY <= $1.1.y - max($1.0.metrics.ascent, item.lineHeight * 0.88) + 0.01 && $0.maxY >= $1.1.y + $1.0.metrics.descent - 0.01 })
            if item === formulaEntry { XCTAssertGreaterThan(item.lineHeight * 0.88, text.drawnLines[0].metrics.ascent) }
        }

        let payload = EngineMemoryBuffer(data: Data("tap".utf8))
        let rich = try XCTUnwrap(content([
            .buttonRow(alignment: .justify, buttons: [InstantPageButton(text: .plain("Real Estate"), action: .callback(requiresPassword: false, data: payload), color: nil)]),
            .paragraph(.concat([.plain("Before "), .textButton(InstantPageButton(text: .plain("Open"), action: .callback(requiresPassword: false, data: payload), color: nil)), .plain(" after")])),
            .preformatted(text: .plain("let x = 1"), language: "swift"),
            .details(title: .plain("Summary"), blocks: [.paragraph(.plain("Expanded body"))], expanded: true)
        ], origin: .zero))
        let entries = texts(rich)
        let selectableByText: (String) -> Bool? = { target in entries.first { $0.0.label.string == target }?.0.isSelectable }
        XCTAssertEqual(selectableByText("Real Estate"), false)
        XCTAssertEqual(selectableByText("Open"), false)
        XCTAssertEqual(selectableByText("swift"), false)
        XCTAssertEqual(selectableByText("Summary"), false)
        XCTAssertEqual(selectableByText("let x = 1"), true)
        XCTAssertEqual(selectableByText("Expanded body"), true)

        let paragraph = try XCTUnwrap(entries.first { $0.0.label.string.contains("Before ") })
        let excluded = try XCTUnwrap(paragraph.0.excludedRects.first)
        let paraHover = ChatLoomDrawnRowInteraction.HoverText(frame: CGRect(origin: paragraph.1, size: paragraph.0.size), layout: try XCTUnwrap(paragraph.0.drawingSource()), selectable: true, richText: paragraph.0)
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: paraHover.frame.minX + 6, y: paraHover.frame.minY + excluded.midY), over: [paraHover]), .iBeam)
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: paraHover.frame.minX + excluded.midX, y: paraHover.frame.minY + excluded.midY), over: [paraHover]), .arrow)
    }
}

extension ChatHistoryMediaModeTests {
    func testARevealThatStartsAfterTheRowIsMeasuredFinishes() throws {
        try cardContext { _, peer, interaction in
            let page = InstantPage(blocks: [.paragraph(.plain(String(repeating: "Answer ", count: 60)))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
            let message = cardMessage(id: 7_204, chat: peer, media: []).withUpdatedAuthor(peer).withUpdatedFlags([.Incoming])
                .withUpdatedAttributes([RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)])
            let item = try XCTUnwrap(prepareRows([bubbleTestEntry(message, isRead: false)], interaction: interaction, width: 460).first as? ChatCompactTextItem)
            XCTAssertNil(item.richCostMap)
            _ = instantPageStreamRevealCursors.modify { $0.merging([item.stableId: RichDraftRevealProgress(cursor: 1)]) { $1 } }
            XCTAssertNotNil(item.textRowLayout(width: 460))
            XCTAssertFalse(item.isRevealAnimationActive)
        }
    }
}
