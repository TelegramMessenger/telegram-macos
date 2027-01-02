import Foundation
import InputDataUI
import LoomCore
import LoomSignalBridge
import LoomUI
import TelegramContext
import TelegramCore
import FoundationUtils; import Colors
import XCTest
@testable import ChatUI
@testable import ChatInputPanel

final class ChatInputMessageEffectTests: XCTestCase {
    func testVoiceOverEffectMenuBadgeFrameFlightAndRequestMatching() throws {
        UITestBootstrap.install()
        let view = LoomPlatformView.openPage(document: try LoomScreenSource.bundled(id: "chat.screen", bundle: ChatInputPanelBundle.bundle).bundledDocument(),
                            initialState: ["s": ["w": 360, "h": 56], "composerDoc": ["on": true, "w": 360, "h": 56], "messageEffect": "effect:sample", "effectVisible": true],
                            frame: CGRect(x: 0, y: 0, width: 360, height: 56), trust: .app)
        let window = TestWindow.hosting(view); defer { window.close() }
        var event: [Value]?; view.onEmit = { if $0 == "effectMenu" { event = $1 } }; view.updateNow()
        try view.pressForScreenReader()
        XCTAssertEqual(event, ["effect:sample", true])
        let badge = view.rect(of: try XCTUnwrap(view.element(withId: "chat.input.effect"))), over = CGPoint(x: badge.midX, y: badge.midY)
        let target = try XCTUnwrap(view.interactiveRegion(at: over)).id
        let media = LoomMediaData.register(Data(), id: "test-message-effect"); defer { LoomMediaData.remove(id: "test-message-effect") }
        _ = view.dispatch("playEffect", [.string(media)]); view.updateNow()
        let artwork = try XCTUnwrap(view.element(withId: "chat.input.effect.playback"))
        XCTAssertTrue(view.rect(of: artwork).contains(over) && view.interactiveRegion(at: over)?.id == target)

        let wide = ChatInputView.messageEffectBadgeFrame(composerWidth: 560), narrow = ChatInputView.messageEffectBadgeFrame(composerWidth: 320)
        XCTAssertTrue(wide == CGRect(x: 534, y: 5, width: 16, height: 20) && narrow == CGRect(x: 294, y: 5, width: 16, height: 20) && !wide.contains(CGPoint(x: narrow.midX, y: narrow.midY)) && !narrow.contains(CGPoint(x: wide.midX, y: wide.midY)))

        let flyWin = UITestBootstrap.window(size: CGSize(width: 100, height: 100)); defer { flyWin.close() }
        let layer = SimpleLayer(); layer.frame = CGRect(x: 0, y: 0, width: 16, height: 16)
        let overlay = LoomParabola.animate(layer, fromPoint: CGPoint(x: 20, y: 20), toPoint: CGPoint(x: 70, y: 50), in: flyWin)
        XCTAssertTrue(overlay.superview === flyWin.contentView); overlay.removeFromSuperview(); XCTAssertNil(overlay.superview)

        let otherWin = UITestBootstrap.window(size: flyWin.frame.size); defer { otherWin.close() }
        let loc = ChatLocation.peer(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)))
        let otherChat = ChatLocation.peer(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)))
        let otherThread = ChatLocation.makeSaved(loc.peerId, threadId: 2), gen = UUID(), key = "effect:original"
        let req = ChatInputView.MessageEffectPreviewRequest(generation: gen, badgeKey: key, window: flyWin, chatLocation: loc)
        let cases: [(UUID, String?, TestWindow?, ChatLocation, Bool)] = [
            (gen, key, flyWin, loc, true), (gen, "effect:replacement", flyWin, loc, false), (gen, nil, flyWin, loc, false), (gen, key, nil, loc, false),
            (gen, key, otherWin, loc, false), (gen, key, flyWin, otherChat, false), (gen, key, flyWin, otherThread, false), (UUID(), key, flyWin, loc, false),
        ]
        for (g, k, w, c, expected) in cases { XCTAssertEqual(req.matches(generation: g, badgeKey: k, window: w, chatLocation: c), expected) }
    }
}
