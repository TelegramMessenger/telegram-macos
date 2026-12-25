import Foundation
import LoomCompiler
import LoomCore
import LoomUI
import InlineStickerLayer
import SwiftSignalKit
import XCTest
import FoundationUtils; import Colors
import LoomSignalBridge
import PlatformServices
#if canImport(AppKit)
import LoomAppKit
#endif
import InputView
@testable import ChatDrawnRows
@testable import ChatUI

final class ChatLoomDrawnRowInteractionTests: XCTestCase {
    private typealias Progress = ChatLoomDrawnLinkProgress

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func textLayout(_ string: String, link: NSRange? = nil, date: NSRange? = nil) -> TelegramTextLayout {
        let text = NSMutableAttributedString(string: string, attributes: [.font: LoomFont.systemFont(ofSize: 14), .foregroundColor: PlatformColor.black.textValue])
        if let link { text.addAttribute(.link, value: "inapp://target", range: link) }
        if let date { text.addAttribute(TextInputAttributes.formattedDate, value: TextViewFormattedDateData(text: "date", date: 1000), range: date) }
        return TelegramTextLayout(text, width: 300)
    }

    private func hitPoint(in layout: TelegramTextLayout, date: Bool = false) -> CGPoint? {
        stride(from: CGFloat(1), to: layout.layoutSize.width, by: 1).lazy.map { CGPoint(x: $0, y: 5) }.first {
            date ? layout.formattedDate(at: $0) != nil : layout.link(at: $0) != nil
        }
    }

    private func previewWindow() throws -> (TestWindow, LoomView) {
        let window = UITestBootstrap.window(size: CGSize(width: 300, height: 100))
        let host = try LoomView(document: LoomCompiler.compile("VStack {}"))
        window.mount(host)
        return (window, host)
    }

