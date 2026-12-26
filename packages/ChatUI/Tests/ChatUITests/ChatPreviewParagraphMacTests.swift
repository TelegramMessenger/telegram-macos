import AppKit
import ChatCompactRows
import Colors
import InlineStickerLayer
import InputView
import LoomAppKit
import LoomCore
import LoomUI
import Strings
import SwiftSignalKit
import XCTest
@testable import ChatUI

extension ChatPreviewParagraphActionTests {
    private func harness(_ text: TelegramTextLayout, allowsCopy: Bool = true, shell: Bool = false, prepared: ChatPreviewParagraph.Prepared? = nil) -> PreviewParagraphHarness {
        let h = PreviewParagraphHarness(text, allowsCopy: allowsCopy, shell: shell, prepared: prepared); addTeardownBlock { h.close() }; return h
    }
    private func accessibilityElements(of root: Any) -> [NSAccessibilityElement] {
        let children = (root as? NSAccessibilityElement)?.accessibilityChildren() ?? (root as? NSView)?.accessibilityChildren() ?? []
        return children.flatMap { (($0 as? NSAccessibilityElement).map { [$0] } ?? []) + accessibilityElements(of: $0) }
    }

    func testProtectedCodeSpoilerAndReveal() throws {
        var copies = 0
        let interactions = TextViewInteractions(); interactions.copy = { copies += 1; return true }
        let protCode = harness(codeLabel(interactions, mayItems: false), allowsCopy: false)
        let headerPt = protCode.point(in: try XCTUnwrap(ChatPreviewParagraph.prepare(try XCTUnwrap(protCode.text)).codeCopies.first).frame)
        XCTAssertTrue(protCode.view.textAction(at: headerPt)?.id == "code" && protCode.view.textAction(at: headerPt)?.cursor == .pointingHand && protCode.view.allowsHitTest?(headerPt) == true && protCode.paragraph.ownsLink(at: headerPt))
        protCode.click(at: headerPt); XCTAssertEqual(copies, 1)

        let protSpoiler = harness(spoilerLabel(interactions, mayItems: false), allowsCopy: false)
        let spPt = protSpoiler.point(in: try XCTUnwrap(ChatPreviewParagraph.prepare(try XCTUnwrap(protSpoiler.text)).layout?.spoilers.first).rect)
        XCTAssertTrue(protSpoiler.view.concealsSpoiler(at: spPt) && protSpoiler.view.allowsHitTest?(spPt) == true && protSpoiler.paragraph.ownsLink(at: spPt) && protSpoiler.view.pointerCursor?(spPt) == .pointingHand)
        XCTAssertFalse(try protSpoiler.view.allowsHitTest?(XCTUnwrap(protSpoiler.point(at: NSRange(location: 10, length: 1)))) ?? true)
        protSpoiler.click(at: spPt)
        XCTAssertTrue(protSpoiler.view.selectedTextRange == nil && !protSpoiler.view.concealsSpoiler(at: spPt) && !(protSpoiler.view.allowsHitTest?(spPt) ?? true) && !protSpoiler.paragraph.ownsLink(at: spPt) && protSpoiler.view.pointerCursor?(spPt) == nil && copies == 1)

        let rev = harness(spoilerLabel())
        let pt = rev.point(in: try XCTUnwrap(ChatPreviewParagraph.prepare(try XCTUnwrap(rev.text)).layout?.spoilers.first).rect)
        XCTAssertTrue(rev.view.concealsSpoiler(at: pt) && rev.view.pointerCursor?(pt) == .pointingHand)
        rev.click(at: pt)
        XCTAssertTrue(rev.view.selectedTextRange == nil && rev.view.textAction(at: pt) == nil && !rev.view.concealsSpoiler(at: pt) && rev.view.pointerCursor?(pt) == .iBeam)
        rev.click(at: pt, clicks: 2); XCTAssertEqual(rev.view.selectedText, "hidden")
        rev.show(TelegramTextLayout(string("other words"), width: 260)); XCTAssertFalse(rev.view.concealsSpoiler(at: pt))
        rev.show(spoilerLabel()); XCTAssertTrue(rev.view.concealsSpoiler(at: pt))
    }

