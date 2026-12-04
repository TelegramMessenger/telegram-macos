import AppKit
import XCTest
import TelegramCore
import Postbox
import TGUIKit
import InputDataUI
import Localization
import LoomCore
import LoomUI
@testable import CallVideoLayer
@testable import PrivateCallScreen

final class PeerCallLoomAvatarTests: XCTestCase {
    static let behaviors = [
        "1. With a call avatar source, the call document draws the call peer's image in a 120 pt frame centred on the window, in the avatar group (200x200, centred on that frame), under the videos, while keeping the Metal blob under it as a hosted layer on arm64",
        "2. Without a call avatar source, the call document still draws the avatar group without a callAvatar image element",
        "3. A large video removes the avatar group, and its end brings it back",
        "4. A new call peer asks the source for the new peer's image",
        "5. The avatar passes clicks through (window drag)",
        "6. Without the Metal blob (non-arm64) the document draws the VoiceBlob port: 200x200, colour colorSets_fallback[stateIndex][0], animating with the window, level clamped to 0...1",
        "7. The avatar group appears with the status transition and slides 28 pt up on an animated insertion, and leaves with a shrink",
        "8. The Metal blob leaves the hierarchy with the avatar group while a large video is shown, so its display link stops, and comes back with the group",
    ]

    private let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: _NSLocalizedString) }

    override class func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private final class Source: PeerCallAvatarImages {
        var peers: [PeerId] = []
        var loads: [(name: String, size: CGSize)] = []
        var onLoad: ((String) -> Void)?

        func update(_ peer: Peer) {
            peers.append(peer.id)
        }

        func imageName(_ peerId: PeerId) -> String {
            "testCallAvatar:\(peerId.toInt64())"
        }

        func handles(_ name: String) -> Bool {
            name.hasPrefix("testCallAvatar:")
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            loads.append((name, size))
            update(generateImage(size, scale: scale, rotatedContext: { size, context in
                context.clear(CGRect(origin: .zero, size: size))
                context.setFillColor(NSColor.red.cgColor)
                context.fillEllipse(in: CGRect(origin: .zero, size: size))
            }), false)
            onLoad?(name)
            return nil
        }
    }

    private final class Harness {
        let view = PeerCallScreenView(frame: NSMakeRect(0, 0, 720, 560))
        let window = NSWindow(contentRect: NSMakeRect(0, 0, 720, 560), styleMask: [.titled], backing: .buffered, defer: true)
        let arguments: Arguments

        init(source: Source?, environment: LoomUIEnvironment) {
            arguments = Arguments(toggleSecretKey: {}, openSettings: {}, addMembers: {})
            arguments.loomEnvironment = { environment }
            arguments.loomCallAvatar = source
            window.isReleasedWhenClosed = false
            window.contentView = view
        }

        deinit {
            window.close()
        }

        func update(peer: EnginePeer, largeVideo: Bool = false, transition: ContainedViewLayoutTransition = .immediate) {
            let external = makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: ""), videoState: .inactive(true))
            let actions = peerCallActionSpecs(external).map { spec in
                makeAction(type: spec.type, text: spec.type.title, resource: spec.type.resource, active: spec.active, enabled: spec.enabled, interactive: spec.interactive, attract: spec.attract, action: {})
            }
            let state = peerCallState(makeState(external, peer: peer, accountPeer: makeUser(id: 2, firstName: "Me")), applying: external, actions: actions)
            var video = PeerCallVideoViewState()
            if largeVideo {
                let incoming = CallVideoView(frame: .zero)
                incoming.videoMetrics = .init(resolution: CGSize(width: 720, height: 560), rotationAngle: 0, followsDeviceOrientation: false, sourceId: 0)
                video.incomingView = incoming
            }
            view.updateState(state, videoViewState: video, arguments: arguments, transition: transition)
            view.updateLayout(size: view.frame.size, transition: transition)
            loomView?.updateNow()
        }

        var surface: PeerCallSurfaceHost? {
            view.subviews.compactMap { $0 as? PeerCallSurfaceHost }.first
        }

        var loomView: LoomView? {
            surface?.loomView
        }
    }

    private func expectedAvatarFrame(_ size: NSSize) -> NSRect {
        NSRect(x: (size.width - 120) / 2, y: floorToScreenPixels(size.height / 3) - 78, width: 120, height: 120)
    }

    private func waitForLoad(_ source: Source, name: String) {
        if source.loads.contains(where: { $0.name == name }) { return }
        let loaded = expectation(description: name)
        source.onLoad = { if $0 == name { loaded.fulfill() } }
        wait(for: [loaded], timeout: 5)
        source.onLoad = nil
    }

    func testAvatarDrawsAtTheExpectedFrameUnderTheVideos() throws {
        let source = Source()
        let harness = Harness(source: source, environment: environment)
        let peer = makeUser(id: 305, firstName: "Alice")
        harness.update(peer: peer)
        let loomView = try XCTUnwrap(harness.loomView, Self.behaviors[0])
        let avatar = try XCTUnwrap(loomView.element(withId: "callAvatar"))
        XCTAssertEqual(avatar.style.image, source.imageName(peer.id))
        XCTAssertEqual(loomView.rect(of: avatar), expectedAvatarFrame(harness.view.frame.size))
        let group = try XCTUnwrap(loomView.element(withId: "callAvatarGroup"))
        XCTAssertEqual(loomView.rect(of: group), expectedAvatarFrame(harness.view.frame.size).insetBy(dx: -40, dy: -40))
        XCTAssertEqual(source.peers.last, peer.id)
        waitForLoad(source, name: source.imageName(peer.id))
        XCTAssertEqual(source.loads.last?.size, CGSize(width: 120, height: 120))
        let blob = try XCTUnwrap(loomView.element(withId: "callAvatarBlob"))
        if PeerCallBackdropMedia.isAvailable {
            XCTAssertEqual(blob.kind, .media)
            XCTAssertEqual(loomView.rect(of: blob), expectedAvatarFrame(harness.view.frame.size))
        }
        var order: [String] = []
        func visit(_ element: Element) {
            order.append(element.style.id)
            element.children.forEach(visit)
        }
        visit(loomView.runtime.root)
        let background = try XCTUnwrap(order.firstIndex(of: "callBackground"))
        let groupIndex = try XCTUnwrap(order.firstIndex(of: "callAvatarGroup"))
        let chrome = try XCTUnwrap(order.firstIndex(of: "callChrome"))
        let blobIndex = try XCTUnwrap(order.firstIndex(of: "callAvatarBlob"))
        let avatarIndex = try XCTUnwrap(order.firstIndex(of: "callAvatar"))
        XCTAssertLessThan(groupIndex, blobIndex, Self.behaviors[0])
        XCTAssertLessThan(blobIndex, avatarIndex, Self.behaviors[0])
        XCTAssertLessThan(background, groupIndex, Self.behaviors[0])
        XCTAssertLessThan(groupIndex, chrome, Self.behaviors[0])
    }

    func testBlobLeavesTheHierarchyWithTheAvatarGroup() throws {
        guard PeerCallBackdropMedia.isAvailable else { return }
        let harness = Harness(source: Source(), environment: environment)
        let peer = makeUser(id: 305, firstName: "Alice")
        harness.update(peer: peer)
        let surface = try XCTUnwrap(harness.surface)
        XCTAssertTrue(surface.library.hasNativeBlob, Self.behaviors[7])
        harness.update(peer: peer, largeVideo: true)
        XCTAssertNil(harness.loomView?.element(withId: "callAvatarGroup"))
        XCTAssertFalse(surface.library.hasNativeBlob, Self.behaviors[7])
        XCTAssertFalse(surface.library.nativeBlobInHierarchy, Self.behaviors[7])
        harness.update(peer: peer)
        XCTAssertTrue(surface.library.hasNativeBlob, Self.behaviors[7])
        XCTAssertTrue(surface.library.nativeBlobInHierarchy, Self.behaviors[7])
    }

    func testAvatarGroupWithoutSource() throws {
        let harness = Harness(source: nil, environment: environment)
        harness.update(peer: makeUser(id: 305, firstName: "Alice"))
        let loomView = try XCTUnwrap(harness.loomView, Self.behaviors[1])
        XCTAssertNotNil(loomView.element(withId: "callAvatarGroup"))
        XCTAssertNil(loomView.element(withId: "callAvatar"))
    }

    func testLargeVideoRemovesAndRestoresTheAvatar() throws {
        let source = Source()
        let harness = Harness(source: source, environment: environment)
        let peer = makeUser(id: 305, firstName: "Alice")
        harness.update(peer: peer)
        XCTAssertNotNil(harness.loomView?.element(withId: "callAvatarGroup"))
        harness.update(peer: peer, largeVideo: true)
        XCTAssertNil(harness.loomView?.element(withId: "callAvatarGroup"), Self.behaviors[2])
        harness.update(peer: peer)
        XCTAssertEqual(harness.loomView?.element(withId: "callAvatar")?.style.image, source.imageName(peer.id))
    }

    func testAnimatedInsertionSlidesTheGroupUp() throws {
        let source = Source()
        let harness = Harness(source: source, environment: environment)
        let peer = makeUser(id: 305, firstName: "Alice")
        harness.update(peer: peer)
        harness.update(peer: peer, largeVideo: true, transition: .animated(duration: 0.2, curve: .spring))
        let animated = ContainedViewLayoutTransition.animated(duration: 0.2, curve: .spring)
        harness.update(peer: peer, transition: animated)
        let group = try XCTUnwrap(harness.loomView?.element(withId: "callAvatarGroup"), Self.behaviors[6])
        XCTAssertEqual(group.style.transition, "softGrow@0.01/0.2|shrink@0.01", Self.behaviors[6])
        XCTAssertEqual(harness.loomView?.runtime.value(of: "data").flatMap { value -> Bool? in
            guard case let .record(record) = value else { return nil }
            return record["insertingAvatar"]?.isTruthy
        }, false, Self.behaviors[6])
        let layer = try XCTUnwrap(group.renderObject as? CALayer)
        XCTAssertNotNil(layer.animation(forKey: "appear"), Self.behaviors[6])
        let slide = try XCTUnwrap((layer.animationKeys() ?? []).compactMap { layer.animation(forKey: $0) as? CASpringAnimation }.first { $0.keyPath == "position" }, Self.behaviors[6])
        XCTAssertEqual(abs(((slide.fromValue as? NSValue)?.pointValue.y ?? 0) - layer.position.y), 28, accuracy: 0.001, Self.behaviors[6])
    }

    func testNewPeerLoadsItsAvatar() throws {
        let source = Source()
        let harness = Harness(source: source, environment: environment)
        harness.update(peer: makeUser(id: 305, firstName: "Alice"))
        let bob = makeUser(id: 306, firstName: "Bob")
        harness.update(peer: bob)
        XCTAssertEqual(harness.loomView?.element(withId: "callAvatar")?.style.image, source.imageName(bob.id), Self.behaviors[3])
        XCTAssertEqual(source.peers.last, bob.id)
        waitForLoad(source, name: source.imageName(bob.id))
    }

    func testAvatarPassesClicksThrough() throws {
        let harness = Harness(source: Source(), environment: environment)
        harness.update(peer: makeUser(id: 305, firstName: "Alice"))
        let surface = try XCTUnwrap(harness.surface)
        XCTAssertNil(surface.hitTest(NSPoint(x: 360, y: 150)), Self.behaviors[4])
    }

    func testDrawnBlobForTheFallbackPath() throws {
        let surface = try XCTUnwrap(PeerCallSurfaceHost(environment: environment, callAvatar: Source()))
        surface.frame = NSRect(x: 0, y: 0, width: 720, height: 560)
        let loomView = try XCTUnwrap(surface.loomView)
        let external = makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: ""))
        let state = makeState(external, peer: makeUser(id: 305, firstName: "Alice"))
        let arguments = Arguments(toggleSecretKey: {}, openSettings: {}, addMembers: {})
        surface.library.chrome.update(state, arguments: arguments, size: surface.frame.size, hideOutside: false, largeVideo: false, keyAnimationDuration: 0, appearance: PeerCallSurfaceAppearance(metal: false, stateIndex: 2, avatar: "testCallAvatar:305"), loomView: loomView)
        surface.setAnimationsActive(true)
        loomView.updateNow()
        let blob = try XCTUnwrap(loomView.element(withId: "callAvatarBlob"), Self.behaviors[5])
        XCTAssertNotEqual(blob.kind, .media)
        XCTAssertEqual(loomView.rect(of: blob), expectedAvatarFrame(surface.frame.size).insetBy(dx: -40, dy: -40))
        guard case let .record(data)? = loomView.runtime.value(of: "data") else { return XCTFail(Self.behaviors[5]) }
        XCTAssertEqual(blob.style.foreground, ColorRef(string: colorSets_fallback[2][0].hexString))
        XCTAssertEqual(data["metal"], .bool(false))
        XCTAssertEqual(PeerCallSurfaceAppearance(metal: false, stateIndex: 9, avatar: "").colors[0].hexString, colorSets_fallback[3][0].hexString)
        XCTAssertEqual(PeerCallSurfaceAppearance(metal: false, stateIndex: -1, avatar: "").colors[0].hexString, colorSets_fallback[0][0].hexString)
        XCTAssertEqual(loomView.runtime.value(of: "animating"), .bool(true))
        surface.library.drawnLevel?(0.4)
        loomView.updateNow()
        XCTAssertEqual(loomView.runtime.value(of: "level")?.asDouble ?? -1, 0.4, accuracy: 0.0001)
        surface.library.drawnLevel?(1.7)
        XCTAssertEqual(loomView.runtime.value(of: "level")?.asDouble ?? -1, 1, accuracy: 0.0001)
        surface.library.drawnLevel?(-1)
        XCTAssertEqual(loomView.runtime.value(of: "level")?.asDouble ?? -1, 0, accuracy: 0.0001)
        surface.setAnimationsActive(false)
        XCTAssertEqual(loomView.runtime.value(of: "animating"), .bool(false))
    }
}
