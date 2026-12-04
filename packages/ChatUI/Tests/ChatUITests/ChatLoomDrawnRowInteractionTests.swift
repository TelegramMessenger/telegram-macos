import AppKit
import XCTest
import TGUIKit
@testable import ChatUI

final class ChatLoomDrawnRowInteractionTests: XCTestCase {
    private typealias Promotions = ChatLoomDrawnRowPromotions
    private let doubleClick: CFTimeInterval = 0.5

    private func expire(_ promotions: Promotions, at now: CFAbsoluteTime, buttons: Bool = false, probes: [Int: Promotions.Probe] = [:], missing: Set<Int> = []) -> [Int] {
        promotions.expire(now: now, buttonsPressed: buttons) { key in
            missing.contains(key) ? nil : probes[key] ?? Promotions.Probe()
        }
    }

    func testHoldReportsOnlyTheRowsItNewlyPromotes() {
        let promotions = Promotions()
        XCTAssertEqual(promotions.hold([3, 4], .pointer, now: 0, doubleClick: doubleClick), [3, 4])
        XCTAssertEqual(promotions.hold([4, 5], .pointer, now: 0.1, doubleClick: doubleClick), [5])
        XCTAssertEqual(promotions.keys, [3, 4, 5])
        XCTAssertTrue(promotions.contains(4))
        XCTAssertFalse(promotions.contains(6))
    }

    func testAClickKeepsTheRowHostedThroughTheDoubleClickInterval() {
        let promotions = Promotions()
        promotions.hold([3], .pointer, now: 10, doubleClick: doubleClick)
        XCTAssertEqual(expire(promotions, at: 10.4), [])
        XCTAssertTrue(promotions.contains(3))
        promotions.hold([3], .pointer, now: 10.4, doubleClick: doubleClick)
        XCTAssertEqual(expire(promotions, at: 10.6), [])
        XCTAssertEqual(expire(promotions, at: 10.91), [3])
        XCTAssertTrue(promotions.isEmpty)
    }

    func testAPressedButtonKeepsEveryPromotedRow() {
        let promotions = Promotions()
        promotions.hold([3, 4], .pointer, now: 0, doubleClick: doubleClick)
        XCTAssertEqual(expire(promotions, at: 30, buttons: true), [])
        XCTAssertEqual(promotions.keys, [3, 4])
        XCTAssertEqual(expire(promotions, at: 30), [3, 4])
    }

    func testTheContextMenuKeepsTheRowUntilItCloses() {
        let promotions = Promotions()
        promotions.hold([7], .menu, now: 0, doubleClick: doubleClick)
        XCTAssertEqual(expire(promotions, at: 1), [])
        XCTAssertEqual(expire(promotions, at: 3, probes: [7: .init(menuOpen: true)]), [])
        XCTAssertEqual(expire(promotions, at: 60, probes: [7: .init(menuOpen: true)]), [])
        XCTAssertEqual(expire(promotions, at: 61), [7])
    }

    func testAMenuThatNeverOpensReleasesTheRowAfterTheTimeout() {
        let promotions = Promotions()
        promotions.hold([7], .menu, now: 0, doubleClick: doubleClick)
        XCTAssertEqual(expire(promotions, at: Promotions.menuTimeout - 0.1), [])
        XCTAssertEqual(expire(promotions, at: Promotions.menuTimeout + 0.1), [7])
    }

    func testASwipeKeepsTheRowWhileTheReplyControlIsRevealed() {
        let promotions = Promotions()
        promotions.hold([2], .swipe, now: 0, doubleClick: doubleClick)
        XCTAssertEqual(expire(promotions, at: 5, probes: [2: .init(revealing: true)]), [])
        XCTAssertEqual(expire(promotions, at: 5.1), [2])
    }

    func testSelectedTextKeepsTheRowHostedUntilTheSelectionClears() {
        let promotions = Promotions()
        promotions.hold([2, 9], .pointer, now: 0, doubleClick: doubleClick)
        XCTAssertEqual(expire(promotions, at: 4, probes: [2: .init(selectingText: true)]), [9])
        XCTAssertEqual(expire(promotions, at: 8, probes: [2: .init(selectingText: true)]), [])
        XCTAssertEqual(expire(promotions, at: 8.1), [2])
    }

