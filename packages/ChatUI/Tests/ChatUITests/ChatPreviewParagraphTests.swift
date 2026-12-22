import AppKit
import ChatDrawnRows
import InlineStickerLayer
import InputView
import LoomCore
import LoomUI
import Strings
import SwiftSignalKit
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import ChatUI

final class PreviewParagraphHarness {
    let paragraph: ChatPreviewParagraph
    let window: PreviewPointerWindow
    let host: View
    var view: LoomView { paragraph.view }
    var allowsCopy: Bool
    private(set) var text: TelegramTextLayout?

    init(_ text: TelegramTextLayout? = nil, allowsCopy: Bool = true, shell: Bool = false, prepared: ChatPreviewParagraph.Prepared? = nil) {
        self.paragraph = shell ? ChatPreviewParagraph(shell: true) : ChatPreviewParagraph()
        self.allowsCopy = allowsCopy
        let frame = NSRect(x: 0, y: 0, width: 340, height: 80)
        window = PreviewPointerWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        host = View(frame: frame); window.contentView = host; host.addSubview(paragraph.view)
        if let text { show(text, prepared: prepared) }
    }

    func close() { paragraph.view.removeFromSuperview(); window.contentView = nil; window.close() }
    func show(_ text: TelegramTextLayout, prepared: ChatPreviewParagraph.Prepared? = nil) {
        self.text = text; let allowsCopy = self.allowsCopy
        paragraph.update(text, prepared: prepared ?? ChatPreviewParagraph.prepare(text), selectable: true, allowsCopy: { allowsCopy })
        paragraph.setFrame(CGRect(origin: CGPoint(x: 10, y: 10), size: paragraph.text?.layoutSize ?? .zero), stamp: nil, stampFrame: .zero)
    }
    var body: Element? { view.element(id: "body-ink") }
    func point(_ p: CGPoint) -> CGPoint { let o = body.map { view.rect(of: $0).origin } ?? .zero; return CGPoint(x: o.x + 2 + p.x, y: o.y + 3 + p.y) }
    func point(in r: CGRect) -> CGPoint { point(CGPoint(x: r.midX, y: r.midY)) }
    func point(at range: NSRange) -> CGPoint? { text?.rects(of: range).first.map { point(in: $0) } }
    func event(_ type: NSEvent.EventType, at p: CGPoint, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        let loc = view.convert(p, to: nil); window.pointer = loc
        return NSEvent.mouseEvent(with: type, location: loc, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }
    func click(at p: CGPoint, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) {
        view.mouseDown(with: event(.leftMouseDown, at: p, clicks: clicks, flags: flags))
        view.mouseUp(with: event(.leftMouseUp, at: p, clicks: clicks, flags: flags))
    }
    func rightClick(at p: CGPoint) { view.rightMouseDown(with: event(.rightMouseDown, at: p)) }
}

final class ChatPreviewParagraphActionTests: XCTestCase {
    private var harnesses: [PreviewParagraphHarness] = []
    override func setUp() { super.setUp(); UITestBootstrap.install() }
    override func tearDown() { harnesses.forEach { $0.close() }; harnesses.removeAll(); super.tearDown() }

    private func harness(_ text: TelegramTextLayout, allowsCopy: Bool = true, shell: Bool = false, prepared: ChatPreviewParagraph.Prepared? = nil) -> PreviewParagraphHarness {
        let h = PreviewParagraphHarness(text, allowsCopy: allowsCopy, shell: shell, prepared: prepared); harnesses.append(h); return h
    }
    private func string(_ text: String) -> NSMutableAttributedString {
        NSMutableAttributedString(attributedString: .initialize(string: text, color: .black, font: .normal(.text)))
    }
    private func codeLabel(_ interactions: TextViewInteractions = .init(), mayItems: Bool = true) -> TelegramTextLayout {
        let header = LoomCoreTextBackend.LabelLayout(.init("swift", font: .medium(.text), color: NSColor.red.cgColor))
        let code = TextViewBlockQuoteData(id: 2, colors: .init(main: NSColor.red.cgColor, secondary: nil, tertiary: NSColor.black.cgColor), isCode: true, space: 4, header: header)
        let src = string("Before\nlet value = 42")
        src.addAttributes([TextInputAttributes.quote: code, TextInputAttributes.code: "swift", TextInputAttributes.monospace: true as NSNumber], range: NSRange(location: 7, length: 14))
        return TelegramTextLayout(src, width: 260).selectable(interactions: interactions, mayItems: mayItems)
    }
    private func dateLabel(_ data: TextViewFormattedDateData, mayItems: Bool = true) -> TelegramTextLayout {
        let src = string("Meet on Dec 13 there")
        src.addAttribute(TextInputAttributes.formattedDate, value: data, range: NSRange(location: 8, length: 6))
        return TelegramTextLayout(src, width: 260).selectable(mayItems: mayItems)
    }
    private func spoilerLabel(_ interactions: TextViewInteractions = .init(), mayItems: Bool = true) -> TelegramTextLayout {
        let src = string("a hidden word")
        src.addAttribute(TextInputAttributes.spoiler, value: true, range: NSRange(location: 2, length: 6))
        return TelegramTextLayout(src, width: 260).selectable(interactions: interactions, mayItems: mayItems)
    }
    private func accessibilityElements(of root: Any) -> [NSAccessibilityElement] {
        let children = (root as? NSAccessibilityElement)?.accessibilityChildren() ?? (root as? NSView)?.accessibilityChildren() ?? []
        return children.flatMap { (($0 as? NSAccessibilityElement).map { [$0] } ?? []) + accessibilityElements(of: $0) }
    }

