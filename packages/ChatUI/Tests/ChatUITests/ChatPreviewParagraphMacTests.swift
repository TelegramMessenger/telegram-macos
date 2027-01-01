import AppKit
import Colors
import InlineText
import InputView
import LoomAppKit
import LoomCore
import LoomUI
import Strings
import SwiftSignalKit
import XCTest
@testable import ChatUI

extension ChatPreviewParagraphActionTests {
    private func harness(_ text: TelegramTextLayout, copies: Bool = true) throws -> PreviewBodyHarness {
        let h = try PreviewBodyHarness(text, copies: copies)
        addTeardownBlock { h.close() }
        return h
    }
    private func accessibilityElements(of root: Any) -> [NSAccessibilityElement] {
        let children = (root as? NSAccessibilityElement)?.accessibilityChildren() ?? (root as? NSView)?.accessibilityChildren() ?? []
        return children.flatMap { (($0 as? NSAccessibilityElement).map { [$0] } ?? []) + accessibilityElements(of: $0) }
    }

    func testProtectedCodeSpoilerAndReveal() throws {
        var copies = 0
        let interactions = TextViewInteractions(); interactions.copy = { copies += 1; return true }
        let code = codeLabel(interactions, mayItems: false), protCode = try harness(code, copies: false)
        protCode.click(at: protCode.point(in: try XCTUnwrap(ChatPreviewBody.prepare(code, copies: false).codeCopies.first).frame))
        XCTAssertEqual(copies, 1, "the chat says why nothing was copied")
        XCTAssertNil(protCode.copied())

        for protected in [true, false] {
            let label = spoilerLabel(interactions, mayItems: !protected), h = try harness(label, copies: !protected)
            let place = h.point(in: try XCTUnwrap(ChatPreviewBody.prepare(label, copies: !protected).layout?.spoilers.first).rect)
            h.click(at: try XCTUnwrap(h.point(at: NSRange(location: 10, length: 1))), clicks: 3)
            XCTAssertEqual(h.copied()?.string, protected ? nil : "a  word")
            h.click(at: place)
            h.click(at: place, clicks: 2)
            XCTAssertEqual(h.copied()?.string, protected ? nil : "hidden")
            h.show(TelegramTextLayout(string("other words"), width: 260))
            h.show(spoilerLabel())
            h.click(at: try XCTUnwrap(h.point(at: NSRange(location: 10, length: 1))), clicks: 3)
            XCTAssertEqual(h.copied()?.string, "a  word", "a new text hides its spoiler again")
        }
    }

    func testDateMenuVoiceOverAndRightToLeftQuoteSelection() throws {
        let data = TextViewFormattedDateData(text: "Dec 13", date: 1_800_000_000, menuPick: { _ in }), label = dateLabel(data), h = try harness(label)
        var menus: [(date: TextViewFormattedDateData, point: CGPoint)] = []
        h.chrome.body.presentDateMenu = { d, e, v in XCTAssertTrue(e.hostWindow === v.hostWindow); menus.append((d, v.convert(e.locationInWindow, from: nil))) }
        h.click(at: try XCTUnwrap(h.point(at: NSRange(location: 9, length: 1))))
        let menu = try XCTUnwrap(menus.first)
        let rect = try XCTUnwrap(label.rects(of: NSRange(location: 8, length: 6)).first)
        XCTAssertTrue(menu.date === data && CGRect(origin: h.point(rect.origin), size: rect.size).insetBy(dx: -4, dy: -4).contains(menu.point))
        h.click(at: try XCTUnwrap(h.point(at: NSRange(location: 10, length: 1))))
        XCTAssertTrue(menus.count == 2 && menus.last?.date === data)

        let quote = TextViewBlockQuoteData(id: 1, colors: .init(main: PlatformColor(0xff0000).cgColor, secondary: nil, tertiary: nil))
        let src = string("Before\nשלום עולם יפה מאוד\nAfter")
        src.addAttribute(TextInputAttributes.quote, value: quote, range: NSRange(location: 7, length: 18))
        let rtlLabel = TelegramTextLayout(src, width: 260), rtl = try harness(rtlLabel)
        let host = try XCTUnwrap(ChatPreviewBody.prepare(rtlLabel, copies: true).layout)
        let index = try XCTUnwrap(host.lines.indices.first { host.lines[$0].isRightToLeft })
        let metrics: TextLineMetrics = host.lines[index].metrics, y = host.origins[index].y - 4, left = host.origins[index].x
        rtl.drag(from: rtl.point(CGPoint(x: left + metrics.width - 1, y: y)), to: rtl.point(CGPoint(x: left + metrics.width * 0.5, y: y)))
        let half = try XCTUnwrap(rtl.copied()?.string)
        XCTAssertTrue(half.hasPrefix("שלום") && half.count < 18, half)
        rtl.arrow(left: true)
        XCTAssertEqual(rtl.copied()?.string.count, half.count + 1)
    }

