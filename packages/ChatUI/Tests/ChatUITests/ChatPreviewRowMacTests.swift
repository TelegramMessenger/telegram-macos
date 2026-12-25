import AppKit
import ChatCore
import ChatDrawnRows
import ChatModeTypes
import Colors
import FoundationUtils
import HostedRows
import InlineStickerLayer
import InputDataUI
import InputView
import LoomAppKit
import LoomCore
import LoomUI
import Postbox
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

    private func storyRingInk(_ view: LoomView) throws -> [Bool] {
        let (bytes, width) = try ChatDecorationProbe.pixels(view, scale: 2), ring = view.rect(of: try XCTUnwrap(view.element(id: "preview-avatar-ring")))
        return (0 ..< 12).map { step in
            let angle = Double(step) * .pi / 6 + 0.1, x = Int((ring.midX + cos(angle) * (ring.width / 2 - 1)) * 2), y = Int((ring.midY + sin(angle) * (ring.width / 2 - 1)) * 2)
            let pixel = bytes[(y * width + x) * 4 ..< (y * width + x) * 4 + 4].map(Int.init)
            return pixel[3] == 255 && pixel[1] > pixel[0] + 40 && pixel[2] > pixel[0] + 40
        }
    }

    func testMemberTagInkAndSpokenRows() throws {
        let interaction = try previewInteraction()
        for renderType: ChatItemRenderType in [.bubble, .list] {
            let item = try previewItem(tagEntry("Captain", renderType: renderType), interaction: interaction), view = try previewView(item)
            let row = try XCTUnwrap(view.subviews.compactMap { $0 as? LoomView }.first { $0.runtime.value(of: "previewRowRoot")?.isTruthy == true })
            let name = try XCTUnwrap(row.element(id: "preview-author-1")), badge = try XCTUnwrap(row.element(id: "preview-admin-badge-ink-1"))
            for scale: CGFloat in [1, 2] {
                let ink = try ChatDecorationProbe.pixels(row, scale: scale)
                func shades(_ rect: CGRect) -> Int { Set((Int(rect.minX * scale) ..< Int(rect.maxX * scale)).map { ink.bytes[(Int(rect.midY * scale) * ink.width + $0) * 4] }).count }
                XCTAssertTrue(shades(row.rect(of: name)) > 3 && shades(row.rect(of: badge)) > 3)
            }
        }

        let prevAX = Platform.accessibilityTreeEnabled; Platform.accessibilityTreeEnabled = true; defer { Platform.accessibilityTreeEnabled = prevAX }
        for selects in [false, true] {
            let item = try previewItem(tagEntry("Captain", renderType: .bubble), interaction: previewInteraction(selects: selects))
            let frame = CGRect(x: 7, y: 11, width: item.width, height: item.height), host = NSView(frame: CGRect(x: 0, y: 0, width: 500, height: 200))
            let row = try XCTUnwrap(HostedRowView(frame: frame)); host.addSubview(row.view); row.set(item: item, animated: false)
            XCTAssertTrue(item.hostsRowView && host.hitTest(CGPoint(x: frame.midX, y: frame.midY)) === (selects ? row.view : host) && row.view.frame == frame && row.item === item && row.isAccessibilityElement() && row.view.isAccessibilityElement())
            XCTAssertTrue(Platform.current.accessibility.role(of: row.view) == (item.accessibilityRole ?? .group) && row.view.accessibilityLabel() == item.accessibilitySpokenLabel && (row.view.accessibilityValue() as? String) == (item.accessibilitySpokenValue as? String))
        }
    }

    func testReplySurfaceSpeaksAndNeverCopiesProtectedReplies() throws {
        installChatDrawnRowsHooksIfNeeded()
        let text = "A reply that is much longer than the bubble and has to be cut at the end of its only line, whatever the width is"
        let group = makeChatTestGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(0)), title: "Group", participantCount: 3)
        let source = cardMessage(id: 9, chat: group, media: []).withUpdatedText(text), interaction = try previewInteraction()
        let item = try previewItem(tagEntry(nil, renderType: .bubble, replyTo: source), interaction: interaction)
        let reply = try XCTUnwrap(item.previewReply), message = try XCTUnwrap(reply.measuredHistoryMessage)
        XCTAssertTrue(message.lineLimit == 1 && message.layout.lines.count == 1 && message.layout.isTruncated && reply.messageSpans?.string == message.layout.string.string)
        let row = try previewView(item), surface = try XCTUnwrap(previewReplySurface(in: row)), acc = try XCTUnwrap(surface.element(id: "preview-reply"))
        XCTAssertTrue(surface.nativeView(for: acc) == nil && acc.style.accessibilityRole == "button" && acc.style.accessibilityLabel.hasSuffix(text) && surface.frame.size == reply.size && surface.subviews.isEmpty)

        var opened = [MessageId](), focused = 0
        interaction.focusInputField = { focused += 1 }; interaction.focusMessageId = { _, target, _ in opened.append(target.messageId) }
        let window = PreviewPointerWindow.host(row); defer { window.close() }
        let btn = try XCTUnwrap(surface.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }.first { $0.accessibilityLabel() == acc.style.accessibilityLabel })
        XCTAssertTrue(btn.accessibilityPerformPress() && focused == 1 && opened == [source.id])
        let preview = ChatLoomAppearancePreview(interaction: interaction, layout: .settings); preview.update(entries: [item.entry], presentation: theme)
        XCTAssertTrue(preview.height(width: 460) > 24 && preview.makeControl() != nil)

        let elsewhere = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(4)), name: "Alice")
        let foreign = try previewItem(tagEntry(nil, renderType: .list, replyTo: cardMessage(id: 9, chat: elsewhere, media: []).withUpdatedText(text)), interaction: interaction)
        XCTAssertEqual(try XCTUnwrap(foreign.previewReply).measuredHistoryHeader?.layout.embeddedItems.count, 1)
        rebind(row, foreign); XCTAssertTrue(previewReplySurface(in: row) === surface && surface.subviews.isEmpty)

        let protItem = try previewItem(tagEntry(nil, renderType: .bubble, replyTo: source.withUpdatedFlags(.CopyProtected)), interaction: interaction)
        XCTAssertTrue(try XCTUnwrap(protItem.previewReply).replyIsCopyProtected)
        window.sharingType = .none; rebind(row, protItem)
        let protSurf = try XCTUnwrap(previewReplySurface(in: row))
        XCTAssertTrue(protSurf === surface && protSurf.subviews.isEmpty && !protSurf.acceptsFirstResponder && window.sharingType == .none && protSurf.selectedText == nil && protSurf.selectedAttributedText == nil)
        var copied = [String](); protSurf.copyText = { copied.append($0); return true }
        _ = protSurf.tryToPerform(NSSelectorFromString("copy:"), with: nil); XCTAssertTrue(copied.isEmpty)
        protSurf.runtime.root.forEachDescendant { XCTAssertTrue(!$0.style.selectable && protSurf.nativeView(for: $0) == nil) }
        let protBtn = try XCTUnwrap(protSurf.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }.first)
        XCTAssertTrue(protBtn.accessibilityRole() == .button && protBtn.accessibilityLabel()?.hasSuffix(text) == true && (protBtn.accessibilityChildren() ?? []).isEmpty && protBtn.accessibilityPerformPress())
        let center = CGPoint(x: protSurf.bounds.midX, y: protSurf.bounds.midY)
        XCTAssertTrue(row.hitTest(protSurf.convert(center, to: row.superview)) === protSurf)
        try window.clickNative(protSurf, at: center)
        XCTAssertTrue(focused == 3 && opened == [source.id, source.id, source.id])
        rebind(row, item); XCTAssertTrue(previewReplySurface(in: row) != nil && surface.subviews.isEmpty)
    }

    func testAvatarRingInkAndFloatingStoryTransition() throws {
        let interaction = try previewInteraction(), stories = PeerStoryStats(totalCount: 1, unseenCount: 1, hasUnseenCloseFriends: false, hasLiveItems: false)
        let item = try previewItem(tagEntry(nil, renderType: .list), interaction: interaction), row = try previewView(item)
        let avatarSurf = { self.descendants(LoomView.self, in: row).first { $0.element(id: "preview-avatar") != nil } }
        let surface = try XCTUnwrap(avatarSurf()), art = try XCTUnwrap(surface.element(id: "preview-avatar"))
        XCTAssertTrue(try surface.nativeView(for: art) == nil && (XCTUnwrap(surface.element(id: "preview-avatar-image")).renderObject as? CALayer)?.sublayers?.isEmpty == false && surface.frame == CGRect(x: item.leftInset, y: 6, width: 36, height: 36) && !art.style.accessibilityLabel.isEmpty)
        rebind(row, try previewItem(tagEntry(nil, renderType: .list, storyStats: stories), interaction: interaction))
        XCTAssertTrue(try avatarSurf() === surface && !storyRingInk(surface).contains(false))

        let missing = try previewItem(tagEntry(nil, renderType: .list, storyStats: stories, hasAuthor: false), interaction: interaction)
        XCTAssertNil(missing.peer)

        let storyItem = try previewItem(tagEntry(nil, renderType: .bubble, storyStats: stories), interaction: interaction)
        let floating = ChatLoomAvatar(try XCTUnwrap(ChatLoomAvatar.document)), fv = floating.view
        fv.setFrameSize(CGSize(width: 36, height: 36)); floating.update(storyItem, peer: try XCTUnwrap(storyItem.peer))
        let container = NSView(frame: CGRect(x: 0, y: 0, width: 200, height: 120)), window = PreviewPointerWindow.host(container); defer { window.close() }
        fv.frame.origin = CGPoint(x: 14, y: 20); container.addSubview(fv); fv.updateNow()
        let imgLayer = try XCTUnwrap(fv.element(id: "preview-avatar-image")?.renderObject as? CALayer)
        XCTAssertEqual(try storyRingInk(fv), Array(repeating: true, count: 12))
        XCTAssertTrue(try fv.subviews.isEmpty && XCTUnwrap(fv.element(id: "preview-avatar")).style.accessibilityRole == "button" && fv.hitTest(fv.convert(CGPoint(x: 18, y: 18), to: container)) === fv)
        var opened: [(MessageId, PeerId)] = []; interaction.openChatPeerStories = { id, p, _ in opened.append((id, p)) }
        fv.handle("activateAvatar", [.bool(true)])
        XCTAssertTrue(try opened.count == 1 && opened.first?.0 == XCTUnwrap(storyItem.message).id && opened.first?.1 == XCTUnwrap(storyItem.peer).id)
        let anchor = try XCTUnwrap(floating.storyControl as? LoomInteractionView)
        XCTAssertTrue(anchor.frame == CGRect(x: 3, y: 3, width: 30, height: 30) && anchor.hitTest(CGPoint(x: 8, y: 8)) == nil)
        let orig = anchor.convert(anchor.bounds, to: container); fv.frame.origin.y += 20
        XCTAssertEqual(anchor.convert(anchor.bounds, to: container), orig.offsetBy(dx: 0, dy: 20))
        anchor.alphaValue = 0; CATransaction.flush(); XCTAssertTrue(imgLayer.isHidden)
        XCTAssertEqual(try storyRingInk(fv), Array(repeating: true, count: 12))
        anchor.alphaValue = 1; CATransaction.flush(); XCTAssertFalse(imgLayer.isHidden)
    }

    func testPreviewBodySelectionLinksRightClickAndCopyProtectedPreviews() throws {
        let text = "Plain words, then a linked and code"
        let attrs = [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 20 ..< 26, type: .TextUrl(url: "https://telegram.org"))])]
        let interaction = try previewInteraction(selects: true)
        var opened: [Any] = []
        InputDataUIHooks.install(.init(mainWindow: { preconditionFailure() }, globalLinkExecutor: { TextViewInteractions(processURL: { opened.append($0) }) }))
        LinkHooks.install(.init(callbackLink: { v, _ in v }, openExternalLink: { _, _ in }, markdownLink: { $0 }, externalLink: { _, t in t }))
        let entry = tagEntry(nil, renderType: .bubble, text: text, attributes: attrs)
        let item = try previewItem(entry, interaction: interaction), previewLabel = try XCTUnwrap(item.previewText as? TelegramTextLayout)
        var menuReqs: [Bool] = []; previewLabel.interactions.menuItems = { menuReqs.append($0 != nil); return .complete() }
        let row = try previewView(item), view = try XCTUnwrap(previewParagraph(in: row)), el = try XCTUnwrap(view.element(id: "body-ink"))
        XCTAssertTrue(view.nativeView(for: el) == nil && view.nativeParagraphText?.string == text)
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
        for flags: MessageFlags in [.Incoming, [.Incoming, .CopyProtected]] {
            let inv = try previewItem(tagEntry(nil, renderType: .bubble, text: "\u{200B}", flags: flags), interaction: interaction)
            let lbl = try XCTUnwrap(inv.previewText), meas = try XCTUnwrap(inv.body).host
            XCTAssertTrue(lbl.layoutSize.width == 0 && meas.size == lbl.layoutSize && ChatPreviewParagraph.prepare(lbl).isShell && !ChatPreviewParagraph.prepare(lbl, zeroWidthHost: meas).isShell && ChatPreviewParagraph.prepare(lbl, zeroWidthHost: meas.withHighlight([CGRect(x: 0, y: 0, width: 5, height: 3)], color: PlatformColor(0xff0000).cgColor)).isShell)
            XCTAssertTrue(mount.bind(inv, in: CGRect(x: 0, y: 0, width: inv.width, height: inv.height), animated: false) && previewParagraph(in: root) === paragraph)
            let bInk = try XCTUnwrap(paragraph.element(id: "body-ink"))
            XCTAssertTrue(try paragraph.rect(of: bInk).insetBy(dx: 2, dy: 3).size == lbl.layoutSize && !(paragraph.allowsHitTest?(CGPoint(x: paragraph.rect(of: bInk).midX, y: paragraph.rect(of: bInk).midY)) ?? true) && paragraph.rect(of: XCTUnwrap(paragraph.element(id: "stamp"))).width > 0 && paragraph.element(id: "stamp-date") != nil)
            try assertProtectedNonSelectable(paragraph, selectLength: 1)

            let dec = try previewItem(tagEntry(nil, renderType: .bubble, text: "  ", attributes: [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 2, type: .Underline)])], flags: flags), interaction: interaction)
            let dt = try XCTUnwrap(dec.previewText), dh = try XCTUnwrap(dec.body).host
            XCTAssertTrue(dt.layoutSize.width == 0 && !dh.fills.isEmpty && ChatPreviewParagraph.prepare(dt, zeroWidthHost: dh).isShell && ChatPreviewParagraph.prepare(dt).isShell)
            let dm = try XCTUnwrap(dec.mountPreview(in: CGRect(x: 10, y: 20, width: dec.width, height: dec.height))), dp = try XCTUnwrap(previewParagraph(in: dm.view)), db = try XCTUnwrap(dp.element(id: "body-ink"))
            XCTAssertTrue(dp.runtime.value(of: "content") == .list([]) && dp.element(id: "stamp-date") != nil && dp.rect(of: db).insetBy(dx: 2, dy: 3).size == dt.layoutSize && !(dp.allowsHitTest?(CGPoint(x: dp.rect(of: db).midX, y: dp.rect(of: db).midY)) ?? true))
            try assertProtectedNonSelectable(dp, selectLength: dt.attributedString.length)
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
