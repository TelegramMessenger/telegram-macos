import AppKit
import XCTest
import TGUIKit
import InputDataUI
import Localization
import LoomCore
import LoomUI
@testable import PrivateCallScreen

final class PeerCallMicrophoneSlideTests: XCTestCase {
    static let behaviors = [
        "1. A new microphone tooltip starts collapsed to the microphone, centred: shifted right by (width - (microphone width + 10)) / 2, and slides to its place while its mask opens, both on the TGUIKit spring (mass 3, stiffness 1000, damping 500) over 0.5 s",
        "2. The slide is the document's offset under that spring on tooltipMotion_<id>; Swift adds no position animation of its own to the tooltip",
        "3. Once revealed, later updates neither shift nor animate the tooltip",
    ]

    private let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: _NSLocalizedString) }
    private var windows: [NSWindow] = []

    override class func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    func testRevealSlidesOnTheDocumentSpring() throws {
        let host = try XCTUnwrap(PeerCallSurfaceHost(environment: environment))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 560), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        windows.append(window)
        window.contentView = host
        host.frame = NSRect(x: 0, y: 0, width: 720, height: 560)
        let arguments = Arguments(toggleSecretKey: {}, openSettings: {}, addMembers: {})
        let loomView = try XCTUnwrap(host.loomView)

        let speaking = makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: ""))
        host.update(peerCallState(makeState(speaking, peer: makeUser(firstName: "Alice")), applying: speaking, actions: []), arguments: arguments, hideOutside: false, largeVideo: false, keyAnimationDuration: 0)
        loomView.updateNow()
        XCTAssertNil(loomView.element(withId: "tooltip_0"))

        let muted = makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: ""), isMuted: true)
        host.update(peerCallState(makeState(muted, peer: makeUser(firstName: "Alice")), applying: muted, actions: []), arguments: arguments, hideOutside: false, largeVideo: false, keyAnimationDuration: 0.2)
        let motion = try XCTUnwrap(loomView.element(withId: "tooltipMotion_0"), Self.behaviors[0])
        XCTAssertEqual(motion.style.offsetX, 0, Self.behaviors[0])
        XCTAssertEqual(motion.style.animation, 0.5, accuracy: 0.0001, Self.behaviors[0])
        XCTAssertEqual(motion.style.animationCurve?.kind, .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5), Self.behaviors[0])
        let outer = try XCTUnwrap(loomView.element(withId: "tooltip_0")?.renderObject as? CALayer)
        XCTAssertNil(outer.animation(forKey: "position"), Self.behaviors[1])

        host.update(peerCallState(makeState(muted, peer: makeUser(firstName: "Alice")), applying: muted, actions: []), arguments: arguments, hideOutside: true, largeVideo: false, keyAnimationDuration: 0.2)
        loomView.updateNow()
        let settled = try XCTUnwrap(loomView.element(withId: "tooltipMotion_0"))
        XCTAssertEqual(settled.style.offsetX, 0, Self.behaviors[2])
        XCTAssertEqual(settled.style.animation, 0, Self.behaviors[2])
    }

    func testLoomLibraryDoesNotAddSwiftPositionAnimation() throws {
        let loomSource = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/PeerCallChromeLoomLibrary.swift").standardized, encoding: .utf8)
        XCTAssertFalse(loomSource.contains("animatePosition("), Self.behaviors[1])
    }
}
