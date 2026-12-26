@testable import ChatDrawnRows
import Colors
import Foundation
import FoundationUtils
import InlineStickerLayer
import InputView
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import Strings
import XCTest
@testable import ChatUI

final class ChatPreviewParagraphActionTests: XCTestCase {
    override func setUp() { super.setUp(); UITestBootstrap.install() }

    func string(_ text: String) -> NSMutableAttributedString {
        NSMutableAttributedString(attributedString: .initialize(string: text, color: .black, font: .normal(.text)))
    }
    func codeLabel(_ interactions: TextViewInteractions = .init(), mayItems: Bool = true) -> TelegramTextLayout {
        let header = LoomCoreTextBackend.LabelLayout(.init("swift", font: .medium(.text), color: PlatformColor(0xff0000).cgColor))
        let code = TextViewBlockQuoteData(id: 2, colors: .init(main: PlatformColor(0xff0000).cgColor, secondary: nil, tertiary: PlatformColor.black.cgColor), isCode: true, space: 4, header: header)
        let src = string("Before\nlet value = 42")
        src.addAttributes([TextInputAttributes.quote: code, TextInputAttributes.code: "swift", TextInputAttributes.monospace: true as NSNumber], range: NSRange(location: 7, length: 14))
        return TelegramTextLayout(src, width: 260).selectable(interactions: interactions, mayItems: mayItems)
    }
    func dateLabel(_ data: TextViewFormattedDateData, mayItems: Bool = true) -> TelegramTextLayout {
        let src = string("Meet on Dec 13 there")
        src.addAttribute(TextInputAttributes.formattedDate, value: data, range: NSRange(location: 8, length: 6))
        return TelegramTextLayout(src, width: 260).selectable(mayItems: mayItems)
    }
    func spoilerLabel(_ interactions: TextViewInteractions = .init(), mayItems: Bool = true) -> TelegramTextLayout {
        let src = string("a hidden word")
        src.addAttribute(TextInputAttributes.spoiler, value: true, range: NSRange(location: 2, length: 6))
        return TelegramTextLayout(src, width: 260).selectable(interactions: interactions, mayItems: mayItems)
    }
    private func shown(_ text: TelegramTextLayout, in paragraph: ChatPreviewParagraph) -> TestWindow {
        paragraph.update(text, prepared: ChatPreviewParagraph.prepare(text), selectable: true, allowsCopy: { true })
        paragraph.setFrame(CGRect(origin: CGPoint(x: 10, y: 10), size: text.layoutSize), stamp: nil, stampFrame: .zero)
        let window = UITestBootstrap.window(size: CGSize(width: 340, height: 80), deferred: false)
        window.mount(paragraph.view)
        paragraph.view.updateNow()
        return window
    }

    func testPreparedActionsOfSpoilersCodeAndDates() throws {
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
    }

    private final class PointerHost: DesktopInputHost {
        let currentEvent: DesktopInputEvent? = nil, keyboardLanguages: [String] = [], keyboardLanguage: String? = nil
        let mouseLocation = CGPoint.zero, pressedMouseButtons = 0, idleTime: TimeInterval = 0
        let keyboardSelectionDidChange = Notification.Name("ChatPreviewParagraphActionTests.keyboardSelection")
        func postEvent(_ event: DesktopInputEvent, atStart: Bool) {}
    }

    func testDateActionOpensItsMenuOverTheDate() throws {
        let data = TextViewFormattedDateData(text: "Dec 13", date: 1_800_000_000, menuPick: { _ in }), label = dateLabel(data), paragraph = ChatPreviewParagraph()
        let window = shown(label, in: paragraph), view = paragraph.view
        defer { window.close() }
        let platform = Platform.current
        if platform.input.pointerEvent(.mouseDown, at: .zero, in: window) == nil { Platform.install(Platform.headless(input: DesktopInput(host: PointerHost()))) }
        defer { Platform.install(platform) }
        var menus: [(date: TextViewFormattedDateData, point: CGPoint)] = []
        paragraph.presentDateMenu = { menus.append(($0, $2.convert($1.locationInWindow, from: nil))) }
        let rect = try XCTUnwrap(label.rects(of: NSRange(location: 8, length: 6)).first), body = view.rect(of: try XCTUnwrap(view.element(id: "body-ink")))
        view.onEmit?("previewDate", [.int(0), .list([rect.minX, rect.minY, rect.width, rect.height].map { .double(Double($0)) })])
        let menu = try XCTUnwrap(menus.first)
        XCTAssertTrue(menu.date === data && rect.offsetBy(dx: body.minX, dy: body.minY).insetBy(dx: -4, dy: -4).contains(menu.point))
        view.onEmit?("previewDate", [.int(1)])
        XCTAssertEqual(menus.count, 1)
    }

    func testRightToLeftQuoteSelectsUnderItsShiftedLine() throws {
        let quote = TextViewBlockQuoteData(id: 1, colors: .init(main: PlatformColor(0xff0000).cgColor, secondary: nil, tertiary: nil))
        let src = string("Before\nשלום עולם יפה מאוד\nAfter")
        src.addAttribute(TextInputAttributes.quote, value: quote, range: NSRange(location: 7, length: 18))
        let label = TelegramTextLayout(src, width: 260), host = try XCTUnwrap(ChatPreviewParagraph.prepare(label).layout)
        let index = try XCTUnwrap(host.lines.indices.first { host.lines[$0].isRightToLeft && host.origins[$0].x < host.lines[$0].penOffset(flush: 1, width: host.size.width) - 1 })
        let origin = host.origins[index], metrics = host.lines[index].metrics, y = origin.y - 4
        let start = CGPoint(x: origin.x + metrics.width * 0.8, y: y), end = CGPoint(x: origin.x + metrics.width * 0.3, y: y)
        let selected = label.drawnSelectedRange(startPoint: start.offsetBy(dx: -28, dy: 0), currentPoint: end.offsetBy(dx: -28, dy: 0))
        XCTAssertTrue(selected.length > 0 && NSIntersectionRange(selected, NSRange(location: 7, length: 18)) == selected)
        XCTAssertNotEqual(label.drawnSelectedRange(startPoint: start, currentPoint: end), selected)
    }