    func testDateMenuVoiceOverAndRightToLeftQuoteSelection() throws {
        let data = TextViewFormattedDateData(text: "Dec 13", date: 1_800_000_000, menuPick: { _ in }), label = dateLabel(data), h = harness(label)
        var menus: [(date: TextViewFormattedDateData, point: CGPoint)] = []
        h.paragraph.presentDateMenu = { d, e, v in XCTAssertTrue(e.hostWindow === v.hostWindow); menus.append((d, v.convert(e.locationInWindow, from: nil))) }
        let dateAX = try XCTUnwrap(accessibilityElements(of: h.view).first { $0.accessibilityLabel() == "Dec 13" })
        XCTAssertTrue(dateAX.accessibilityPerformPress())
        let menu = try XCTUnwrap(menus.first)
        let rect = try XCTUnwrap(label.rects(of: NSRange(location: 8, length: 6)).first)
        XCTAssertTrue(menu.date === data && CGRect(origin: h.point(rect.origin), size: rect.size).insetBy(dx: -4, dy: -4).contains(menu.point))
        let clickPt = try XCTUnwrap(h.point(at: NSRange(location: 10, length: 1)))
        h.click(at: clickPt); XCTAssertTrue(menus.count == 2 && menus.last?.date === data)
        h.click(at: clickPt, clicks: 2); XCTAssertEqual(menus.count, 2)

        let quote = TextViewBlockQuoteData(id: 1, colors: .init(main: PlatformColor(0xff0000).cgColor, secondary: nil, tertiary: nil))
        let src = string("Before\nשלום עולם יפה מאוד\nAfter")
        src.addAttribute(TextInputAttributes.quote, value: quote, range: NSRange(location: 7, length: 18))
        let rtlLabel = TelegramTextLayout(src, width: 260), rtl = harness(rtlLabel)
        let host = try XCTUnwrap(ChatPreviewParagraph.prepare(rtlLabel).layout)
        let idx = try XCTUnwrap(host.lines.indices.first { i in
            let runs = CTLineGetGlyphRuns(host.lines[i]) as? [CTRun] ?? []
            return (runs.first.map { CTRunGetStatus($0).contains(.rightToLeft) } ?? false) && host.origins[i].x < CGFloat(CTLineGetPenOffsetForFlush(host.lines[i], 1, Double(host.size.width))) - 1
        })
        let origin = host.origins[idx], width = CGFloat(CTLineGetTypographicBounds(host.lines[idx], nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(host.lines[idx])), y = origin.y - 4
        let before = CGPoint(x: floor(origin.x) - 6, y: y)
        XCTAssertGreaterThan(before.x, 0)
        rtl.click(at: rtl.point(before), clicks: 2); XCTAssertNil(rtl.view.selectedTextRange)
        rtl.click(at: rtl.point(before), clicks: 3); XCTAssertNil(rtl.view.selectedTextRange)
        rtl.click(at: rtl.point(CGPoint(x: origin.x + width * 0.5, y: y)), clicks: 2); XCTAssertNotNil(rtl.view.selectedTextRange)
        let start = CGPoint(x: origin.x + width * 0.8, y: y), end = CGPoint(x: origin.x + width * 0.3, y: y)
        let expected = rtlLabel.drawnSelectedRange(startPoint: start.offsetBy(dx: -28, dy: 0), currentPoint: end.offsetBy(dx: -28, dy: 0))
        XCTAssertTrue(expected.length > 0 && rtlLabel.drawnSelectedRange(startPoint: start, currentPoint: end) != expected)
        rtl.view.mouseDown(with: rtl.event(.leftMouseDown, at: rtl.point(start)))
        rtl.view.mouseDragged(with: rtl.event(.leftMouseDragged, at: rtl.point(end)))
        rtl.view.mouseUp(with: rtl.event(.leftMouseUp, at: rtl.point(end)))
        XCTAssertEqual(rtl.view.selectedTextRange, expected)
    }

    func testSelectionLinksAndRightClick() throws {
        var opened: [String] = []
        let linked = string("open plain"); linked.addAttribute(.link, value: "open", range: NSRange(location: 0, length: 4))
        let linkH = harness(TelegramTextLayout(linked, width: 260).selectable(interactions: TextViewInteractions(processURL: { if let v = $0 as? String { opened.append(v) } })))
        let linkPt = linkH.view.convert(try XCTUnwrap(linkH.point(at: NSRange(location: 1, length: 1))), to: nil)
        let plainPt = linkH.view.convert(try XCTUnwrap(linkH.point(at: NSRange(location: 7, length: 1))), to: nil)
        XCTAssertTrue(ChatMessagePreview.openNativeLink(linkH.view, atWindowPoint: linkPt) && opened == ["open"] && !ChatMessagePreview.openNativeLink(linkH.view, atWindowPoint: plainPt) && !ChatMessagePreview.openNativeLink(linkH.host, atWindowPoint: linkPt))

        let text = string("hello world"), selH = harness(TelegramTextLayout(text, width: 300).selectable(selectText: PlatformColor(.systemRed)))
        selH.click(at: try XCTUnwrap(selH.point(at: NSRange(location: 7, length: 1))), clicks: 2)
        XCTAssertEqual(selH.view.selectedText, "world")
        selH.view.setTextSelection(try XCTUnwrap(selH.body), NSRange(location: 6, length: 1))
        XCTAssertTrue(selH.view.handleTaking("key", [.string("left"), .list([.string("shift")])]) && selH.view.selectedTextRange == NSRange(location: 5, length: 1))
        XCTAssertTrue(selH.view.handleTaking("key", [.string("left"), .list([.string("shift")])]) && selH.view.selectedTextRange == NSRange(location: 4, length: 2))
        selH.show(TelegramTextLayout(text, width: 300).selectable(selectText: PlatformColor(.systemGreen)))
        XCTAssertTrue(try selH.view.selectedTextRange == NSRange(location: 4, length: 2) && selH.view.textSelectionColor?(XCTUnwrap(selH.body)) == PlatformColor(.systemGreen).cgColor)
        selH.show(TelegramTextLayout(string("other text"), width: 300)); XCTAssertNil(selH.view.selectedTextRange)

        let menuText = string("hello world link"); menuText.addAttribute(.link, value: "link", range: NSRange(location: 12, length: 4))
        let nothing = NSRange(location: NSNotFound, length: 0), world = NSRange(location: 6, length: 5)
        let cases: [(Int, NSRange?, [Bool], NSRange)] = [(1, nil, [], nothing), (7, nil, [], nothing), (13, nil, [true], NSRange(location: 12, length: 4)), (1, world, [false], world), (7, world, [false], world), (13, world, [true], world)]
        for (loc, sel, exp, range) in cases {
            var reqs: [Bool] = []
            let label = TelegramTextLayout(menuText, width: 200).selectable(interactions: TextViewInteractions(menuItems: { reqs.append($0 != nil); return .never() }), alwaysStaticItems: true)
            let h = harness(label)
            if let sel, let body = h.body { h.view.setTextSelection(body, sel) }
            let glyph = try XCTUnwrap(label.rects(of: NSRange(location: loc, length: 1)).first)
            h.rightClick(at: h.point(CGPoint(x: glyph.minX + 1, y: glyph.midY)))
            XCTAssertTrue(reqs == exp && label.selectedRange.range == range)
        }
    }

    func testProtectedShellAndPermittedLinkRouting() throws {
        let priorAX = Platform.accessibilityTreeEnabled; Platform.accessibilityTreeEnabled = true; defer { Platform.accessibilityTreeEnabled = priorAX }
        let shellStr = NSMutableAttributedString(string: "open copy more", attributes: [.font: LoomFont.systemFont(ofSize: 14)])
        shellStr.addAttribute(.link, value: "allowed", range: NSRange(location: 0, length: 4))
        shellStr.addAttribute(.link, value: "forbidden", range: NSRange(location: 5, length: 4))
        shellStr.addAttribute(.link, value: "secondary", range: NSRange(location: 10, length: 4))
        var opened: [String] = []
        let shellInt = TextViewInteractions(processURL: { if let v = $0 as? String { opened.append(v) } }, makeLinkType: { $0.0 as? String == "forbidden" ? .code : .plain })
        let shellText = TelegramTextLayout(shellStr, width: 180).selectable(interactions: shellInt, mayItems: false)
        let shellH = harness(shellText, allowsCopy: false, shell: true, prepared: .init(layout: nil, links: ChatPreviewParagraph.prepare(shellText).links))
        let axLinks = (shellH.view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }.filter { $0.accessibilityRole() == .link }
        XCTAssertEqual(axLinks.compactMap { $0.accessibilityLabel() }, ["open", "more"])
        let firstLink = try XCTUnwrap(axLinks.first)
        XCTAssertTrue(firstLink.accessibilityFrame() == .zero && firstLink.accessibilityPerformPress() && opened == ["allowed"])
        let body = try XCTUnwrap(shellH.body), frame = shellH.view.rect(of: body).insetBy(dx: 2, dy: 3)
        let allowedPt = CGPoint(x: frame.minX + 6, y: frame.midY), forbiddenPt = CGPoint(x: try frame.minX + XCTUnwrap(shellText.rects(of: NSRange(location: 5, length: 4)).first).midX, y: frame.midY)
        XCTAssertTrue(shellH.paragraph.ownsLink(at: allowedPt) && !shellH.paragraph.ownsLink(at: forbiddenPt))
        shellH.click(at: allowedPt); XCTAssertEqual(opened, ["allowed", "allowed"])
        shellH.click(at: allowedPt, clicks: 2); shellH.click(at: allowedPt, flags: [.control]); XCTAssertEqual(opened, ["allowed", "allowed"])
        shellH.view.setTextSelection(body, NSRange(location: 0, length: 4))
        XCTAssertTrue(shellH.view.selectedTextRange == nil && shellH.view.copyText?("forbidden") == true)
        shellH.view.mouseDown(with: shellH.event(.leftMouseDown, at: allowedPt))
        let next = TelegramTextLayout(shellStr, width: 180).selectable(interactions: shellInt, mayItems: false)
        shellH.paragraph.update(next, prepared: .init(layout: nil, links: ChatPreviewParagraph.prepare(next).links), selectable: true, allowsCopy: { false })
        shellH.view.mouseUp(with: shellH.event(.leftMouseUp, at: allowedPt))
        XCTAssertTrue(!firstLink.accessibilityPerformPress() && opened == ["allowed", "allowed"])

        opened.removeAll(); var textMenus = 0, rowMenus = 0
        let protStr = NSMutableAttributedString(string: "open code", attributes: [.font: LoomFont.systemFont(ofSize: 14)])
        protStr.addAttribute(.link, value: "open", range: NSRange(location: 0, length: 4)); protStr.addAttribute(.link, value: "code", range: NSRange(location: 5, length: 4))
        let protText = TelegramTextLayout(protStr, width: 220).selectable(interactions: TextViewInteractions(processURL: { if let v = $0 as? String { opened.append(v) } }, menuItems: { _ in textMenus += 1; return .single([]) }, makeLinkType: { $0.0 as? String == "code" ? .code : .plain }), mayItems: false)
        let protH = harness(protText, allowsCopy: false); protH.paragraph.onRowMenu = { _ in rowMenus += 1 }
        let openPt = try XCTUnwrap(protH.point(at: NSRange(location: 0, length: 4))), copyPt = try XCTUnwrap(protH.point(at: NSRange(location: 5, length: 4)))
        XCTAssertTrue(protH.view.nativeParagraphLink(at: openPt) != nil && protH.view.nativeParagraphLink(at: copyPt) == nil)
        protH.click(at: openPt); XCTAssertEqual(opened, ["open"])
        protH.click(at: copyPt, clicks: 2); XCTAssertTrue(opened == ["open"] && protH.view.selectedTextRange == nil)
        protH.rightClick(at: openPt); XCTAssertTrue(rowMenus == 1 && textMenus == 0 && !protText.hasSelectText)
    }
}
