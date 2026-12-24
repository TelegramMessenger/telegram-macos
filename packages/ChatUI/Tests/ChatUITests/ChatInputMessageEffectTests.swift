import AppKit
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import ChatUI
@testable import ChatInputPanel

final class ChatInputMessageEffectTests: XCTestCase {
    func testVoiceOverEffectMenuBadgeFrameFlightAndRequestMatching() throws {
        _ = NSApplication.shared
        let view = LoomView(document: try LoomScreenSource.bundled(id: "chat.screen", bundle: ChatInputPanelBundle.bundle).bundledDocument(),
                            initialState: ["s": ["w": 360, "h": 56], "composerDoc": ["on": true, "w": 360, "h": 56], "messageEffect": "effect:sample", "effectVisible": true],
                            frame: CGRect(x: 0, y: 0, width: 360, height: 56), trust: .app)
        let window = Window(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false; window.contentView = view; defer { window.close() }
        var event: [Value]?; view.onEmit = { if $0 == "effectMenu" { event = $1 } }; view.updateNow()
        let button = try XCTUnwrap(view.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }.first { $0.accessibilityRole() == .button })
        XCTAssertTrue(button.accessibilityPerformPress() && event == ["effect:sample", true])

        let wide = ChatInputView.messageEffectBadgeFrame(composerWidth: 560), narrow = ChatInputView.messageEffectBadgeFrame(composerWidth: 320)
        XCTAssertTrue(wide == CGRect(x: 534, y: 5, width: 16, height: 20) && narrow == CGRect(x: 294, y: 5, width: 16, height: 20) && !wide.contains(CGPoint(x: narrow.midX, y: narrow.midY)) && !narrow.contains(CGPoint(x: wide.midX, y: wide.midY)))

        let flyWin = Window(contentRect: CGRect(x: 0, y: 0, width: 100, height: 100), styleMask: .borderless, backing: .buffered, defer: true)
        let layer = CALayer(); layer.frame = CGRect(x: 0, y: 0, width: 16, height: 16)
        let overlay = LoomParabola.animate(layer, fromPoint: CGPoint(x: 20, y: 20), toPoint: CGPoint(x: 70, y: 50), in: flyWin)
        XCTAssertTrue(overlay.superview === flyWin.contentView); overlay.removeFromSuperview(); XCTAssertNil(overlay.superview)

        let otherWin = NSWindow(contentRect: flyWin.frame, styleMask: .borderless, backing: .buffered, defer: true)
        let loc = ChatLocation.peer(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)))
        let otherChat = ChatLocation.peer(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)))
        let otherThread = ChatLocation.makeSaved(loc.peerId, threadId: 2), gen = UUID(), key = "effect:original"
        let req = ChatInputView.MessageEffectPreviewRequest(generation: gen, badgeKey: key, window: flyWin, chatLocation: loc)
        let cases: [(UUID, String?, NSWindow?, ChatLocation, Bool)] = [
            (gen, key, flyWin, loc, true), (gen, "effect:replacement", flyWin, loc, false), (gen, nil, flyWin, loc, false), (gen, key, nil, loc, false),
            (gen, key, otherWin, loc, false), (gen, key, flyWin, otherChat, false), (gen, key, flyWin, otherThread, false), (UUID(), key, flyWin, loc, false),
        ]
        for (g, k, w, c, expected) in cases { XCTAssertEqual(req.matches(generation: g, badgeKey: k, window: w, chatLocation: c), expected) }
    }

    func testEffectArtworkPassesHitsThrough() throws {
        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 50, height: 50), content = NSView(frame: frame), control = NSButton(frame: frame)
        content.addSubview(control)
        let media = LoomMediaData.register(Data(), id: "test-message-effect"); defer { LoomMediaData.remove(id: "test-message-effect") }
        let artwork = try XCTUnwrap(ChatInputView.makeMessageEffectArtwork(frame: frame, media: media, context: LoomUIContext(theme: .light, localize: { $0 })))
        content.addSubview(artwork); artwork.updateNow()
        XCTAssertTrue(content.hitTest(CGPoint(x: 25, y: 25)) === control && (artwork.accessibilityChildren()?.isEmpty ?? true) && artwork.subviews.isEmpty)
    }
}
