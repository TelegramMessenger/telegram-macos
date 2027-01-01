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
        var opened = 0
        InputDataUIHooks.install(mainWindow: { preconditionFailure() }, globalLinkExecutor: { TextViewInteractions(processURL: { _ in opened += 1 }) })
        let allowed = try previewItem(tagEntry(nil, renderType: .bubble, text: text, attributes: attrs), interaction: interaction)
        let protected = try previewItem(tagEntry(nil, renderType: .bubble, text: text, attributes: attrs, flags: [.Incoming, .CopyProtected]), interaction: interaction)
        let blank = try previewItem(tagEntry(nil, renderType: .bubble, text: "\u{200B}"), interaction: interaction)
        let frame = CGRect(x: 0, y: 0, width: allowed.width, height: allowed.height), mount = try XCTUnwrap(allowed.mountPreview(in: frame)), view = mount.view
        let window = PreviewPointerWindow.host(view, key: true); defer { window.close() }
        view.updateNow()
        let label = try XCTUnwrap(allowed.previewText), body = try XCTUnwrap(view.pageRect(id: "preview-body"))
        func place(_ range: NSRange) throws -> CGPoint {
            let rect = try XCTUnwrap(label.rects(of: range).first)
            return CGPoint(x: body.minX + rect.midX, y: body.minY + rect.midY)
        }
        func spokenLink() -> NSAccessibilityElement? {
            var left = view.accessibilityChildren() ?? []
            while let next = left.popLast() as? NSAccessibilityElement {
                if next.accessibilityRole() == .link { return next }
                left += next.accessibilityChildren() ?? []
            }
            return nil
        }
        let plain = try place(NSRange(location: 0, length: 5)), link = try place(NSRange(location: 20, length: 6))
        XCTAssertTrue(view.linkTarget(at: plain) == nil && view.linkTarget(at: link) != nil)
        try window.clickNative(view, at: link)
        XCTAssertEqual(opened, 1)
        try window.clickNative(view, at: plain, clicks: 2)
        XCTAssertEqual(view.selectedPageText?.text, "Plain")
        var shortcuts = 0
        window.set(handler: { _ in shortcuts += 1; return .invoked }, with: view, for: .RightArrow, priority: .medium)
        let arrow = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.shift], timestamp: 2, windowNumber: window.windowNumber, context: nil,
                                                   characters: "\u{F703}", charactersIgnoringModifiers: "\u{F703}", isARepeat: false, keyCode: 124))
        window.sendEvent(arrow)
        XCTAssertTrue(view.selectedPageText?.text == "Plain " && shortcuts == 0, "the window's own shortcut waits for the selection")
        XCTAssertTrue(spokenLink()?.accessibilityPerformPress() == true && opened == 2)

        for other in [protected, blank] {
            XCTAssertTrue(mount.bind(other, in: CGRect(x: 0, y: 0, width: other.width, height: other.height), animated: false))
            view.updateNow()
            XCTAssertTrue(view.selectedPageText == nil && !view.acceptsFirstResponder && previewBody(in: view)?.way == "never")
            try window.clickNative(view, at: plain, clicks: 2)
            XCTAssertNil(view.selectedPageText)
            window.sendEvent(arrow)
            XCTAssertNil(view.selectedPageText)
            XCTAssertNil(view.validRequestor(forSendType: .string, returnType: nil))
            let copy = NSMenuItem(title: "Copy", action: NSSelectorFromString("copy:"), keyEquivalent: "c")
            XCTAssertEqual((view as? NSUserInterfaceValidations)?.validateUserInterfaceItem(copy), false)
        }
        XCTAssertTrue(mount.bind(protected, in: frame, animated: false))
        view.updateNow()
        try window.clickNative(view, at: link)
        XCTAssertEqual(opened, 3, "a link of a protected message still opens")
        XCTAssertNotNil(spokenLink())
        XCTAssertTrue(mount.bind(allowed, in: frame, animated: false))
        view.updateNow()
        try window.clickNative(view, at: plain, clicks: 2)
        XCTAssertEqual(view.selectedPageText?.text, "Plain")
    }

    func testAPreviewThatChangesItsThemeDrawsItsNameAndTimeOnce() throws {
        let interaction = try previewInteraction(selects: true)
        let row: (TelegramPresentationTheme) throws -> ChatCompactTextItem = { look in
            let entry = self.tagEntry(nil, renderType: .bubble, text: "A preview with a time at the end of its only line", flags: .Incoming)
            let item = try XCTUnwrap(ChatMessagePreview.makeRow(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: look) as? ChatCompactTextItem)
            _ = item.makeSize(460, oldWidth: 0)
            return item
        }
        var pictures: [[UInt8]] = []
        for changes in [false, true] {
            let item = try row(changes ? theme : darkAppearance), frame = CGRect(x: 0, y: 0, width: item.width, height: item.height)
            let mount = try XCTUnwrap(item.mountPreview(in: frame)), window = PreviewPointerWindow.host(mount.view)
            defer { window.close() }
            mount.view.updateNow()
            if changes {
                _ = try pixels(mount.view, scale: 2)
                XCTAssertTrue(mount.bind(try row(darkAppearance), in: frame, animated: false))
                mount.view.updateNow()
            }
            let (bytes, width) = try pixels(mount.view, scale: 2)
            for id in ["preview-author-1", "stamp"] {
                let rect = try XCTUnwrap(mount.view.pageRect(id: id)), columns = Int(rect.minX * 2) ..< Int(rect.maxX * 2)
                pictures.append((Int(rect.minY * 2) ..< Int(rect.maxY * 2)).flatMap { bytes[($0 * width + columns.lowerBound) * 4 ..< ($0 * width + columns.upperBound) * 4] })
            }
        }
        XCTAssertTrue(pictures[0] == pictures[2] && Set(pictures[0]).count > 3, "name")
        XCTAssertTrue(pictures[1] == pictures[3] && Set(pictures[1]).count > 3, "time")
    }
}