    func testFocusAndSelectionExitHoldForTheirAnimations() {
        let promotions = Promotions()
        promotions.hold([1], .focus, now: 0, doubleClick: doubleClick)
        promotions.hold([2], .transition, now: 0, doubleClick: doubleClick)
        XCTAssertEqual(expire(promotions, at: Promotions.transitionDuration + 0.01), [2])
        XCTAssertEqual(expire(promotions, at: Promotions.focusDuration - 0.01), [])
        XCTAssertEqual(expire(promotions, at: Promotions.focusDuration + 0.01, probes: [1: .init(animatingFocus: true)]), [])
        XCTAssertEqual(expire(promotions, at: Promotions.focusDuration + 0.02), [1])
    }

    func testRowsThatLeftTheListAreReleasedAtOnce() {
        let promotions = Promotions()
        promotions.hold([4, 5], .focus, now: 0, doubleClick: doubleClick)
        XCTAssertEqual(expire(promotions, at: 0.1, missing: [5]), [5])
        XCTAssertEqual(promotions.keys, [4])
    }

    func testRemoveAllDropsEveryHold() {
        let promotions = Promotions()
        promotions.hold([1, 2, 3], .menu, now: 0, doubleClick: doubleClick)
        promotions.removeAll()
        XCTAssertTrue(promotions.isEmpty)
        XCTAssertEqual(expire(promotions, at: 1), [])
    }

    func testAPromotedRowIsHostedAndOthersFollowAssistiveTechnology() {
        let interaction = ChatLoomDrawnRowInteraction()
        interaction.hold([3], .pointer)
        XCTAssertTrue(interaction.hosts(3))
        XCTAssertEqual(interaction.hosts(4), interaction.hostsAllRows)
        XCTAssertEqual(interaction.hostsAllRows, ChatLoomDrawnRowInteraction.assistiveTechnologyRunning)
    }