    func testCursorAndHoverLinkHitTesting() throws {
        let body = textLayout("plain text then a link", link: NSRange(location: 18, length: 4))
        let frame = CGRect(origin: CGPoint(x: 40, y: 30), size: body.layoutSize)
        let linkPt = try XCTUnwrap(hitPoint(in: body))
        let absLink = CGPoint(x: frame.minX + linkPt.x, y: frame.minY + linkPt.y)

        let selectable = [ChatLoomDrawnRowInteraction.HoverText(frame: frame, layout: body, selectable: true)]
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: 42, y: 35), over: selectable), .iBeam)
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: absLink, over: selectable), .pointingHand)
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: 10, y: 35), over: selectable), .arrow)
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: 42, y: frame.maxY + 4), over: selectable), .arrow)

        let nonSelectable = [ChatLoomDrawnRowInteraction.HoverText(frame: frame, layout: body, selectable: false)]
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: 42, y: 35), over: nonSelectable), .arrow)
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: absLink, over: nonSelectable), .pointingHand)

        let name = textLayout("Alice via @bot", link: NSRange(location: 0, length: 5))
        let nameFrame = CGRect(origin: CGPoint(x: 50, y: 8), size: name.layoutSize)
        let headerTexts = [ChatLoomDrawnRowInteraction.HoverText(frame: nameFrame, layout: name, selectable: false)]
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: nameFrame.minX + 3, y: nameFrame.minY + 5), over: headerTexts), .pointingHand)
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: nameFrame.maxX - 3, y: nameFrame.minY + 5), over: headerTexts), .arrow)
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: 5, y: 5), over: []), .arrow)

        let hit = try XCTUnwrap(ChatLoomDrawnRowInteraction.link(at: absLink, over: selectable))
        XCTAssertTrue(hit.range == NSRange(location: 18, length: 4) && (hit.value as? String) == "inapp://target" && hit.layout === body)
        XCTAssertNil(ChatLoomDrawnRowInteraction.link(at: CGPoint(x: 42, y: 35), over: selectable))

        let dated = textLayout("meet at noon", link: NSRange(location: 8, length: 4), date: NSRange(location: 8, length: 4))
        let datePt = try XCTUnwrap(hitPoint(in: dated, date: true))
        let datedTexts = [ChatLoomDrawnRowInteraction.HoverText(frame: CGRect(origin: .zero, size: dated.layoutSize), layout: dated, selectable: true)]
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: datePt, over: datedTexts), .pointingHand)
        XCTAssertNil(ChatLoomDrawnRowInteraction.link(at: datePt, over: datedTexts))
    }

    func testLongHoverOpensPreviewAndCancellationOrStaleRowBlocksIt() throws {
        let (window, host) = try previewWindow()
        defer { window.close() }
        let interaction = ChatLoomDrawnRowInteraction()
        let body = textLayout("open the link now", link: NSRange(location: 9, length: 4))
        let link = ChatLoomDrawnRowInteraction.link(at: try XCTUnwrap(hitPoint(in: body)), over: [.init(frame: CGRect(origin: .zero, size: body.layoutSize), layout: body, selectable: true)])

        interaction.hoverLink(key: 3, link: link, in: host)

        let opened = expectation(description: "Link preview opened")
        var previews: [(value: String?, view: LoomView)] = []
        body.interactions.longHoverOnLink = { value, view in
            if let view = view as? LoomView { previews.append((value as? String, view)) }
            opened.fulfill()
            return nil
        }
        interaction.hoverLink(key: 3, link: link, in: host)
        interaction.hoverLink(key: 3, link: link, in: host)
        wait(for: [opened], timeout: 3)
        XCTAssertTrue(previews.count == 1 && previews.first?.value == "inapp://target" && previews.first?.view === host)

        let blocked = expectation(description: "Link preview stayed closed")
        blocked.isInverted = true
        body.interactions.longHoverOnLink = { _, _ in blocked.fulfill(); return nil }
        interaction.hoverLink(key: 3, link: link, in: host)
        interaction.hoverLink(key: 3, link: nil, in: host)
        interaction.hoverLink(key: 4, link: link, in: host)
        interaction.cancelLongHover()
        interaction.linkIsCurrent = { _, _ in false }
        interaction.hoverLink(key: 3, link: link, in: host)
        wait(for: [blocked], timeout: 1.5)
    }

    func testTooltipsAnswerForEveryTipOfTheHoveredRow() throws {
        let interaction = ChatLoomDrawnRowInteraction()
        let host = try LoomView(document: LoomCompiler.compile("VStack {}"))
        interaction.tooltipText = { "date \($0)" }
        let time = CGRect(x: 250, y: 70, width: 40, height: 16)
        let tips = [time, CGRect(x: 40, y: 8, width: 80, height: 16), .zero]
        interaction.hover(key: 7, tips: tips, in: host)
        let installed = try XCTUnwrap(interaction.tooltip)
        XCTAssertEqual(installed.key, 7)
        XCTAssertEqual(installed.tips, Array(tips.prefix(2)))
        #if canImport(AppKit)
        XCTAssertEqual((installed.shown as? HoverTooltip)?.text(), "date 7")
        XCTAssertTrue(installed.shown.responds(to: NSSelectorFromString("view:stringForToolTip:point:userData:")))
        #else
        for tip in installed.tips { XCTAssertEqual(host.hostTooltip(at: CGPoint(x: tip.midX, y: tip.midY)), "date 7") }
        XCTAssertNil(host.hostTooltip(at: CGPoint(x: 200, y: 40)))
        #endif
        interaction.hover(key: 7, tips: tips, in: host)
        XCTAssertTrue(interaction.tooltip?.shown === installed.shown)
        interaction.hover(key: 8, tips: [time.offsetBy(dx: 0, dy: -40)], in: host)
        XCTAssertEqual(interaction.tooltip?.key, 8)
        interaction.hover(key: 8, tips: [.zero], in: host)
        XCTAssertNil(interaction.tooltip)
        interaction.hover(key: 8, tips: [time], in: host)
        interaction.hover(key: nil, tips: [], in: host)
        XCTAssertNil(interaction.tooltip)
    }

    func testLinkProgressSpinnerBindingAndTapCancellation() throws {
        let frame = CGRect(x: 10, y: 4, width: 60, height: 16)
        for part in [Progress.Part.text(frame, color: PlatformColor(0x0000ff)), .block(frame, color: PlatformColor(0x0000ff)), .button(frame, color: PlatformColor(0x0000ff))] {
            guard case let .record(value)? = Progress.value(part, motion: true) else { return XCTFail("missing record") }
            XCTAssertTrue(value["x"]?.asDouble == 10 && value["w"]?.asDouble == 60 && value["m"] == .bool(true) && value["tint"] == ChatLoomDrawnRecord.color(PlatformColor(0x0000ff)))
            guard case let .record(still)? = Progress.value(part, motion: false) else { return XCTFail("missing still") }
            XCTAssertEqual(still["m"], .bool(false))
        }
        XCTAssertNil(Progress.value(.text(.zero, color: PlatformColor(0x0000ff)), motion: true))
        XCTAssertNil(Progress.value(.block(.zero, color: PlatformColor(0x0000ff)), motion: true))

        var states = [Bool]()
        let binding = LoomSpinnerBinding { states.append($0) }
        let firstHold = binding.hold(), secondHold = binding.hold()
        firstHold.dispose()
        firstHold.dispose()
        XCTAssertEqual(states, [true])
        secondHold.dispose()
        XCTAssertEqual(states, [true, false])

        let native = ChatLoomDrawnRowNative()
        let part = Progress.Part.block(CGRect(x: 0, y: 0, width: 100, height: 40), color: PlatformColor(0xff0000))
        let first = native.startLinkTap(key: 1, part: part)
        XCTAssertTrue(native.linkTap?.key == 1 && native.linkTap?.shown == false)
        var disposed = false
        first.bind(ActionDisposable { disposed = true })
        let held = first.hold()
        XCTAssertEqual(native.linkTap?.shown, true)
        let second = native.startLinkTap(key: 2, part: part)
        XCTAssertTrue(disposed && native.linkTap?.key == 2 && native.linkTap?.shown == false)
        held.dispose()
        XCTAssertEqual(native.linkTap?.shown, false)
        let hold2 = second.hold()
        XCTAssertEqual(native.linkTap?.shown, true)
        native.cancelLinkTap()
        XCTAssertNil(native.linkTap)
        hold2.dispose()
    }
}
