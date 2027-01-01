import AppKit
import ChatCore
import ChatModeTypes
import Colors
import FoundationUtils
import HostedRows
import InlineText
import InputDataUI
import InputView
import LoomAppKit
import LoomCore
@testable import LoomUI
import Strings
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func assertProtectedNonSelectable(_ view: LoomView, selectLength: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        let ink = try XCTUnwrap(view.element(id: "body-ink"), file: file, line: line)
        XCTAssertTrue(!view.acceptsFirstResponder && !ink.style.selectable && view.selectedTextRange == nil, file: file, line: line)
        view.setTextSelection(ink, NSRange(location: 0, length: selectLength))
        XCTAssertTrue(view.selectedText == nil && view.selectedAttributedText == nil && !view.responds(to: NSSelectorFromString("copy:")) && view.copyText?("synthetic") == true && view.copyAttributedText?(NSAttributedString(string: "synthetic")) == true, file: file, line: line)
    }

    private func pixels(_ view: any LoomPageView, scale: CGFloat) throws -> (bytes: [UInt8], width: Int) {
        let width = Int(view.bounds.width * scale), rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: Int(view.bounds.height * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = view.bounds.size; view.cacheDisplay(in: view.bounds, to: rep)
        return (ChatDecorationProbe.pixels(try XCTUnwrap(rep.cgImage)), width)
    }

    private func storyRingInk(_ view: any LoomPageView) throws -> [Bool] {
        let scale = 2.0, (bytes, width) = try pixels(view, scale: scale), ring = try XCTUnwrap(view.pageRect(id: "preview-avatar-ring"))
        return (0 ..< 12).map { step in
            let angle = Double(step) * .pi / 6 + 0.1, x = Int((ring.midX + cos(angle) * (ring.width / 2 - 1)) * scale), y = Int((ring.midY + sin(angle) * (ring.width / 2 - 1)) * scale)
            let pixel = bytes[(y * width + x) * 4 ..< (y * width + x) * 4 + 4].map(Int.init)
            return pixel[3] == 255 && pixel[1] > pixel[0] + 40 && pixel[2] > pixel[0] + 40
        }
    }

    func testMemberTagInkAndSpokenRows() throws {
        let interaction = try previewInteraction()
        for renderType: ChatItemRenderType in [.bubble, .list] {
            let item = try previewItem(tagEntry("Captain", renderType: renderType), interaction: interaction), view = try previewView(item)
            let row = try XCTUnwrap(view.subviews.first as? any LoomPageView)
            let name = try XCTUnwrap(row.pageRect(id: "preview-author-1")), badge = try XCTUnwrap(row.pageRect(id: "preview-admin-badge-ink-1"))
            for scale: CGFloat in [1, 2] {
                let ink = try pixels(row, scale: scale)
                func shades(_ rect: CGRect) -> Int { Set((Int(rect.minX * scale) ..< Int(rect.maxX * scale)).map { ink.bytes[(Int(rect.midY * scale) * ink.width + $0) * 4] }).count }
                XCTAssertTrue(shades(name) > 3 && shades(badge) > 3)
            }
        }

        let told = try previewItem(tagEntry("Captain", renderType: .bubble), interaction: interaction), toldRow = try XCTUnwrap(previewView(told).subviews.first as? any LoomPageView)
        let root = try XCTUnwrap(toldRow.accessibilityChildren()?.first as? NSAccessibilityElement)
        XCTAssertTrue(root.accessibilityLabel() == told.accessibilitySpokenLabel && root.accessibilityValue() as? String == told.accessibilitySpokenValue as? String && root.accessibilityCustomActions()?.map(\.name) ?? [] == told.accessibilityCustomActions?.map(\.name) ?? [])
        let prevAX = Platform.accessibilityTreeEnabled; Platform.accessibilityTreeEnabled = true; defer { Platform.accessibilityTreeEnabled = prevAX }
        for selects in [false, true] {
            let item = try previewItem(tagEntry("Captain", renderType: .bubble), interaction: previewInteraction(selects: selects))
            let frame = CGRect(x: 7, y: 11, width: item.width, height: item.height), host = NSView(frame: CGRect(x: 0, y: 0, width: 500, height: 200))
            let row = try XCTUnwrap(HostedRowView(frame: frame)); host.addSubview(row.view); row.set(item: item, animated: false)
            XCTAssertTrue(item.hostsRowView && host.hitTest(CGPoint(x: frame.midX, y: frame.midY)) === (selects ? row.view : host) && row.view.frame == frame && row.item === item)
            row.view.updateNow()
            let spoken = try XCTUnwrap(row.view.accessibilityChildren()?.first as? NSAccessibilityElement)
            XCTAssertTrue(spoken.isAccessibilityElement() && Platform.current.accessibility.role(of: spoken) == (item.accessibilityRole ?? .group) && spoken.accessibilityLabel() == item.accessibilitySpokenLabel && (spoken.accessibilityValue() as? String) == (item.accessibilitySpokenValue as? String))
        }
    }

    func testReplySurfaceSpeaksAndNeverCopiesProtectedReplies() throws {
        let text = "A reply that is much longer than the bubble and has to be cut at the end of its only line, whatever the width is"
        let group = makeChatTestGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(0)), title: "Group", participantCount: 3)
        let source = cardMessage(id: 9, chat: group, media: []).withUpdatedText(text), interaction = try previewInteraction()
        let item = try previewItem(tagEntry(nil, renderType: .bubble, replyTo: source), interaction: interaction)
        let row = try previewView(item), surface = try XCTUnwrap(previewReplySurface(in: row))

        var opened = [EngineMessage.Id](), focused = 0
        interaction.focusInputField = { focused += 1 }; interaction.focusMessageId = { _, target, _ in opened.append(target.messageId) }
        let window = PreviewPointerWindow.host(row); defer { window.close() }
        let btn = try XCTUnwrap(surface.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }.first { $0.accessibilityRole() == .button && $0.accessibilityLabel()?.hasSuffix(text) == true })
        XCTAssertTrue(btn.accessibilityPerformPress() && focused == 1 && opened == [source.id])

        let protItem = try previewItem(tagEntry(nil, renderType: .bubble, replyTo: source.withUpdatedFlags(.CopyProtected)), interaction: interaction)
        window.sharingType = .none; rebind(row, protItem)
        let protSurf = try XCTUnwrap(previewReplySurface(in: row))
        XCTAssertTrue(protSurf === surface && protSurf.subviews.isEmpty && !protSurf.acceptsFirstResponder && window.sharingType == .none && protSurf.selectedPageText == nil)
        let copies = NSPasteboard.general.changeCount
        _ = protSurf.tryToPerform(NSSelectorFromString("copy:"), with: nil); XCTAssertEqual(NSPasteboard.general.changeCount, copies)
        let protBtn = try XCTUnwrap(protSurf.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }.first)
        XCTAssertTrue(protBtn.accessibilityRole() == .button && protBtn.accessibilityLabel()?.hasSuffix(text) == true && (protBtn.accessibilityChildren() ?? []).isEmpty && protBtn.accessibilityPerformPress())
        let center = CGPoint(x: protSurf.bounds.midX, y: protSurf.bounds.midY)
        try window.clickNative(protSurf, at: center)
        XCTAssertTrue(focused == 3 && opened == [source.id, source.id, source.id])
    }

    func testAvatarRingInkAndFloatingStoryTransition() throws {
        let interaction = try previewInteraction(), stories = EnginePeerStoryStats(totalCount: 1, unseenCount: 1, hasUnseenCloseFriends: false, hasLiveItems: false)
        let item = try previewItem(tagEntry(nil, renderType: .list), interaction: interaction), row = try previewView(item)
        let avatarSurf = { self.previewSurface("preview-avatar", in: row) }
        let surface = try XCTUnwrap(avatarSurf()), spoken = { (view: any LoomPageView) in view.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }.first { $0.accessibilityRole() == .button } }
        XCTAssertTrue(try surface.subviews.isEmpty && XCTUnwrap(surface.attachmentLayer(id: "preview-avatar-image")).sublayers?.isEmpty == false && surface.frame == CGRect(x: item.leftInset, y: 6, width: 36, height: 36) && spoken(surface)?.accessibilityLabel()?.isEmpty == false)
        let listWindow = PreviewPointerWindow.host(row); defer { listWindow.close() }
        rebind(row, try previewItem(tagEntry(nil, renderType: .list, storyStats: stories), interaction: interaction))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        XCTAssertTrue(try avatarSurf() === surface && !storyRingInk(surface).contains(false))

        let storyItem = try previewItem(tagEntry(nil, renderType: .bubble, storyStats: stories), interaction: interaction)
        let floating = ChatLoomAvatar(try XCTUnwrap(ChatLoomAvatar.document)), fv = floating.view
        fv.setFrameSize(CGSize(width: 36, height: 36)); floating.update(storyItem, peer: EnginePeer(try XCTUnwrap(storyItem.peer)))
        let container = NSView(frame: CGRect(x: 0, y: 0, width: 200, height: 120)), window = PreviewPointerWindow.host(container); defer { window.close() }
        fv.frame.origin = CGPoint(x: 14, y: 20); container.addSubview(fv); fv.updateNow()
        let imgLayer = try XCTUnwrap(fv.attachmentLayer(id: "preview-avatar-image"))
        XCTAssertEqual(try storyRingInk(fv), Array(repeating: true, count: 12))
        XCTAssertTrue(try fv.subviews.isEmpty && XCTUnwrap(spoken(fv)).isAccessibilityElement() && fv.hitTest(fv.convert(CGPoint(x: 18, y: 18), to: container)) === fv)
        let anchor = try XCTUnwrap(floating.storyControl as? LoomInteractionView)
        anchor.alphaValue = 0; CATransaction.flush(); XCTAssertTrue(imgLayer.isHidden)
        XCTAssertEqual(try storyRingInk(fv), Array(repeating: true, count: 12))
        anchor.alphaValue = 1; CATransaction.flush(); XCTAssertFalse(imgLayer.isHidden)
    }

    func testPreviewBodySelectionLinksRightClickAndCopyProtectedPreviews() throws {
        let text = "Plain words, then a linked and code"
        let attrs = [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 20 ..< 26, type: .TextUrl(url: "https://telegram.org"))])]
        let interaction = try previewInteraction(selects: true)
        var opened: [Any] = []
        InputDataUIHooks.install(mainWindow: { preconditionFailure() }, globalLinkExecutor: { TextViewInteractions(processURL: { opened.append($0) }) })
        let entry = tagEntry(nil, renderType: .bubble, text: text, attributes: attrs)
        let item = try previewItem(entry, interaction: interaction), previewLabel = try XCTUnwrap(item.previewText as? TelegramTextLayout)
        var menuReqs: [Bool] = []; previewLabel.interactions.menuItems = { menuReqs.append($0 != nil); return .complete() }
        let row = try previewView(item), view = try XCTUnwrap(previewParagraph(in: row)), el = try XCTUnwrap(view.element(id: "body-ink"))
        let window = PreviewPointerWindow.host(row, key: true); defer { window.close() }
        let ink = view.rect(of: el)
        let pt: (NSRange) throws -> CGPoint = { let r = try XCTUnwrap(previewLabel.rects(of: $0).first); return CGPoint(x: ink.minX + 2 + r.midX, y: ink.minY + 3 + r.midY) }
        let plain = try pt(NSRange(location: 0, length: 5)), link = try pt(NSRange(location: 20, length: 6))
        XCTAssertTrue(view.nativeParagraphLink(at: plain) == nil && view.nativeParagraphLink(at: link) != nil)
        try window.clickNative(view, at: link); XCTAssertEqual(opened.count, 1)
        try window.clickNative(view, at: plain, clicks: 2); XCTAssertEqual(view.selectedText, "Plain")
        var navCalls = 0; window.set(handler: { _ in navCalls += 1; return .invoked }, with: row, for: .RightArrow, priority: .medium)
        window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.shift], timestamp: 2, windowNumber: window.windowNumber, context: nil, characters: "\u{F703}", charactersIgnoringModifiers: "\u{F703}", isARepeat: false, keyCode: 124)))
        XCTAssertTrue(view.selectedText == "Plain " && navCalls == 0 && !view.handleTaking("key", [.string("left"), .list([])]))
        _ = view.resignFirstResponder(); XCTAssertNil(view.selectedText)
        try window.rightClick(view, at: try pt(NSRange(location: 1, length: 1))); XCTAssertTrue(menuReqs.isEmpty && view.selectedTextRange == nil)
        try window.rightClick(view, at: try pt(NSRange(location: 21, length: 1))); XCTAssertTrue(menuReqs == [true] && view.selectedTextRange == NSRange(location: 20, length: 6))
        try window.rightClick(view, at: try pt(NSRange(location: 3, length: 1))); XCTAssertTrue(menuReqs == [true, false] && view.selectedTextRange == NSRange(location: 20, length: 6))
        _ = view.resignFirstResponder()
        let bodyAX = try XCTUnwrap(view.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }.first)
        let linkAX = try XCTUnwrap(bodyAX.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }.first)
        XCTAssertTrue(bodyAX.accessibilityValue() as? String == text && linkAX.accessibilityRole() == .link && linkAX.accessibilityPerformPress() && opened.count == 2)
        rebind(row, try previewItem(entry, interaction: previewInteraction()))
        XCTAssertTrue(previewParagraph(in: row) === view && view.element(id: "body-ink")?.style.selectable == false && view.nativeParagraphLink(at: link) != nil)

        let ordinary = try previewItem(tagEntry(nil, renderType: .bubble, text: "Visible mock"), interaction: interaction)
        let oFrame = CGRect(x: 0, y: 0, width: ordinary.width, height: ordinary.height), mount = try XCTUnwrap(ordinary.mountPreview(in: oFrame))
        let root = mount.view, paragraph = try XCTUnwrap(previewParagraph(in: root))
        paragraph.setTextSelection(try XCTUnwrap(paragraph.element(id: "body-ink")), NSRange(location: 0, length: 7))
        XCTAssertEqual(paragraph.selectedText, "Visible")
        for flags: EngineMessage.Flags in [.Incoming, [.Incoming, .CopyProtected]] {
            let inv = try previewItem(tagEntry(nil, renderType: .bubble, text: "\u{200B}", flags: flags), interaction: interaction)
            XCTAssertTrue(mount.bind(inv, in: CGRect(x: 0, y: 0, width: inv.width, height: inv.height), animated: false) && previewParagraph(in: root) === paragraph)
            try assertProtectedNonSelectable(paragraph, selectLength: 1)

            let dec = try previewItem(tagEntry(nil, renderType: .bubble, text: "  ", attributes: [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 2, type: .Underline)])], flags: flags), interaction: interaction)
            let dm = try XCTUnwrap(dec.mountPreview(in: CGRect(x: 10, y: 20, width: dec.width, height: dec.height))), dp = try XCTUnwrap(previewParagraph(in: dm.view))
            try assertProtectedNonSelectable(dp, selectLength: 2)
        }
        XCTAssertTrue(try mount.bind(ordinary, in: oFrame, animated: false) && previewParagraph(in: root) === paragraph && XCTUnwrap(paragraph.element(id: "body-ink")).style.selectable && paragraph.selectedTextRange == nil)

        let allowed = try previewItem(entry, interaction: interaction), protected = try previewItem(tagEntry(nil, renderType: .bubble, text: text, attributes: attrs, flags: [.Incoming, .CopyProtected]), interaction: interaction)
        let rFrame = CGRect(origin: .zero, size: CGSize(width: allowed.width, height: allowed.height)), pm = try XCTUnwrap(allowed.mountPreview(in: rFrame))
        let pRow = pm.view, pv = try XCTUnwrap(previewParagraph(in: pRow))
        pv.setTextSelection(try XCTUnwrap(pv.element(id: "body-ink")), NSRange(location: 0, length: 5)); XCTAssertEqual(pv.selectedText, "Plain")
        let pw = PreviewPointerWindow.host(pRow); defer { pw.close() }
        XCTAssertTrue(pm.bind(protected, in: rFrame, animated: false) && pv === previewParagraph(in: pRow))
        try assertProtectedNonSelectable(pv, selectLength: 5)
        XCTAssertFalse(pv.handleTaking("key", [.string("right"), .list([.string("shift")])]))
        let pLabel = TelegramTextLayout(protected.text, width: try XCTUnwrap(protected.geometry).blockWidth), pInk = pv.rect(of: try XCTUnwrap(pv.element(id: "body-ink")))
        let pPt: (NSRange) throws -> CGPoint = { let r = try XCTUnwrap(pLabel.rects(of: $0).first); return CGPoint(x: pInk.minX + 2 + r.midX, y: pInk.minY + 3 + r.midY) }
        let pLink = try pPt(NSRange(location: 20, length: 6)), pPlain = try pPt(NSRange(location: 0, length: 5))
        XCTAssertTrue(pv.nativeParagraphLink(at: pLink) != nil && pv.nativeParagraphLink(at: pPlain) == nil && pRow.hitTest(pv.convert(pLink, to: pRow.superview)) === pv && pRow.hitTest(pv.convert(pPlain, to: pRow.superview)) === pRow)
        let axWas = Platform.accessibilityTreeEnabled; Platform.accessibilityTreeEnabled = true; defer { Platform.accessibilityTreeEnabled = axWas }
        let pBody = try XCTUnwrap(pv.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }.first)
        XCTAssertTrue(try pBody.accessibilityRole() == .staticText && pBody.accessibilityValue() as? String == text && XCTUnwrap(pBody.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }.first).accessibilityRole() == .link)
    }
}