    func testPreparedActionsProtectedCodeSpoilerAndReveal() throws {
        let spoilerLayout = try XCTUnwrap(ChatPreviewParagraph.prepare(spoilerLabel()).layout)
        XCTAssertTrue(!spoilerLayout.spoilers.isEmpty && spoilerLayout.actions.isEmpty)
        let code = codeLabel(), prepared = ChatPreviewParagraph.prepare(code)
        let runs = ChatLoomDrawnHostText.runs(part: "body", layout: code, origin: .zero, fold: nil)
        XCTAssertTrue(runs.map(\.kind) == [.codeCopy(quote: 0)] && prepared.codeCopies.map(\.frame) == runs.map(\.frame))
        let codeAction = try XCTUnwrap(prepared.layout?.actions.first { $0.id == "code" })
        XCTAssertTrue(try codeAction.area == .rect(XCTUnwrap(runs.first).frame) && codeAction.payload == .int(0))
        let data = TextViewFormattedDateData(text: "Dec 13", date: 1_800_000_000), dated = ChatPreviewParagraph.prepare(dateLabel(data))
        let dateAction = try XCTUnwrap(dated.layout?.actions.first { $0.id == "date" })
        XCTAssertTrue(dated.dates.first === data && dateAction.area == .range(NSRange(location: 8, length: 6)) && dateAction.payload == .int(0))
        XCTAssertTrue(try XCTUnwrap(ChatPreviewParagraph.prepare(TelegramTextLayout(string("plain words"), width: 260)).layout).actions.isEmpty)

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

        let quote = TextViewBlockQuoteData(id: 1, colors: .init(main: NSColor.red.cgColor, secondary: nil, tertiary: nil))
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

    func testSelectionLinksRightClickAndStamp() throws {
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

        let p = ChatPreviewParagraph(), st = TelegramTextLayout(.initialize(string: "Hello", color: .black, font: .normal(.text)), lineLimit: 1)
        p.update(st, prepared: ChatPreviewParagraph.prepare(st), selectable: false, allowsCopy: { false })
        let canvas = p.view, date = TelegramTextLayout(.initialize(string: "11:49 PM", color: PlatformColor(white: 0.45, alpha: 1), font: .normal(.short)), lineLimit: 1)
        let stamp = ChatPreviewStamp(date: date, dateFrame: CGRect(origin: CGPoint(x: 4, y: 2), size: date.layoutSize), stateImage: nil, stateFrame: nil, readImage: nil, readFrame: nil, background: PlatformColor(.systemGreen).cgColor, radius: 8, tooltip: "Full timestamp")
        p.setFrame(NSMakeRect(0, 0, 110, 40), stamp: stamp, stampFrame: NSMakeRect(78.5, 21.5, 64, 16))
        let pill = try XCTUnwrap(canvas.element(id: "stamp")), slot = try XCTUnwrap(canvas.element(id: "stamp-date")), ink = try XCTUnwrap(canvas.element(id: "stamp-date-ink"))
        XCTAssertEqual([ink.style.offsetX, ink.style.offsetY, slot.style.offsetX, slot.style.offsetY], [-2, -3, 4, 2])
        XCTAssertEqual([pill.style.offsetX + canvas.frame.minX, pill.style.offsetY + canvas.frame.minY], [78.5, 21.5])
        XCTAssertTrue(canvas.runtime.value(of: "dateContent")?.asList?.isEmpty == false && pill.style.tooltip == "Full timestamp" && !canvas.isAccessibilityElement())
        p.setFrame(NSMakeRect(0, 0, 110, 40), stamp: nil, stampFrame: .zero)
        XCTAssertTrue(canvas.element(id: "stamp") == nil && canvas.runtime.value(of: "dateContent")?.asList?.isEmpty == true)
    }

    func testProtectedShellZeroWidthAndPermittedLinkRouting() throws {
        let zw = NSMutableAttributedString(string: "\u{200B}\u{200B}", attributes: [.font: LoomFont.systemFont(ofSize: 14)])
        zw.addAttribute(.link, value: "open", range: NSRange(location: 0, length: 1)); zw.addAttribute(.link, value: "copy", range: NSRange(location: 1, length: 1))
        let zwHost = try XCTUnwrap(TextSystem.shapeAttributedText(zw, maxWidth: 240, alignment: .natural, lineLimit: nil, mode: .compact, vouchedKeys: ChatLoomTextBubble.AttributeKeys.links))
        let zwPrep = ChatPreviewParagraph.prepare(TelegramTextLayout(zw, width: 240).selectable(interactions: TextViewInteractions(makeLinkType: { $0.0 as? String == "copy" ? .code : .plain }), mayItems: false), zeroWidthHost: zwHost)
        XCTAssertTrue(zwHost.size.width == 0 && zwPrep.links.count == 1 && zwPrep.links["preview#0"]?.value as? String == "open" && zwPrep.layout?.links.first?.range == NSRange(location: 0, length: 1) && zwPrep.links["preview#1"] == nil)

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
