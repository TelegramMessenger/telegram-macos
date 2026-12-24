import XCTest
import Cocoa
import ChatCore
import ColorPalette
import InlineStickerLayer
import InputDataUI
import InputView
import LoomCore
import LoomAppKit; import FoundationUtils; import Colors
import LoomTelegram
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
@testable import ChatHeaderPanels
@testable import ChatUI

final class ChatHeaderDocumentLayoutTests: XCTestCase {
    func testRoutingMotionPanelsImagesAndBotAdContent() throws {
        XCTAssertEqual(ChatHeaderDocumentLayout.route("p12|select.3")?.key, "p12")
        XCTAssertEqual(ChatHeaderDocumentLayout.route("p12|select.3")?.id, "select.3")
        XCTAssertEqual(ChatHeaderDocumentLayout.route("bar|avatar")?.key, "bar")
        XCTAssertEqual(ChatHeaderDocumentLayout.route("cluster|menu")?.id, "menu")
        XCTAssertNil(ChatHeaderDocumentLayout.route("dismiss"))

        XCTAssertTrue(ChatHeaderLoomPanels.loomClass(.restartTopic) == ChatRestartTopicLoomView.self)
        XCTAssertNil(ChatHeaderLoomPanels.loomClass(.none))
        XCTAssertEqual(ChatHeaderDocumentView.menuSlot("p3"), "menu.p3")
        XCTAssertNotEqual(ChatHeaderDocumentView.menuSlot("p3"), ChatHeaderDocumentView.menuSlot("p4"))
        XCTAssertEqual(ChatHeaderTitleLoomView.avatarElementId(documentKey: ""), "avatar")
        XCTAssertEqual(ChatHeaderTitleLoomView.avatarElementId(documentKey: "title"), "title|avatar")

        let fallback = PanelImageProbe(), source = ChatHeaderPanelContentImages(fallback: fallback)
        let imgSize = CGSize(width: 18, height: 20), image = try makeChatTestImage(imgSize, gray: 0)
        let named = source.named.name("glyph", image: image)
        XCTAssertTrue(source.handles(named) && !source.appliesTransforms(named))
        _ = source.loadImage(named, size: imgSize, scale: 2, options: .init()) { actual, _ in XCTAssertTrue(actual === image) }
        let update: (CGImage?, Bool) -> Void = { _, _ in }
        for name in ["plain", "transformed"] {
            XCTAssertTrue(source.handles(name))
            _ = source.loadImage(name, size: imgSize, scale: 2, update: update)
            _ = source.loadImage(name, size: imgSize, scale: 2, options: .init(), update: update)
        }
        XCTAssertEqual(fallback.requests, ["plain", "plain", "transformed", "transformed+options"])

        let msg = makeChatTestMessage(stableId: 1, id: MessageId(peerId: PeerId(1), namespace: Namespaces.Message.Cloud, id: 1), timestamp: 0, flags: [.Incoming],
                                      text: "Hi 🔥", attributes: [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 3 ..< 5, type: .CustomEmoji(stickerPack: nil, fileId: 42))])])
        let emojis = ChatBotAdContent.emojis(msg)
        XCTAssertEqual(emojis.keys.sorted(), ["42"])
        XCTAssertEqual(emojis["42"]?.fileId, 42)
        XCTAssertEqual(emojis["42"]?.emoji, "🔥")
    }
}

private extension ChatHeaderDocumentView {
    func show(bar: LoomRecord, height: Int, pill: LoomRecord) {
        guard case let .record(look) = look(theme) else { return }
        view.runtime.set("doc", .record(bar.merging(look).merging(["on": .bool(true), "height": .int(height), "duration": .int(0), "curve": .string("easeOut")])))
        placed(pill: pill)
    }
}

private final class PanelImageProbe: LoomImageSource {
    var requests: [String] = []
    func handles(_ name: String) -> Bool { true }
    func appliesTransforms(_ name: String) -> Bool { name == "transformed" }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? { requests.append(name); return nil }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? { requests.append(name + "+options"); return nil }
}

extension ChatHistoryMediaModeTests {
    private func headerPill(w: Int, ax: Int = 0, ay: Int = 0, aw: Int = 0, ah: Int = 0) -> Value {
        .record(["shown": .bool(true), "x": .int(12), "y": .int(12), "w": .int(w), "h": .int(40), "ax": .int(ax), "ay": .int(ay), "aw": .int(aw), "ah": .int(ah)])
    }

    private func makeHeaderTitle(peerId: PeerId? = nil) throws -> (ChatHeaderDocumentView, ChatHeaderTitleLoomView) {
        UITestBootstrap.install()
        let context = try sharedCardAccount()
        let interaction = ChatInteraction(chatLocation: .peer(peerId ?? context.peerId), context: context, mode: .history)
        let host = try XCTUnwrap(ChatScreenLoomHost(context: context, frame: NSMakeRect(0, 0, 480, 60), chatTheme: theme, page: nil))
        let header = ChatHeaderDocumentView(interaction, scene: host.header)
        let title = ChatHeaderLoomPanels.make(ChatHeaderTitleLoomView.self, interaction, document: header, key: "title")
        return (header, title)
    }

