#if canImport(AppKit)
import AppKit
#endif
import XCTest
import ChatCore
import ColorPalette
import Foundation
import InlineStickerLayer
import InputDataUI
import InputView
import LoomCompiler
import LoomCore
import FoundationUtils; import Colors
import LoomSignalBridge
import LoomTelegram
import LoomUI
import TelegramCore
import TelegramTheme
@testable import ChatHeaderPanels
@testable import ChatUI

final class ChatHeaderDocumentLayoutTests: XCTestCase {
    func testRoutingMotionPanelsImagesAndBotAdContent() throws {
        let names = ["p12|select.3", "bar|avatar", "cluster|menu"]
        XCTAssertEqual(names.compactMap { ChatHeaderDocumentLayout.route($0).map { [$0.key, $0.id] } }, names.map { $0.split(separator: "|").map(String.init) })
        XCTAssertNil(ChatHeaderDocumentLayout.route("dismiss"))

        XCTAssertTrue(ChatHeaderLoomPanels.loomClass(.restartTopic) == ChatRestartTopicLoomView.self)
        XCTAssertNil(ChatHeaderLoomPanels.loomClass(.none))
        XCTAssertEqual(ChatHeaderTitleLoomView.avatarElementId(documentKey: ""), "avatar")
        XCTAssertEqual(ChatHeaderTitleLoomView.avatarElementId(documentKey: "title"), "title|avatar")

        let fallback = PanelImageProbe(), source = ChatHeaderPanelContentImages(fallback: fallback)
        let imgSize = CGSize(width: 18, height: 20), image = try makeChatTestImage(imgSize, gray: 0)
        let named = source.named.name("glyph", image: image)
        XCTAssertTrue(source.handles(named) && !source.appliesTransforms(named))
        _ = source.loadImage(named, size: imgSize, scale: 2, options: .init()) { actual, _ in XCTAssertTrue(actual === image) }
        let update: (LoomPixelImage?, Bool) -> Void = { _, _ in }
        for name in ["plain", "transformed"] {
            XCTAssertTrue(source.handles(name))
            _ = source.loadImage(name, size: imgSize, scale: 2, update: update)
            _ = source.loadImage(name, size: imgSize, scale: 2, options: .init(), update: update)
        }
        XCTAssertEqual(fallback.requests, ["plain", "plain", "transformed", "transformed+options"])

        let msg = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: EnginePeer.Id(1), namespace: Namespaces.Message.Cloud, id: 1), timestamp: 0, flags: [.Incoming],
                                      text: "Hi 🔥", attributes: [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 3 ..< 5, type: .CustomEmoji(stickerPack: nil, fileId: 42))])])
        let emojis = ChatBotAdContent.emojis(EngineMessage(msg))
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
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? { requests.append(name); return nil }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? { requests.append(name + "+options"); return nil }
}

extension ChatHistoryMediaModeTests {
    private func headerPill(w: Int, ax: Int = 0, ay: Int = 0, aw: Int = 0, ah: Int = 0) -> Value {
        .record(["shown": .bool(true), "x": .int(12), "y": .int(12), "w": .int(w), "h": .int(40), "ax": .int(ax), "ay": .int(ay), "aw": .int(aw), "ah": .int(ah)])
    }

    private func makeHeaderTitle(peerId: EnginePeer.Id? = nil) throws -> (ChatHeaderDocumentView, ChatHeaderTitleLoomView) {
        UITestBootstrap.install()
        let context = try sharedCardAccount()
        let interaction = ChatInteraction(chatLocation: .peer(peerId ?? context.peerId), context: context, mode: .history)
        let host = try XCTUnwrap(ChatScreenLoomHost(context: context, frame: NSMakeRect(0, 0, 480, 60), chatTheme: theme, page: nil))
        let header = ChatHeaderDocumentView(interaction, scene: host.header)
        let title = ChatHeaderLoomPanels.make(ChatHeaderTitleLoomView.self, interaction, document: header, key: "title")
        return (header, title)
    }

    func testTheShareStripSendsTheNumberOnlyFromItsLabel() throws {
        UITestBootstrap.install()
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/ChatUI/Loom/chat.header.actions.loomb")
        let document = try Document(data: LoomScreenBuild.binary(at: source, profile: .telegram), limits: .bundled)
        let icon: Value = .record(["width": .int(24), "height": .int(24), "scale": .int(2)])
        for width: CGFloat in [270, 380, 900] {
            let panel: Value = .record(["kind": .string("share"), "panelHeight": .int(36), "dismissIcon": icon])
            let view = LoomView(document: document, context: LoomUIContext(theme: .light, localize: { $0 }), initialState: ["width": .double(Double(width)), "panel": panel], frame: CGRect(x: 0, y: 0, width: width, height: 36), trust: .app)
            var events: [String] = []
            view.onEmit = { name, _ in events.append(name) }
            let window = TestWindow.hosting(view); defer { window.close() }
            view.layoutSubtreeIfNeeded()
            func click(_ x: CGFloat, _ y: CGFloat) -> [String] {
                events = []
                window.click(view, at: CGPoint(x: x, y: y))
                return events
            }
            for y: CGFloat in [1, 18, 35] {
                for x in [-60, 0, 60] as [CGFloat] { XCTAssertEqual(click(width / 2 + x, y), ["shareContact"], "\(width) \(x) \(y)") }
                for x in [2, 24, width / 2 - 100] { XCTAssertEqual(click(x, y), [], "\(width) \(x) \(y)") }
                for x in [width - 40, width - 22, width - 2] { XCTAssertEqual(click(x, y), ["dismiss"], "\(width) \(x) \(y)") }
            }
        }
    }