    private func textLayout(_ string: String, link: NSRange? = nil, date: NSRange? = nil, resolved: String? = nil) -> TextViewLayout {
        let text = NSMutableAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.black])
        if let link { text.addAttribute(.link, value: "inapp://target", range: link) }
        if let date { text.addAttribute(TextInputAttributes.formattedDate, value: TextViewFormattedDateData(text: "date", date: 1000), range: date) }
        let layout = TextViewLayout(text, disableTooltips: false)
        if let resolved { layout.interactions = TextViewInteractions(resolveLink: { _ in resolved }) }
        layout.measure(width: 300)
        return layout
    }

    private func linkPoint(in layout: TextViewLayout) -> CGPoint? {
        stride(from: CGFloat(1), to: layout.layoutSize.width, by: 1).lazy.map { CGPoint(x: $0, y: 5) }.first { layout.link(at: $0) != nil }
    }

    private func datePoint(in layout: TextViewLayout) -> CGPoint? {
        stride(from: CGFloat(1), to: layout.layoutSize.width, by: 1).lazy.map { CGPoint(x: $0, y: 5) }.first { layout.formattedDate(at: $0) != nil }
    }

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testBodyTextShowsTheIBeamAndLinksAndDatesThePointingHand() throws {
        let body = textLayout("plain text then a link", link: NSRange(location: 18, length: 4))
        let frame = CGRect(origin: CGPoint(x: 40, y: 30), size: body.layoutSize)
        let texts = [ChatLoomDrawnRowInteraction.HoverText(frame: frame, layout: body, selectable: true)]
        let link = try XCTUnwrap(linkPoint(in: body))
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: 42, y: 35), over: texts), .iBeam)
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: frame.minX + link.x, y: frame.minY + link.y), over: texts), .pointingHand)
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: 10, y: 35), over: texts), .arrow)
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: 42, y: frame.maxY + 4), over: texts), .arrow)

        let dated = textLayout("meet at noon", date: NSRange(location: 8, length: 4))
        let dateFrame = CGRect(origin: CGPoint(x: 40, y: 30), size: dated.layoutSize)
        let date = try XCTUnwrap(datePoint(in: dated))
        let datedTexts = [ChatLoomDrawnRowInteraction.HoverText(frame: dateFrame, layout: dated, selectable: true)]
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: dateFrame.minX + date.x, y: dateFrame.minY + date.y), over: datedTexts), .pointingHand)
    }

    func testABodyThatCannotBeSelectedShowsTheArrowExceptOverLinks() throws {
        let body = textLayout("plain text then a link", link: NSRange(location: 18, length: 4))
        let frame = CGRect(origin: CGPoint(x: 40, y: 30), size: body.layoutSize)
        let texts = [ChatLoomDrawnRowInteraction.HoverText(frame: frame, layout: body, selectable: false)]
        let link = try XCTUnwrap(linkPoint(in: body))
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: 42, y: 35), over: texts), .arrow)
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: frame.minX + link.x, y: frame.minY + link.y), over: texts), .pointingHand)
    }

    func testHeaderNamesPointOnlyOverTheirLinkedRange() throws {
        let name = textLayout("Alice via @bot", link: NSRange(location: 0, length: 5))
        let badge = textLayout(" admin")
        let nameFrame = CGRect(origin: CGPoint(x: 50, y: 8), size: name.layoutSize)
        let badgeFrame = CGRect(origin: CGPoint(x: 220, y: 8), size: badge.layoutSize)
        let body = textLayout("hello")
        let bodyFrame = CGRect(origin: CGPoint(x: 50, y: 30), size: body.layoutSize)
        let texts = [
            ChatLoomDrawnRowInteraction.HoverText(frame: nameFrame, layout: name, selectable: false),
            ChatLoomDrawnRowInteraction.HoverText(frame: badgeFrame, layout: badge, selectable: false),
            ChatLoomDrawnRowInteraction.HoverText(frame: bodyFrame, layout: body, selectable: true)
        ]
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: nameFrame.minX + 3, y: nameFrame.minY + 5), over: texts), .pointingHand)
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: nameFrame.maxX - 3, y: nameFrame.minY + 5), over: texts), .arrow)
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: badgeFrame.minX + 10, y: badgeFrame.minY + 5), over: texts), .arrow)
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: bodyFrame.minX + 2, y: bodyFrame.minY + 5), over: texts), .iBeam)
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: 5, y: 5), over: []), .arrow)
    }

    func testLinkTooltipsFollowTheLegacyTextRects() throws {
        let body = textLayout("open the docs now", link: NSRange(location: 9, length: 4), resolved: "https://example.org/a%20b")
        XCTAssertFalse(body.toolTipRects.isEmpty)
        let origin = CGPoint(x: 40, y: 30)
        let tips = ChatLoomDrawnRowInteraction.linkTips(body, origin: origin)
        XCTAssertEqual(tips.map(\.rect), body.toolTipRects.map { $0.offsetBy(dx: origin.x, dy: origin.y) })
        XCTAssertTrue(tips.allSatisfy { $0.tip == .link(origin: origin) })
        let link = try XCTUnwrap(linkPoint(in: body))
        XCTAssertEqual(ChatLoomDrawnRowInteraction.linkTooltip(body, at: link), "https://example.org/a b")
        XCTAssertNil(ChatLoomDrawnRowInteraction.linkTooltip(body, at: CGPoint(x: 2, y: 5)))

        let long = "https://example.org/" + String(repeating: "x", count: 100)
        let longBody = textLayout("open the docs now", link: NSRange(location: 9, length: 4), resolved: long)
        let longLink = try XCTUnwrap(linkPoint(in: longBody))
        XCTAssertEqual(ChatLoomDrawnRowInteraction.linkTooltip(longBody, at: longLink), String(long.prefix(67)) + "...")

        let bare = textLayout("see docs", link: NSRange(location: 4, length: 4), resolved: "docs")
        XCTAssertTrue(ChatLoomDrawnRowInteraction.linkTips(bare, origin: origin).isEmpty)
    }

    func testPlacedTipsMoveWithTheirRow() {
        let link = ChatLoomDrawnRowInteraction.PlacedTip(rect: CGRect(x: 1, y: 2, width: 3, height: 4), tip: .link(origin: CGPoint(x: 5, y: 6)))
        XCTAssertEqual(link.offsetBy(dx: 10, dy: 20), .init(rect: CGRect(x: 11, y: 22, width: 3, height: 4), tip: .link(origin: CGPoint(x: 15, y: 26))))
        let date = ChatLoomDrawnRowInteraction.PlacedTip(rect: CGRect(x: 1, y: 2, width: 3, height: 4), tip: .date)
        XCTAssertEqual(date.offsetBy(dx: 10, dy: 20).tip, .date)
    }

    private func previewWindow() -> (NSWindow, NSView) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.borderless], backing: .buffered, defer: true)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        window.contentView = host
        return (window, host)
    }

    func testOnlyLinkRangesOutsideDatesAreHoverLinks() throws {
        let body = textLayout("plain text then a link", link: NSRange(location: 18, length: 4))
        let frame = CGRect(origin: CGPoint(x: 40, y: 30), size: body.layoutSize)
        let texts = [ChatLoomDrawnRowInteraction.HoverText(frame: frame, layout: body, selectable: true)]
        let point = try XCTUnwrap(linkPoint(in: body))
        let link = try XCTUnwrap(ChatLoomDrawnRowInteraction.link(at: CGPoint(x: frame.minX + point.x, y: frame.minY + point.y), over: texts))
        XCTAssertEqual(link.range, NSRange(location: 18, length: 4))
        XCTAssertEqual(link.value as? String, "inapp://target")
        XCTAssertTrue(link.layout === body)
        XCTAssertNil(ChatLoomDrawnRowInteraction.link(at: CGPoint(x: 42, y: 35), over: texts))
        XCTAssertNil(ChatLoomDrawnRowInteraction.link(at: CGPoint(x: 10, y: 35), over: texts))

        let dated = textLayout("meet at noon", link: NSRange(location: 8, length: 4), date: NSRange(location: 8, length: 4))
        let datedFrame = CGRect(origin: .zero, size: dated.layoutSize)
        let date = try XCTUnwrap(datePoint(in: dated))
        XCTAssertNil(ChatLoomDrawnRowInteraction.link(at: date, over: [.init(frame: datedFrame, layout: dated, selectable: true)]))
    }

    func testALinkPreviewOpensAfterTheLegacyLongHoverDelay() throws {
        let (window, host) = previewWindow()
        defer { window.contentView = nil }
        let interaction = ChatLoomDrawnRowInteraction()
        let body = textLayout("open the link now", link: NSRange(location: 9, length: 4))
        let opened = expectation(description: "Link preview opened")
        var previews: [(value: String?, view: NSView)] = []
        body.interactions.longHoverOnLink = { value, view in
            previews.append((value as? String, view))
            opened.fulfill()
            return nil
        }
        let point = try XCTUnwrap(linkPoint(in: body))
        let link = ChatLoomDrawnRowInteraction.link(at: point, over: [.init(frame: CGRect(origin: .zero, size: body.layoutSize), layout: body, selectable: true)])
        interaction.hoverLink(key: 3, link: link, in: host)
        XCTAssertEqual(interaction.longHoverTarget?.key, 3)
        XCTAssertEqual(interaction.longHoverTarget?.range, NSRange(location: 9, length: 4))
        interaction.hoverLink(key: 3, link: link, in: host)
        wait(for: [opened], timeout: 3)
        XCTAssertEqual(previews.count, 1)
        XCTAssertEqual(previews.first?.value, "inapp://target")
        XCTAssertTrue(previews.first?.view === host)
    }

    func testLeavingTheLinkCancelsThePreview() throws {
        let (window, host) = previewWindow()
        defer { window.contentView = nil }
        let interaction = ChatLoomDrawnRowInteraction()
        let body = textLayout("open the link now", link: NSRange(location: 9, length: 4))
        let opened = expectation(description: "Link preview stayed closed")
        opened.isInverted = true
        body.interactions.longHoverOnLink = { _, _ in
            opened.fulfill()
            return nil
        }
        let point = try XCTUnwrap(linkPoint(in: body))
        let link = ChatLoomDrawnRowInteraction.link(at: point, over: [.init(frame: CGRect(origin: .zero, size: body.layoutSize), layout: body, selectable: true)])
        interaction.hoverLink(key: 3, link: link, in: host)
        interaction.hoverLink(key: 3, link: nil, in: host)
        XCTAssertNil(interaction.longHoverTarget)
        interaction.hoverLink(key: 4, link: link, in: host)
        interaction.cancelLongHover()
        XCTAssertNil(interaction.longHoverTarget)
        wait(for: [opened], timeout: 1.5)
    }

    func testARowThatNoLongerShowsTheLinkDoesNotOpenThePreview() throws {
        let (window, host) = previewWindow()
        defer { window.contentView = nil }
        let interaction = ChatLoomDrawnRowInteraction()
        let body = textLayout("open the link now", link: NSRange(location: 9, length: 4))
        let opened = expectation(description: "Link preview stayed closed")
        opened.isInverted = true
        body.interactions.longHoverOnLink = { _, _ in
            opened.fulfill()
            return nil
        }
        interaction.linkIsCurrent = { _, _ in false }
        let point = try XCTUnwrap(linkPoint(in: body))
        let link = ChatLoomDrawnRowInteraction.link(at: point, over: [.init(frame: CGRect(origin: .zero, size: body.layoutSize), layout: body, selectable: true)])
        interaction.hoverLink(key: 3, link: link, in: host)
        wait(for: [opened], timeout: 1.5)
        XCTAssertNil(interaction.longHoverTarget)
    }

    func testLinksWithoutAPreviewDoNotStartTheTimer() throws {
        let (window, host) = previewWindow()
        defer { window.contentView = nil }
        let interaction = ChatLoomDrawnRowInteraction()
        let body = textLayout("open the link now", link: NSRange(location: 9, length: 4))
        let point = try XCTUnwrap(linkPoint(in: body))
        let link = ChatLoomDrawnRowInteraction.link(at: point, over: [.init(frame: CGRect(origin: .zero, size: body.layoutSize), layout: body, selectable: true)])
        interaction.hoverLink(key: 3, link: link, in: host)
        XCTAssertNil(interaction.longHoverTarget)
    }

    func testTooltipsAnswerForEveryTipOfTheHoveredRow() throws {
        let interaction = ChatLoomDrawnRowInteraction()
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        interaction.tooltipText = { key in "date \(key)" }
        var linkQueries: [CGPoint] = []
        interaction.linkTooltipText = { key, point in
            linkQueries.append(point)
            return "url \(key)"
        }
        let time = CGRect(x: 250, y: 70, width: 40, height: 16)
        let tips: [ChatLoomDrawnRowInteraction.PlacedTip] = [
            .init(rect: time, tip: .date),
            .init(rect: CGRect(x: 60, y: 30, width: 50, height: 18), tip: .link(origin: CGPoint(x: 40, y: 30))),
            .init(rect: CGRect(x: 40, y: 8, width: 80, height: 16), tip: .text("hidden")),
            .init(rect: .zero, tip: .date)
        ]
        interaction.hover(key: 7, tips: tips, in: host)
        let installed = try XCTUnwrap(interaction.tooltip)
        XCTAssertEqual(installed.key, 7)
        XCTAssertEqual(installed.tips, Array(tips.prefix(3)))
        XCTAssertEqual(installed.tags.count, 3)
        XCTAssertEqual(interaction.view(host, stringForToolTip: installed.tags[0], point: NSPoint(x: 260, y: 75), userData: nil), "date 7")
        XCTAssertEqual(interaction.view(host, stringForToolTip: installed.tags[1], point: NSPoint(x: 70, y: 35), userData: nil), "url 7")
        XCTAssertEqual(linkQueries, [CGPoint(x: 30, y: 5)])
        XCTAssertEqual(interaction.view(host, stringForToolTip: installed.tags[2], point: NSPoint(x: 50, y: 10), userData: nil), "hidden")
        XCTAssertEqual(interaction.view(NSView(), stringForToolTip: installed.tags[0], point: .zero, userData: nil), "")

        interaction.hover(key: 7, tips: tips, in: host)
        XCTAssertEqual(interaction.tooltip?.tags, installed.tags)

        interaction.hover(key: 8, tips: [.init(rect: time.offsetBy(dx: 0, dy: -40), tip: .date)], in: host)
        XCTAssertEqual(interaction.tooltip?.key, 8)
        if interaction.tooltip?.tags.contains(installed.tags[0]) == false {
            XCTAssertEqual(interaction.view(host, stringForToolTip: installed.tags[0], point: .zero, userData: nil), "")
        }

        interaction.hover(key: 8, tips: [.init(rect: .zero, tip: .date)], in: host)
        XCTAssertNil(interaction.tooltip)
        interaction.hover(key: 8, tips: [.init(rect: time, tip: .date)], in: host)
        interaction.hover(key: nil, tips: [], in: host)
        XCTAssertNil(interaction.tooltip)
    }
}
