import AppKit
import ColorPalette
import InAppSettings
import InstantPageRendering
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import ThemeSettings
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import ChatMessageContent
import InputDataUI

final class InstantPageOverlayTests: XCTestCase {
    private let url = "https://telegram.org"
    private let pageTheme = instantPageThemeForType(.light, settings: InstantViewAppearance.defaultSettings)

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        System.updateScaleFactor(2)
        System.liquidGlass = false
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            PlatformColor.black.nsColor.setFill()
            rect.fill()
            return true
        }
        TelegramThemeHooks.install(.init(
            image: { _ in LoomImage(image) }, icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }
        ))
        let presentation = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        telegramUpdateTheme(presentation, window: nil, animated: false)
        InstantPageRenderHooks.install(.init(renderMath: { _, _, _, _, _ in nil }))
    }

    func layout(_ blocks: [InstantPageBlock]) -> InstantPageV2Layout {
        let page = InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let content = TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: page)
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Loaded(content))
        return layoutInstantPageV2(webpage: webpage, instantPage: page, boundingWidth: 320, horizontalInset: 0, theme: pageTheme)
    }

    func host(_ layout: InstantPageV2Layout) throws -> (ArticlePreview, NSWindow) {
        let view = try XCTUnwrap(ArticlePreview())
        view.view.frame = CGRect(origin: .zero, size: layout.contentSize)
        let window = NSWindow(contentRect: view.view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view.view
        view.update(layout: layout, theme: pageTheme)
        return (view, window)
    }

    private func mouseDown(_ view: ArticlePreview, at point: CGPoint, in window: NSWindow, clicks: Int = 1) throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: view.view.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1))
        view.view.updateNow()
        view.view.mouseDown(with: event)
        view.view.updateNow()
    }

    private func target(_ view: ArticlePreview, at point: CGPoint) -> Element? {
        view.view.deepestElement(at: point) { !$0.style.disabled && $0.style.onTap != nil }
    }

    private func tooltip(_ view: ArticlePreview, at point: CGPoint) -> String? {
        view.view.updateNow()
        return view.view.tooltipRegions.first { $0.rect.contains(point) }?.text
    }

    func testPreviewRoutesDetailsAndCodeToLoomWithoutStealingParagraphSelection() throws {
        let layout = layout([.paragraph(.plain("Introduction")), .details(title: .plain("Read more"), blocks: [.paragraph(.plain("Expanded"))], expanded: false),
                             .preformatted(text: .plain("let n = 3"), language: "swift")])
        let (view, window) = try host(layout)
        defer { window.close() }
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

    func testMixedTextUsesLoomAndKeepsLinkAndSpoilerRouting() throws {
        let link = RichText.strikethrough(.url(text: .plain("Read more"), url: url, webpageId: nil))
        let spoiler = RichText.textSpoiler(text: .plain("Spoiler"))
        let sample = layout([.paragraph(link), .paragraph(spoiler)])
        let (view, window) = try host(sample)
        defer { window.close() }
        let preview = view.view
        preview.updateNow()
        XCTAssertNotNil(preview.element(id: "article-paragraph/0"))
        XCTAssertNotNil(preview.element(id: "article-paragraph/1"))
        XCTAssertNil(preview.element(id: "article-fallback-ink"))
        XCTAssertFalse(preview.subviews.contains { String(describing: type(of: $0)) == "ArticleTextControl" })

        func point(_ itemIndex: Int) throws -> CGPoint {
            guard case let .text(item) = sample.items[itemIndex] else {
                XCTFail("Missing paragraph")
                return .zero
            }
            let line = try XCTUnwrap(item.textItem.lines.first)
            let frame = item.textItem.alignedLineFrame(line).offsetBy(dx: item.frame.minX, dy: item.frame.minY)
            return CGPoint(x: frame.minX + 5, y: frame.midY)
        }
        let linkPoint = try point(0)
        XCTAssertEqual(target(view, at: linkPoint)?.style.cursor, "pointingHand")
        var tapped: String?
        view.openUrl = { value, _ in tapped = value.url }
        try mouseDown(view, at: linkPoint, in: window)
        XCTAssertEqual(tapped, url)

        _ = preview.handle("reveal")
        preview.updateNow()
        guard case let .text(item) = sample.items[1] else { return XCTFail("Missing spoiler paragraph") }
        XCTAssertTrue(item.textItem.isSpoilerRevealed)
        XCTAssertNotNil(preview.element(id: "article-paragraph/1"))
    }

    func testThinkingParagraphUsesLoomShimmerAndKeepsTextInteraction() throws {
        let sample = layout([.paragraph(.plain("Before")), .thinking(.plain("Thinking")), .paragraph(.plain("After"))])
        guard case let .text(thinking) = sample.items[1], thinking.isThinking else { return XCTFail("Missing thinking paragraph") }
        let (view, window) = try host(sample)
        defer { window.close() }
        let preview = view.view
        preview.updateNow()

        let shimmer = try XCTUnwrap(preview.element(id: "article-thinking/0/shimmer"))
        let expanded = thinking.frame.insetBy(dx: -4, dy: -4)
        XCTAssertEqual(preview.rect(of: shimmer), expanded)
        let layer = try XCTUnwrap(shimmer.renderObject as? CALayer)
        let mask = try XCTUnwrap(layer.mask as? CAGradientLayer)
        XCTAssertEqual(mask.bounds.width, expanded.width + 2 * (expanded.width + 200))
        XCTAssertEqual(mask.bounds.height, expanded.height)
        XCTAssertEqual(mask.position, CGPoint(x: -100, y: expanded.height / 2))
        let sweep = try XCTUnwrap(mask.animation(forKey: "pendingShimmer") as? CABasicAnimation)
        XCTAssertTrue(sweep.isAdditive)
        XCTAssertEqual(sweep.duration, 1)
        XCTAssertEqual(sweep.repeatCount, .infinity)
        XCTAssertEqual((sweep.toValue as? NSNumber)?.doubleValue, Double(expanded.width + 200))
        XCTAssertTrue(preview.subviews.isEmpty)

        let line = try XCTUnwrap(thinking.textItem.lines.first)
        let lineFrame = thinking.textItem.alignedLineFrame(line).offsetBy(dx: thinking.frame.minX, dy: thinking.frame.minY)
        let point = CGPoint(x: lineFrame.midX, y: lineFrame.midY)
        XCTAssertEqual(target(view, at: point)?.style.cursor, "iBeam")
    }

    func testTableWheelMovesLoomThumbAndClampsAtBothEnds() throws {
        let cell = InstantPageTableCell(text: .plain("Header"), header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1)
        let layout = layout([.table(title: .empty, rows: [.init(cells: Array(repeating: cell, count: 15))], bordered: true, striped: false, compact: false)])
        guard case let .table(table)? = layout.items.first, table.isHorizontallyScrollable else { return XCTFail("Missing wide table") }
        let (view, window) = try host(layout)
        defer { window.close() }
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
        func mouse(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
            let location = preview.convert(CGPoint(x: x, y: track.midY), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        let start = preview.rect(of: thumb).midX
        preview.mouseDown(with: try mouse(.leftMouseDown, x: start))
        preview.mouseDragged(with: try mouse(.leftMouseDragged, x: start + 27))
        preview.mouseUp(with: try mouse(.leftMouseUp, x: start + 27))
        preview.updateNow()
        XCTAssertEqual(preview.rect(of: thumb).midX, start + 27, accuracy: 0.5)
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
        let (view, window) = try host(layout([first, paragraph, second]))
        defer { window.close() }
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

    func testHiddenTableTitleAndVisibleCellLinkUseDifferentConfirmation() throws {
        let title = RichText.url(text: .plain("Open Telegram"), url: url, webpageId: nil)
        let cell = InstantPageTableCell(text: .url(text: .plain(url), url: url, webpageId: nil), header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1)
        let layout = layout([.paragraph(.plain("Before")), .table(title: title, rows: [.init(cells: [cell])], bordered: true, striped: false, compact: false)])
        guard case let .table(table)? = layout.items.last else { return XCTFail("Missing table") }
        let titleFrame = try XCTUnwrap(table.titleFrame)
        let titleLayout = try XCTUnwrap(table.titleSubLayout)
        let cellLayout = try XCTUnwrap(table.cells.first?.subLayout)
        let cellFrame = try XCTUnwrap(table.cells.first?.frame)
        let (view, window) = try host(layout)
        defer { window.close() }
        var confirmations: [Bool] = []
        view.openUrl = { link, confirm in
            XCTAssertEqual(link.url, self.url)
            confirmations.append(confirm)
        }

        for (subLayout, offset) in [(titleLayout, titleFrame.origin), (cellLayout, CGPoint(x: cellFrame.minX, y: cellFrame.minY + titleFrame.height))] {
            guard case let .text(text)? = subLayout.items.first else { return XCTFail("Missing link text") }
            let line = try XCTUnwrap(text.textItem.lines.first)
            let frame = text.textItem.alignedLineFrame(line)
            let point = CGPoint(x: table.frame.minX + offset.x + text.frame.minX + frame.minX + 10,
                                y: table.frame.minY + offset.y + text.frame.minY + frame.midY)
            XCTAssertEqual(tooltip(view, at: point), confirmations.isEmpty ? url : nil)
            try mouseDown(view, at: point, in: window)
        }
        XCTAssertEqual(confirmations, [true, false])
    }

    func testTableSpoilerClickRevealsText() throws {
        let cell = InstantPageTableCell(text: .textSpoiler(text: .plain("Secret")), header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1)
        let layout = layout([.table(title: .empty, rows: [.init(cells: [cell])], bordered: true, striped: false, compact: false)])
        guard case let .table(table)? = layout.items.first,
              let cell = table.cells.first,
              case let .text(text)? = cell.subLayout?.items.first else { return XCTFail("Missing spoiler text") }
        let line = try XCTUnwrap(text.textItem.lines.first)
        let spoiler = try XCTUnwrap(line.spoilerItems.first)
        let point = CGPoint(x: table.frame.minX + cell.frame.minX + text.frame.minX + text.textItem.alignedLineFrame(line).minX + spoiler.frame.midX,
                            y: table.frame.minY + cell.frame.minY + text.frame.minY + spoiler.frame.midY)
        let (view, window) = try host(layout)
        defer { window.close() }
        XCTAssertFalse(text.textItem.isSpoilerRevealed)
        try mouseDown(view, at: point, in: window)
        XCTAssertTrue(text.textItem.isSpoilerRevealed)
    }

    func testButtonTooltipDecodesDestination() throws {
        let button = InstantPageButton(text: .plain("Open"), action: .url("https://telegram.org/a%20b"), color: nil)
        let layout = layout([.buttonRow(alignment: .left, buttons: [button])])
        guard case let .buttonRow(row)? = layout.items.first else { return XCTFail("Missing button row") }
        let frame = try XCTUnwrap(row.buttons.first).frame.offsetBy(dx: row.frame.minX, dy: row.frame.minY)
        let (view, window) = try host(layout)
        defer { window.close() }
        XCTAssertEqual(tooltip(view, at: CGPoint(x: frame.midX, y: frame.midY)), "https://telegram.org/a b")
    }

    func testArticleButtonRequiresReleaseOnTheSameEnabledButton() throws {
        let open = InstantPageButton(text: .plain("Open"), action: .url(url), color: nil)
        let disabled = InstantPageButton(text: .plain("Disabled"), action: .disabled, color: nil)
        let layout = layout([.buttonRow(alignment: .left, buttons: [open, disabled])])
        guard case let .buttonRow(row)? = layout.items.first else { return XCTFail("Missing button row") }
        let targets = row.buttons.map {
            let frame = $0.frame.offsetBy(dx: row.frame.minX, dy: row.frame.minY)
            return CGPoint(x: frame.midX, y: frame.midY)
        }
        XCTAssertEqual(targets.count, 2)
        guard targets.count == 2 else { return }
        let (view, window) = try host(layout)
        defer { window.close() }
        var actions: [ReplyMarkupButtonAction] = []
        view.buttonTapped = { actions.append($0.action) }
        func mouseUp(at point: CGPoint) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: view.view.convert(point, to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
            view.view.mouseUp(with: event)
        }

        try mouseDown(view, at: targets[0], in: window)
        try mouseUp(at: targets[1])
        try mouseDown(view, at: targets[1], in: window)
        try mouseUp(at: targets[1])
        XCTAssertTrue(actions.isEmpty)
        try mouseDown(view, at: targets[0], in: window)
        try mouseUp(at: targets[0])
        XCTAssertEqual(actions, [.url(url)])

        try mouseDown(view, at: targets[0], in: window)
        let slid = CGPoint(x: targets[0].x + 9, y: targets[0].y + 2)
        view.view.mouseDragged(with: try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDragged, location: view.view.convert(slid, to: nil),
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
        try mouseUp(at: slid)
        XCTAssertEqual(actions, [.url(url), .url(url)])

        try mouseDown(view, at: targets[0], in: window)
        view.update(layout: self.layout([.buttonRow(alignment: .left, buttons: [open, disabled])]), theme: pageTheme)
        try mouseUp(at: targets[0])
        XCTAssertEqual(actions.count, 2)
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
        let (view, window) = try host(layout)
        defer { window.close() }
        try mouseDown(view, at: point, in: window, clicks: 2)
        let wordWidth = line.selectRect.width
        XCTAssertGreaterThan(wordWidth, 0)
        try mouseDown(view, at: point, in: window, clicks: 3)
        XCTAssertGreaterThan(line.selectRect.width, wordWidth)
        try mouseDown(view, at: point, in: window)
        XCTAssertEqual(line.selectRect, .zero)
    }

    func testSpoilerClickRevealsEveryTextOfTheDocument() throws {
        let secret = RichText.textSpoiler(text: .plain("Secret"))
        let cell = InstantPageTableCell(text: secret, header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1)
        let layout = layout([.paragraph(secret), .preformatted(text: secret, language: nil), .details(title: secret, blocks: [.paragraph(secret)], expanded: true),
                             .table(title: secret, rows: [.init(cells: [cell])], bordered: true, striped: false, compact: false)])
        func texts(_ layout: InstantPageV2Layout) -> [InstantPageTextItem] {
            layout.items.flatMap { item -> [InstantPageTextItem] in
                switch item {
                case let .text(text): return [text.textItem]
                case let .codeBlock(block): return [block.textItem]
                case let .details(details): return [details.titleTextItem] + (details.innerLayout.map(texts) ?? [])
                case let .table(table): return ([table.titleSubLayout] + table.cells.map(\.subLayout)).compactMap { $0 }.flatMap(texts)
                default: return []
                }
            }
        }
        guard case let .text(text)? = layout.items.first else { return XCTFail("Missing spoiler text") }
        let spoiler = try XCTUnwrap(text.textItem.lines.first?.spoilerItems.first)
        let (view, window) = try host(layout)
        defer { window.close() }
        try mouseDown(view, at: CGPoint(x: text.frame.minX + spoiler.frame.midX, y: text.frame.minY + spoiler.frame.midY), in: window)
        XCTAssertEqual(texts(layout).map(\.isSpoilerRevealed), Array(repeating: true, count: 6))
    }

    private final class Responder: NSView {
        var presses = 0
        var releases = 0
        override var isFlipped: Bool { true }
        override func mouseDown(with event: NSEvent) { presses += 1 }
        override func mouseUp(with event: NSEvent) { releases += 1 }
    }

    func testUnclaimedClicksReachTheHostAndClaimedOnesDoNot() throws {
        let link = RichText.url(text: .plain("Read more"), url: url, webpageId: nil)
        let sample = layout([.paragraph(.plain("Plain")), .paragraph(link)])
        let (view, window) = try host(sample)
        defer { window.close() }
        let parent = Responder(frame: view.view.frame)
        window.contentView = parent
        parent.addSubview(view.view)
        func up(at point: CGPoint) throws {
            view.view.mouseUp(with: try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: view.view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0)))
        }
        guard case let .text(plain) = sample.items[0], case let .text(linked) = sample.items[1] else { return XCTFail("Missing paragraphs") }
        let text = CGPoint(x: plain.frame.minX + 8, y: plain.frame.midY)
        try mouseDown(view, at: text, in: window)
        try up(at: text)
        XCTAssertEqual([parent.presses, parent.releases], [1, 1])
        let gap = CGPoint(x: sample.contentSize.width - 2, y: plain.frame.maxY + 1)
        try mouseDown(view, at: gap, in: window)
        try up(at: gap)
        XCTAssertEqual([parent.presses, parent.releases], [2, 2])
        let target = CGPoint(x: linked.frame.minX + 8, y: linked.frame.midY)
        try mouseDown(view, at: target, in: window)
        try up(at: target)
        XCTAssertEqual([parent.presses, parent.releases], [2, 2])
        var opened = 0
        view.openUrl = { _, _ in opened += 1 }
        view.view.mouseDown(with: try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: view.view.convert(target, to: nil), modifierFlags: .control,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
        XCTAssertEqual(opened, 1)
        XCTAssertTrue(view.view.trackingAreas.contains { $0.options.contains(.activeInActiveApp) })
    }

    func testPlainClicksInAnExpandedSectionStayInTheArticle() throws {
        let sample = layout([.paragraph(.plain("Outer words")), .details(title: .plain("Open"), blocks: [.paragraph(.plain("Inner words"))], expanded: true)])
        let (view, window) = try host(sample)
        defer { window.close() }
        let parent = Responder(frame: view.view.frame)
        window.contentView = parent
        parent.addSubview(view.view)
        guard case let .text(outer) = sample.items[0], case let .text(inner)? = view.bodies.values.first.flatMap({ _ in
            sample.items.compactMap { item -> InstantPageV2LaidOutItem? in if case let .details(d) = item { return d.innerLayout?.items.first }; return nil }.first
        }) else { return XCTFail("Missing text") }
        try mouseDown(view, at: CGPoint(x: outer.frame.minX + 8, y: outer.frame.midY), in: window, clicks: 2)
        let line = try XCTUnwrap(outer.textItem.lines.first)
        XCTAssertFalse(line.selectRect.isEmpty)
        let body = try XCTUnwrap(view.bodies.values.first)
        try mouseDown(body, at: CGPoint(x: inner.frame.minX + 8, y: inner.frame.midY), in: window)
        XCTAssertEqual(parent.presses, 0)
        XCTAssertFalse(line.selectRect.isEmpty)
    }

    func testSectionLinkToAClosedSectionShowsItsTextOverTheLine() throws {
        let closed = InstantPageBlock.details(title: .plain("More"), blocks: [.paragraph(.anchor(text: .plain("Inside text"), name: "part"))], expanded: false)
        let sample = layout([.paragraph(.url(text: .plain("Jump"), url: "#part", webpageId: nil)), closed])
        let (view, window) = try host(sample)
        defer { window.close() }
        var shown: [(text: String, rect: CGRect)] = []
        let presenter = LoomTooltip.onShow
        LoomTooltip.onShow = { region, text, _ in shown.append((text, region.rect)) }
        defer { LoomTooltip.onShow = presenter }
        guard case let .text(text) = sample.items[0] else { return XCTFail("Missing paragraph") }
        let line = try XCTUnwrap(text.textItem.lines.first)
        let frame = text.textItem.alignedLineFrame(line).offsetBy(dx: text.frame.minX, dy: text.frame.minY)
        let point = CGPoint(x: frame.minX + 6, y: frame.midY)
        var opened = 0
        view.openUrl = { _, _ in opened += 1 }
        try mouseDown(view, at: point, in: window)
        XCTAssertEqual(opened, 1)
        XCTAssertTrue(shown.isEmpty)
        view.view.runtime.set("anchors", .list([.record(["name": "part", "rect": .null, "text": "Inside text"])]))
        try mouseDown(view, at: point, in: window)
        XCTAssertEqual(opened, 1)
        XCTAssertEqual(shown.first?.text, "Inside text")
        XCTAssertEqual(try XCTUnwrap(shown.first?.rect).minY, frame.minY, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(shown.first?.rect).minX, point.x, accuracy: 0.5)
    }
}
