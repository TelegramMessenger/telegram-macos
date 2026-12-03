import AppKit
import XCTest
import TGUIKit
import InputDataUI
import Localization
import LoomCore
import LoomUI
@testable import CallVideoLayer
@testable import PrivateCallScreen

final class PeerCallLoomBackgroundTests: XCTestCase {
    static let behaviors = [
        "1. Without the Metal CallBackgroundLayer (non-arm64) legacy draws AnimatedGradientBackgroundView with colorSets_fallback[stateIndex] at phase 0, full window, recoloured without animation on every state; the Loom port draws the same four colours as the wallpaper gradient at the window size",
        "2. A state index outside the four sets clamps to the nearest set",
        "3. A window resize re-lays the gradient out at the new size",
        "4. The background never takes clicks, so the window still drags by its background",
        "5. With the Metal CallBackgroundLayer (arm64) the document hosts it as a full-window layer under the avatar and the videos",
    ]

    private let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: _NSLocalizedString) }

    override class func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func gradientHost(stateIndex: Int, size: NSSize) throws -> PeerCallSurfaceHost {
        let host = try XCTUnwrap(PeerCallSurfaceHost(environment: environment))
        host.frame = NSRect(origin: .zero, size: size)
        let external = makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: ""))
        let state = makeState(external, peer: makeUser(firstName: "Alice"))
        let loomView = try XCTUnwrap(host.loomView)
        host.library.chrome.update(state, arguments: Arguments(toggleSecretKey: {}, openSettings: {}, addMembers: {}), size: size, hideOutside: false, largeVideo: false, keyAnimationDuration: 0, appearance: PeerCallSurfaceAppearance(metal: false, stateIndex: stateIndex, avatar: ""), loomView: loomView)
        loomView.updateNow()
        return host
    }

    func testAppearanceUsesTheLegacyColourSets() {
        for index in 0..<colorSets_fallback.count {
            let appearance = PeerCallSurfaceAppearance(metal: false, stateIndex: index, avatar: "")
            XCTAssertEqual(appearance.colors.map(\.hexString), colorSets_fallback[index].map(\.hexString), Self.behaviors[0])
        }
        XCTAssertEqual(PeerCallSurfaceAppearance(metal: false, stateIndex: 7, avatar: "").colors.map(\.hexString), colorSets_fallback[3].map(\.hexString), Self.behaviors[1])
        XCTAssertEqual(PeerCallSurfaceAppearance(metal: false, stateIndex: -1, avatar: "").colors.map(\.hexString), colorSets_fallback[0].map(\.hexString))
    }

    func testGradientFillsTheWindowAndFollowsResizes() throws {
        let host = try gradientHost(stateIndex: 2, size: NSSize(width: 720, height: 560))
        let loomView = try XCTUnwrap(host.loomView)
        let background = try XCTUnwrap(loomView.element(withId: "callBackground"))
        XCTAssertNotEqual(background.kind, .media)
        XCTAssertEqual(loomView.rect(of: background), NSRect(x: 0, y: 0, width: 720, height: 560), Self.behaviors[0])
        guard case let .record(data)? = loomView.runtime.value(of: "data") else { return XCTFail(Self.behaviors[0]) }
        XCTAssertEqual(data["backgroundColors"], .list(colorSets_fallback[2].map { .string($0.hexString) }), Self.behaviors[0])
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 640)
        let external = makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: ""))
        host.library.chrome.update(makeState(external, peer: makeUser(firstName: "Alice")), arguments: Arguments(toggleSecretKey: {}, openSettings: {}, addMembers: {}), size: host.frame.size, hideOutside: false, largeVideo: false, keyAnimationDuration: 0, appearance: PeerCallSurfaceAppearance(metal: false, stateIndex: 2, avatar: ""), loomView: loomView)
        loomView.updateNow()
        XCTAssertEqual(loomView.rect(of: try XCTUnwrap(loomView.element(withId: "callBackground"))), NSRect(x: 0, y: 0, width: 900, height: 640), Self.behaviors[2])
        XCTAssertNil(host.hitTest(NSPoint(x: 100, y: 100)), Self.behaviors[3])
    }

    func testMetalBackgroundIsAHostedFullWindowLayer() throws {
        guard PeerCallBackdropMedia.isAvailable else { return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 560), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = PeerCallScreenView(frame: NSRect(x: 0, y: 0, width: 720, height: 560))
        window.contentView = view
        let arguments = Arguments(toggleSecretKey: {}, openSettings: {}, addMembers: {})
        let environment = self.environment
        arguments.loomEnvironment = { environment }
        let external = makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: ""))
        view.updateState(makeState(external, peer: makeUser(firstName: "Alice")), videoViewState: PeerCallVideoViewState(), arguments: arguments, transition: .immediate)
        view.updateLayout(size: view.frame.size, transition: .immediate)
        let loomView = try XCTUnwrap(view.loomSurface?.loomView)
        loomView.updateNow()
        let background = try XCTUnwrap(loomView.element(withId: "callBackground"), Self.behaviors[4])
        XCTAssertEqual(background.kind, .media, Self.behaviors[4])
        XCTAssertEqual(loomView.rect(of: background), NSRect(x: 0, y: 0, width: 720, height: 560), Self.behaviors[4])
        XCTAssertTrue(loomView.subviews.filter { !String(describing: type(of: $0)).contains("Raised") }.isEmpty, Self.behaviors[4])
        let layer = try XCTUnwrap(background.renderObject as? CALayer)
        XCTAssertTrue(layer.sublayers?.contains { $0 is CallBackgroundLayer } == true, Self.behaviors[4])
    }
}