    func testSelectionLinksAndRightClick() throws {
        var opened: [String] = []
        let linked = string("open plain"); linked.addAttribute(.link, value: "open", range: NSRange(location: 0, length: 4))
        let links = try harness(TelegramTextLayout(linked, width: 260).selectable(interactions: TextViewInteractions(processURL: { if let v = $0 as? String { opened.append(v) } })))
        let link = try XCTUnwrap(links.point(at: NSRange(location: 1, length: 1))), plain = try XCTUnwrap(links.point(at: NSRange(location: 7, length: 1)))
        XCTAssertTrue(ChatMessagePreview.openNativeLink(links.view, atWindowPoint: links.view.convert(link, to: nil)) && opened == ["open"])
        XCTAssertFalse(ChatMessagePreview.openNativeLink(links.view, atWindowPoint: links.view.convert(plain, to: nil)))
        links.click(at: link)
        XCTAssertEqual(opened, ["open", "open"])
        XCTAssertNil(links.copied())
        links.rightClick(at: link)
        XCTAssertTrue(links.textMenus.last?.text == "open" && links.rowMenus == 0)
        XCTAssertEqual(links.textMenus.last?.linkValue as? String, "open", "the menu copies the link of the message, not its name in the page")

        let text = string("hello world"), h = try harness(TelegramTextLayout(text, width: 300).selectable(selectText: PlatformColor(.systemRed)))
        h.click(at: try XCTUnwrap(h.point(at: NSRange(location: 7, length: 1))), clicks: 2)
        XCTAssertEqual(h.copied()?.string, "world")
        h.arrow(left: true)
        XCTAssertEqual(h.copied()?.string, "worl")
        h.show(TelegramTextLayout(text, width: 300).selectable(selectText: PlatformColor(.systemGreen)))
        XCTAssertTrue(h.copied()?.string == "worl" && h.view.theme.colors["selection"] == PlatformColor(.systemGreen).cgColor)
        h.rightClick(at: try XCTUnwrap(h.point(at: NSRange(location: 7, length: 1))))
        XCTAssertEqual(h.textMenus.last?.text, "worl")
        h.show(TelegramTextLayout(string("other text"), width: 300))
        XCTAssertNil(h.copied())
    }

    func testProtectedShellAndPermittedLinkRouting() throws {
        let priorAX = Platform.accessibilityTreeEnabled; Platform.accessibilityTreeEnabled = true; defer { Platform.accessibilityTreeEnabled = priorAX }
        let shellStr = NSMutableAttributedString(string: "open copy more", attributes: [.font: LoomFont.systemFont(ofSize: 14)])
        for (value, location) in [("allowed", 0), ("forbidden", 5), ("secondary", 10)] {
            shellStr.addAttribute(.link, value: value, range: NSRange(location: location, length: 4))
        }
        var opened: [String] = []
        let shellInt = TextViewInteractions(processURL: { if let v = $0 as? String { opened.append(v) } }, makeLinkType: { $0.0 as? String == "forbidden" ? .code : .plain })
        let shellText = TelegramTextLayout(shellStr, width: 180).selectable(interactions: shellInt, mayItems: false)
        let shell = try XCTUnwrap(ChatPreviewShell()), view = shell.view
        view.frame = CGRect(origin: .zero, size: shellText.layoutSize)
        let window = PreviewPointerWindow.host(view); defer { window.close() }
        shell.update(shellText, links: ChatPreviewBody.prepare(shellText, copies: false).links)
        view.updateNow()
        let axLinks = (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }.filter { $0.accessibilityRole() == .link }
        XCTAssertEqual(axLinks.compactMap { $0.accessibilityLabel() }, ["open", "more"])
        let firstLink = try XCTUnwrap(axLinks.first)
        XCTAssertTrue(firstLink.accessibilityFrame() == .zero && firstLink.accessibilityPerformPress() && opened == ["allowed"])
        let allowed = CGPoint(x: 6, y: view.bounds.midY), forbidden = CGPoint(x: try XCTUnwrap(shellText.rects(of: NSRange(location: 5, length: 4)).first).midX, y: view.bounds.midY)
        XCTAssertTrue(shell.target(at: allowed) != nil && shell.target(at: forbidden) == nil)
        try window.clickNative(view, at: allowed)
        XCTAssertEqual(opened, ["allowed", "allowed"])
        try window.clickNative(view, at: allowed, clicks: 2)
        XCTAssertEqual(opened, ["allowed", "allowed"])
        view.mouseDown(with: try window.mouseEvent(.leftMouseDown, in: view, at: allowed))
        let next = TelegramTextLayout(shellStr, width: 180).selectable(interactions: shellInt, mayItems: false)
        shell.update(next, links: ChatPreviewBody.prepare(next, copies: false).links)
        view.mouseUp(with: try window.mouseEvent(.leftMouseUp, in: view, at: allowed))
        XCTAssertTrue(!firstLink.accessibilityPerformPress() && opened == ["allowed", "allowed"])

        opened.removeAll()
        let protStr = NSMutableAttributedString(string: "open code", attributes: [.font: LoomFont.systemFont(ofSize: 14)])
        protStr.addAttribute(.link, value: "open", range: NSRange(location: 0, length: 4)); protStr.addAttribute(.link, value: "code", range: NSRange(location: 5, length: 4))
        let protText = TelegramTextLayout(protStr, width: 220).selectable(interactions: TextViewInteractions(processURL: { if let v = $0 as? String { opened.append(v) } }, makeLinkType: { $0.0 as? String == "code" ? .code : .plain }), mayItems: false)
        let h = try harness(protText, copies: false)
        let openPt = try XCTUnwrap(h.point(at: NSRange(location: 0, length: 4))), copyPt = try XCTUnwrap(h.point(at: NSRange(location: 5, length: 4)))
        XCTAssertTrue(h.view.linkTarget(at: openPt) != nil && h.view.linkTarget(at: copyPt) == nil)
        h.click(at: openPt)
        h.click(at: copyPt, clicks: 2)
        h.drag(from: openPt, to: copyPt)
        XCTAssertTrue(opened == ["open"] && h.copied() == nil && !h.view.acceptsFirstResponder)
        h.rightClick(at: openPt)
        XCTAssertTrue(h.rowMenus == 1 && h.textMenus.isEmpty)
        XCTAssertNil(h.view.validRequestor(forSendType: .string, returnType: nil))
    }
}