    func testStampStandsAtItsPlaceAndLeaves() throws {
        let p = ChatPreviewParagraph(), st = TelegramTextLayout(.initialize(string: "Hello", color: .black, font: .normal(.text)), lineLimit: 1)
        p.update(st, prepared: ChatPreviewParagraph.prepare(st), selectable: false, allowsCopy: { false })
        let canvas = p.view, date = TelegramTextLayout(.initialize(string: "11:49 PM", color: PlatformColor(white: 0.45, alpha: 1), font: .normal(.short)), lineLimit: 1)
        let stamp = ChatPreviewStamp(date: date, dateFrame: CGRect(origin: CGPoint(x: 4, y: 2), size: date.layoutSize), stateImage: nil, stateFrame: nil, readImage: nil, readFrame: nil, background: PlatformColor(0x34c759).cgColor, radius: 8, tooltip: "Full timestamp")
        p.setFrame(CGRect(x: 0, y: 0, width: 110, height: 40), stamp: stamp, stampFrame: CGRect(x: 78.5, y: 21.5, width: 64, height: 16))
        let pill = try XCTUnwrap(canvas.element(id: "stamp")), slot = try XCTUnwrap(canvas.element(id: "stamp-date")), ink = try XCTUnwrap(canvas.element(id: "stamp-date-ink"))
        XCTAssertEqual([ink.style.offsetX, ink.style.offsetY, slot.style.offsetX, slot.style.offsetY], [-2, -3, 4, 2])
        XCTAssertEqual([pill.style.offsetX + canvas.frame.minX, pill.style.offsetY + canvas.frame.minY], [78.5, 21.5])
        XCTAssertTrue(canvas.runtime.value(of: "dateContent")?.asList?.isEmpty == false && pill.style.tooltip == "Full timestamp")
        #if canImport(AppKit)
        XCTAssertFalse(canvas.isAccessibilityElement())
        #endif
        p.setFrame(CGRect(x: 0, y: 0, width: 110, height: 40), stamp: nil, stampFrame: .zero)
        XCTAssertTrue(canvas.element(id: "stamp") == nil && canvas.runtime.value(of: "dateContent")?.asList?.isEmpty == true)
    }

    func testZeroWidthTextAndShellKeepOnlyPermittedLinks() throws {
        try skipUnlessInvisibleTextHasNoWidth()
        let zw = NSMutableAttributedString(string: "\u{200B}\u{200B}", attributes: [.font: LoomFont.systemFont(ofSize: 14)])
        zw.addAttribute(.link, value: "open", range: NSRange(location: 0, length: 1)); zw.addAttribute(.link, value: "copy", range: NSRange(location: 1, length: 1))
        #if canImport(AppKit)
        let zwHost = try XCTUnwrap(TextSystem.shapeAttributedText(zw, maxWidth: 240, alignment: .natural, lineLimit: nil, mode: .compact, vouchedKeys: ChatLoomTextBubble.AttributeKeys.links))
        #else
        let zwLayout = TelegramTextLayout(zw, width: 240)
        let zwHost = try XCTUnwrap(LoomHostTextLayout(lines: zwLayout.lines.map(\.line), origins: zwLayout.drawnOrigins, size: zwLayout.layoutSize, lineHeight: zwLayout.drawnLineHeight,
                                        string: zwLayout.value.string, paletteIdentity: 0, supported: true, vouchedKeys: ChatLoomTextBubble.AttributeKeys.links))
        #endif
        let zwPrep = ChatPreviewParagraph.prepare(TelegramTextLayout(zw, width: 240).selectable(interactions: TextViewInteractions(makeLinkType: { $0.0 as? String == "copy" ? .code : .plain }), mayItems: false), zeroWidthHost: zwHost)
        XCTAssertTrue(zwHost.size.width == 0 && zwPrep.links.count == 1 && zwPrep.links["preview#0"]?.value as? String == "open" && zwPrep.layout?.links.first?.range == NSRange(location: 0, length: 1) && zwPrep.links["preview#1"] == nil)

        let shellStr = NSMutableAttributedString(string: "open copy more", attributes: [.font: LoomFont.systemFont(ofSize: 14)])
        shellStr.addAttribute(.link, value: "allowed", range: NSRange(location: 0, length: 4))
        shellStr.addAttribute(.link, value: "forbidden", range: NSRange(location: 5, length: 4))
        let shellText = TelegramTextLayout(shellStr, width: 180).selectable(interactions: TextViewInteractions(makeLinkType: { $0.0 as? String == "forbidden" ? .code : .plain }), mayItems: false)
        let paragraph = ChatPreviewParagraph(shell: true), window = shown(shellText, in: paragraph)
        defer { window.close() }
        let body = paragraph.view.rect(of: try XCTUnwrap(paragraph.view.element(id: "body-ink"))).insetBy(dx: 2, dy: 3)
        func point(_ range: NSRange) throws -> CGPoint { CGPoint(x: body.minX + (try XCTUnwrap(shellText.rects(of: range).first)).midX, y: body.midY) }
        XCTAssertTrue(try paragraph.ownsLink(at: point(NSRange(location: 0, length: 4))))
        XCTAssertFalse(try paragraph.ownsLink(at: point(NSRange(location: 5, length: 4))))
    }
}