    func testHeaderIsDrawnInTheChatSceneAndClaimsItsBubbles() throws {
        UITestBootstrap.install()
        let context = try sharedCardAccount()
        let interaction = ChatInteraction(chatLocation: .peer(PeerId(1)), context: context, mode: .history)
        let host = try XCTUnwrap(ChatScreenLoomHost(context: context, frame: NSMakeRect(0, 0, 420, 170), chatTheme: theme, page: nil))
        let bar = ChatHeaderBubblesView(frame: NSMakeRect(8, 17, 400, 62), chatInteraction: interaction, scene: host.header)
        host.partClaims = { bar.claims($0) }
        let document = bar.headerDocument
        XCTAssertTrue(bar.view === host.view && document.view === host.view && !host.view.subviews.contains { $0 is LoomView })

        host.view.runtime.set("headerArea", [8, 17, 400, 62])
        document.batch {
            document.show(bar: ["pill": headerPill(w: 120)], height: 120, pill: [:])
        }
        let claimed: (CGFloat, CGFloat) -> Bool = { host.claims(NSPoint(x: $0, y: $1)) }
        XCTAssertTrue(claimed(30, 40) && !claimed(200, 40) && !claimed(45, 90))

        let anchor = try XCTUnwrap(document.anchor(for: "glass.pill"))
        XCTAssertTrue(anchor.superview === host.view && document.anchor(for: "glass.pill") === anchor)
        XCTAssertEqual(anchor.frame, host.view.absoluteFrame(try XCTUnwrap(host.view.element(id: "glass.pill"))))
    }

    func testWorkingDotsKeepMovingAfterTheChatLeavesAndReturnsToItsWindow() throws {
        let (header, _) = try makeHeaderTitle(peerId: PeerId(1))
        let window = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: 480, height: 60), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        func dots() -> Int? { header.view.runtime.value(of: "dots")?.asInt }
        func advances() -> Bool {
            let start = dots(), limit = Date(timeIntervalSinceNow: 3)
            while dots() == start, Date() < limit { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
            return dots() != start
        }
        window.contentView?.addSubview(header.view)
        header.setStatusDots(true); XCTAssertTrue(advances())
        header.view.removeFromSuperview(); window.contentView?.addSubview(header.view); XCTAssertTrue(advances())
        header.setStatusDots(false); XCTAssertEqual(dots(), 0)
        header.view.removeFromSuperview(); window.contentView?.addSubview(header.view); XCTAssertFalse(advances())
    }

    func testHeaderTitleAvatarAnchorAndBadgeLayers() throws {
        let (header, title) = try makeHeaderTitle()
        let surface = header.view
        let container = View(frame: NSRect(x: 0, y: 0, width: 480, height: 60))
        container.addSubview(surface)
        let window = NSWindow(contentRect: container.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = container
        defer { window.close() }
        var state = ChatHeaderTitleParts.empty.merging(["title": .string("Mock peer")])
        title.update(state)
        header.show(bar: ["pill": headerPill(w: 300, ax: 4, ay: 4, aw: 32, ah: 32)], height: 60, pill: ["label": .string("Mock peer"), "action": .string("Open photo")])
        surface.updateNow()
        let avatarEl = try XCTUnwrap(surface.element(withId: "title|avatar"))
        XCTAssertTrue(surface.nativeView(for: avatarEl) == nil && !surface.subviews.contains { $0 is LoomInteractionView })
        let anchor = try XCTUnwrap(title.avatarInteractionView as? LoomInteractionView)
        XCTAssertTrue(title.avatarImageInteractionView === anchor && anchor.frame == surface.rect(of: avatarEl) && anchor.frame.size == NSMakeSize(32, 32))
        XCTAssertTrue(anchor.elementSnapshot == nil && (anchor.copy() as? NSView)?.layer?.contents == nil && anchor.accessibilityIsIgnored())
        state["av"] = .record(["mode": .string("none")])
        title.update(state); surface.updateNow()
        XCTAssertTrue(title.avatarInteractionView == nil && anchor.superview == nil)

        let peerID = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(52))
        let peer = TelegramUser(id: peerID, accessHash: nil, firstName: "Status", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [.isVerified], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let (badgeHeader, badgeTitle) = try makeHeaderTitle(peerId: peerID)
        badgeTitle.updateStatus(peer, animated: false)
        let rightSize = try XCTUnwrap(badgeTitle.rightStatusSize)
        var badgeState = ChatHeaderTitleParts.empty.merging(["title": .string("Status"), "av": .record(["mode": .string("none")]), "rightW": .double(rightSize.width), "rightH": .double(rightSize.height)])
        badgeTitle.update(badgeState)
        badgeHeader.show(bar: ["pill": headerPill(w: 300)], height: 60, pill: [:])
        let view = badgeHeader.view, el = try XCTUnwrap(view.element(withId: "title|right"))
        let hosted = try XCTUnwrap(badgeTitle.hostedLayer(el) as? HeaderMediaSlot), first = try XCTUnwrap(hosted.content)
        XCTAssertTrue(hosted.layer.superlayer === (el.renderObject as? CALayer) && first.layer.superlayer === hosted.layer && view.rect(of: el).size == rightSize && view.nativeView(for: el) == nil)
        badgeTitle.updateStatus(nil, animated: false)
        XCTAssertTrue(badgeTitle.rightStatusSize == nil && first.layer.superlayer == nil)
        badgeTitle.updateStatus(peer, animated: false)
        let replacement = try XCTUnwrap(hosted.content)
        XCTAssertTrue(replacement !== first && replacement.layer.superlayer === hosted.layer && hosted.layer.superlayer === (el.renderObject as? CALayer))
        badgeTitle.updateStatus(nil, animated: false); badgeState["rightW"] = .int(0); badgeTitle.update(badgeState); view.updateNow()
        XCTAssertTrue(view.element(withId: "title|right") == nil && hosted.layer.superlayer == nil)
    }
}