    func testHeaderIsDrawnInTheChatSceneAndClaimsItsBubbles() throws {
        UITestBootstrap.install()
        let context = try sharedCardAccount()
        let interaction = ChatInteraction(chatLocation: .peer(EnginePeer.Id(1)), context: context, mode: .history)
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
    }

    func testWorkingDotsKeepMovingAfterTheChatLeavesAndReturnsToItsWindow() throws {
        let (header, _) = try makeHeaderTitle(peerId: EnginePeer.Id(1))
        let window = UITestBootstrap.window(size: CGSize(width: 480, height: 60), deferred: false)
        defer { window.close() }
        func dots() -> Int? { header.view.runtime.value(of: "dots")?.asInt }
        func advances() -> Bool {
            let start = dots(), limit = Date(timeIntervalSinceNow: 3)
            while dots() == start, Date() < limit { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)); window.showChanges() }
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
        let probe: PanelImageProbe? = PanelImageProbe(), name = ChatHeaderTitlePartsImages.prefix + "x", sources = [probe, nil].map { ChatHeaderSceneSources(scene: ChatHeaderClusterImages(), fallback: $0) }
        sources.forEach { $0.document = header }; XCTAssertTrue(sources[0].route(name)?.source === probe && sources[1].route(name)?.source === title.images)
        let surface = header.view
        let container = LoomHostView(frame: NSRect(x: 0, y: 0, width: 480, height: 60))
        container.addSubview(surface)
        let window = UITestBootstrap.window(size: container.frame.size, deferred: false)
        window.show(container)
        defer { window.close() }
        var state = ChatHeaderTitleParts.empty.merging(["title": .string("Mock peer")])
        title.update(state)
        header.show(bar: ["pill": headerPill(w: 300, ax: 4, ay: 4, aw: 32, ah: 32)], height: 60, pill: ["label": .string("Mock peer"), "action": .string("Open photo")])
        surface.updateNow()
        let avatarEl = try XCTUnwrap(surface.element(withId: "title|avatar"))
        XCTAssertTrue(surface.nativeView(for: avatarEl) == nil && !surface.subviews.contains { $0 is LoomInteractionView })
        let anchor = try XCTUnwrap(title.avatarInteractionView as? LoomInteractionView)
        XCTAssertTrue(title.avatarImageInteractionView === anchor && anchor.frame == surface.rect(of: avatarEl) && anchor.frame.size == NSMakeSize(32, 32))
        XCTAssertNil(anchor.elementSnapshot)
        #if canImport(AppKit)
        XCTAssertTrue((anchor.copy() as? LoomPlatformView)?.layer?.contents == nil && anchor.accessibilityIsIgnored())
        #endif
        state["av"] = .record(["mode": .string("none")])
        title.update(state); surface.updateNow()
        XCTAssertTrue(title.avatarInteractionView == nil && anchor.superview == nil)

        let peerID = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(52))
        let peer = TelegramUser(id: peerID, accessHash: nil, firstName: "Status", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [.isVerified], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let (badgeHeader, badgeTitle) = try makeHeaderTitle(peerId: peerID)
        badgeTitle.updateStatus(.user(peer), animated: false)
        let rightSize = try XCTUnwrap(badgeTitle.rightStatusSize)
        var badgeState = ChatHeaderTitleParts.empty.merging(["title": .string("Status"), "av": .record(["mode": .string("none")]), "rightW": .double(rightSize.width), "rightH": .double(rightSize.height)])
        badgeTitle.update(badgeState)
        badgeHeader.show(bar: ["pill": headerPill(w: 300)], height: 60, pill: [:])
        let view = badgeHeader.view, el = try XCTUnwrap(view.element(withId: "title|right"))
        let hosted = try XCTUnwrap(badgeTitle.hostedLayer(el) as? HeaderMediaSlot), first = try XCTUnwrap(hosted.content)
        func isMounted() -> Bool {
            #if canImport(AppKit)
            return view.attachmentLayer(id: "title|right").map { hosted.layer.superlayer?.superlayer === $0 } == true
            #else
            return hosted.layer.superlayer != nil
            #endif
        }
        XCTAssertTrue(isMounted() && first.layer.superlayer === hosted.layer && view.rect(of: el).size == rightSize && view.nativeView(for: el) == nil)
        badgeTitle.updateStatus(nil, animated: false)
        XCTAssertTrue(badgeTitle.rightStatusSize == nil && first.layer.superlayer == nil)
        badgeTitle.updateStatus(.user(peer), animated: false)
        let replacement = try XCTUnwrap(hosted.content)
        XCTAssertTrue(replacement !== first && replacement.layer.superlayer === hosted.layer && isMounted())
        badgeTitle.updateStatus(nil, animated: false); badgeState["rightW"] = .int(0); badgeTitle.update(badgeState); view.updateNow()
        XCTAssertTrue(view.element(withId: "title|right") == nil && hosted.layer.superlayer == nil)
    }
}
