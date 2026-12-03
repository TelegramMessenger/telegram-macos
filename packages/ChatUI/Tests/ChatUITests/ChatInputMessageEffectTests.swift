import AppKit
import Postbox
import TelegramContext
import TelegramCore
import TelegramMedia
import TGUIKit
import XCTest
@testable import ChatUI

final class ChatInputMessageEffectTests: XCTestCase {
    func testEffectBadgeTracksTheTrailingEdgeDuringResize() {
        let size = CGSize(width: 16, height: 20)
        let wide = InputMessageEffectView.badgeFrame(size: size, composerWidth: 560)
        let narrow = InputMessageEffectView.badgeFrame(size: size, composerWidth: 320)
        XCTAssertEqual(wide, CGRect(x: 534, y: 5, width: 16, height: 20))
        XCTAssertEqual(narrow, CGRect(x: 294, y: 5, width: 16, height: 20))
        XCTAssertFalse(wide.contains(CGPoint(x: narrow.midX, y: narrow.midY)))
        XCTAssertFalse(narrow.contains(CGPoint(x: wide.midX, y: wide.midY)))
    }

    func testEffectArtworkPassesHitsThroughAndRemovesItselfAfterDecodeFailure() {
        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 50, height: 50)
        let content = NSView(frame: frame)
        let control = NSButton(frame: frame)
        content.addSubview(control)
        let artwork = ChatInputView.MessageEffectArtworkView(frame: frame)
        content.addSubview(artwork)
        XCTAssertTrue(content.hitTest(CGPoint(x: 25, y: 25)) === control)

        let failed = expectation(description: "Failed artwork removed")
        let animation = LottieAnimation(
            compressed: Data(), key: .init(key: .bundle("test-invalid-message-effect"), size: frame.size, backingScale: 1),
            cachePurpose: .none, playPolicy: .onceEnd
        )
        artwork.play(animation) {
            XCTAssertEqual(artwork.currentState, .failed)
            XCTAssertNil(artwork.superview)
            failed.fulfill()
        }
        wait(for: [failed], timeout: 5)
    }

    func testBadgeFlightCanBeRemovedFromItsOriginalWindow() throws {
        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let window = Window(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let content = try XCTUnwrap(window.contentView)
        let layer = CALayer()
        layer.frame = CGRect(x: 0, y: 0, width: 16, height: 16)
        let overlay = parabollicReactionAnimation(layer, fromPoint: CGPoint(x: 20, y: 20),
                                                  toPoint: CGPoint(x: 70, y: 50), window: window)
        XCTAssertTrue(overlay.superview === content)
        overlay.removeFromSuperview()
        XCTAssertNil(overlay.superview)
    }

    func testEffectArtworkRequiresTheCurrentBadgeWindowAndChat() {
        typealias Request = ChatInputView.MessageEffectPreviewRequest
        _ = NSApplication.shared
        let original = NSView()
        let replacement = NSView()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 100, height: 100), styleMask: .borderless, backing: .buffered, defer: true)
        let location = ChatLocation.peer(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)))
        let otherChat = ChatLocation.peer(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)))
        let otherThread = ChatLocation.makeSaved(location.peerId, threadId: 2)
        let generation = UUID()
        let request = Request(generation: generation, badge: original, window: window, chatLocation: location)

        XCTAssertTrue(request.matches(generation: generation, badge: original, window: window, chatLocation: location))
        XCTAssertFalse(request.matches(generation: generation, badge: replacement, window: window, chatLocation: location))
        XCTAssertFalse(request.matches(generation: generation, badge: nil, window: window, chatLocation: location))
        XCTAssertFalse(request.matches(generation: generation, badge: original, window: nil, chatLocation: location))
        XCTAssertFalse(request.matches(generation: generation, badge: original, window: window, chatLocation: otherChat))
        XCTAssertFalse(request.matches(generation: generation, badge: original, window: window, chatLocation: otherThread))
        XCTAssertFalse(request.matches(generation: UUID(), badge: original, window: window, chatLocation: location))
    }
}
