import AppKit
import XCTest
import TelegramCore
import Postbox
import LoomAppKit; import PlatformLoom; import FoundationUtils; import Colors
import InputDataUI
import Localization
import LoomCore
@_spi(LoomTools) import LoomUI
@testable import CallVideoLayer
@testable import PrivateCallScreen

final class PeerCallLoomAvatarTests: PeerCallTestCase {
    static let behaviors = [
        "1. With a call avatar source, the call document draws the call peer's image in a 120 pt frame centred on the window, in the avatar group (200x200, centred on that frame), under the videos, while keeping the blurred mesh masked by the blob (170 pt, centred on the avatar) under it on arm64",
        "2. Without a call avatar source, the call document still draws the avatar group without a callAvatar image element",
        "3. A large video removes the avatar group, and its end brings it back",
        "4. A new call peer asks the source for the new peer's image",
        "5. The avatar passes clicks through (window drag)",
        "6. Without Metal (non-arm64) the document draws the VoiceBlob port: 200x200, colour legacyCallColors(stateIndex)[0], with the state index derived by the document from the call facts, animating with the window, level clamped to 0...1",
        "7. The avatar group appears with the status transition and slides 28 pt up on an animated insertion, and leaves with a shrink",
        "8. The blob leaves with the avatar group while a large video is shown and comes back with the group",
    ]


    private final class Source: PeerCallAvatarImages {
        var peers: [PeerId] = []
        var loads: [(name: String, size: CGSize)] = []
        var onLoad: ((String) -> Void)?

        func update(_ peers: [Peer]) {
            self.peers.append(contentsOf: peers.map(\.id))
        }

        func imageName(_ peerId: PeerId) -> String {
            "testCallAvatar:\(peerId.toInt64())"
        }

        func handles(_ name: String) -> Bool {
            name.hasPrefix("testCallAvatar:")
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            loads.append((name, size))
            update(LoomRaster.image(in: size.bounds, scale: scale, flipped: true, space: deviceColorSpace, draw: { context in
                context.clear(CGRect(origin: .zero, size: size))
                context.setFillColor(PlatformColor(0xff0000).cgColor)
                context.fillEllipse(in: CGRect(origin: .zero, size: size))
            }), false)
            onLoad?(name)
            return nil
        }
    }

    private final class Harness {
        let window = NSWindow(contentRect: NSMakeRect(0, 0, 720, 560), styleMask: [.titled], backing: .buffered, defer: true)
        let view: PeerCallPresenter
        let arguments: Arguments

        init(source: Source?, environment: LoomUIEnvironment) {
            arguments = Arguments(openSettings: {}, addMembers: { _ in })
            arguments.loomEnvironment = { environment }
            arguments.loomCallAvatar = source
            window.isReleasedWhenClosed = false
            view = PeerCallPresenter(frame: NSMakeRect(0, 0, 720, 560))
        }

        deinit {
            window.close()
        }

        func update(peer: EnginePeer, largeVideo: Bool = false, transition: ContainedViewLayoutTransition = .immediate) {
            let external = makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: ""), videoState: .inactive(true))
            var state = peerCallState(makeState(external, peer: peer, accountPeer: makeUser(id: 2, firstName: "Me")), applying: external)
            var video = PeerCallVideoViewState()
            if largeVideo {
                state.externalState.remoteVideoState = .active
                let incoming = CallVideoPictures(frames: .never())
                incoming.videoMetrics = .init(resolution: CGSize(width: 720, height: 560), rotationAngle: 0, followsDeviceOrientation: false, sourceId: 0)
                video.incomingView = incoming
            }
            view.updateState(state, videoViewState: video, arguments: arguments)
            window.contentView = view.loomSurface?.view
            view.updateAnimationsActivity()
            view.updateLayout(size: view.frame.size, animated: transition.isAnimated)
            loomView?.setDeveloperRasterScale(CGFloat(System.backingScale))
            loomView?.updateNow()
        }

        var surface: PeerCallSurface? {
            view.loomSurface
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
            XCTAssertNotEqual(blob.kind, .media)
            XCTAssertEqual(loomView.rect(of: blob), expectedAvatarFrame(harness.view.frame.size).insetBy(dx: -25, dy: -25))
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
        let harness = Harness(source: Source(), environment: environment)
        let peer = makeUser(id: 305, firstName: "Alice")
        harness.update(peer: peer)
        XCTAssertNotNil(harness.loomView?.element(withId: "callAvatarBlob"), Self.behaviors[7])
        harness.update(peer: peer, largeVideo: true)
        XCTAssertNil(harness.loomView?.element(withId: "callAvatarGroup"))
        XCTAssertNil(harness.loomView?.element(withId: "callAvatarBlob"), Self.behaviors[7])
        harness.update(peer: peer)
        XCTAssertNotNil(harness.loomView?.element(withId: "callAvatarBlob"), Self.behaviors[7])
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
        XCTAssertEqual(group.style.transition, "softGrow@0.01/0.2/spring+y28|shrink@0.01", Self.behaviors[6])
        let layer = try XCTUnwrap(group.renderObject as? CALayer)
        XCTAssertNotNil(layer.animation(forKey: "appear"), Self.behaviors[6])
        let slide = try XCTUnwrap(layer.animation(forKey: "appearOffset") as? CASpringAnimation, Self.behaviors[6])
        XCTAssertTrue(slide.isAdditive, Self.behaviors[6])
        XCTAssertEqual((slide.fromValue as? NSValue)?.pointValue, CGPoint(x: 0, y: 28), Self.behaviors[6])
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
        XCTAssertTrue(harness.view.callTarget(at: NSPoint(x: 360, y: 150)) === harness.view, Self.behaviors[4])
    }

    func testDrawnBlobForTheFallbackPath() throws {
        let surface = try XCTUnwrap(PeerCallSurface(environment: environment, avatars: Source()))
        surface.frame = NSRect(x: 0, y: 0, width: 720, height: 560)
        let loomView = try XCTUnwrap(surface.loomView)
        let external = makeExternal(.reconnecting(startTime: startedSecondsAgo(5), reception: 4, emoji: ""))
        let state = makeState(external, peer: makeUser(id: 305, firstName: "Alice"))
        let arguments = Arguments(openSettings: {}, addMembers: { _ in })
        surface.media.chrome.update(state, arguments: arguments, size: surface.frame.size, animated: false, appearance: PeerCallSurfaceAppearance(metal: false, avatar: "testCallAvatar:305"))
        surface.setAnimationsActive(true)
        loomView.updateNow()
        let blob = try XCTUnwrap(loomView.element(withId: "callAvatarBlob"), Self.behaviors[5])
        XCTAssertNotEqual(blob.kind, .media)
        XCTAssertEqual(loomView.rect(of: blob), expectedAvatarFrame(surface.frame.size).insetBy(dx: -40, dy: -40))
        guard case let .record(data)? = loomView.runtime.value(of: "data") else { return XCTFail(Self.behaviors[5]) }
        XCTAssertEqual(blob.style.foreground, ColorRef(string: legacyCallColors(2)[0]))
        XCTAssertEqual(data["metal"], .bool(false))
        XCTAssertEqual(loomView.runtime.value(of: "animating"), .bool(true))
        surface.media.updateAudioLevel(0.4)
        loomView.updateNow()
        XCTAssertEqual(loomView.runtime.value(of: "level")?.asDouble ?? -1, 0.4, accuracy: 0.0001)
        surface.media.updateAudioLevel(1.7)
        XCTAssertEqual(loomView.runtime.value(of: "level")?.asDouble ?? -1, 1, accuracy: 0.0001)
        surface.media.updateAudioLevel(-1)
        XCTAssertEqual(loomView.runtime.value(of: "level")?.asDouble ?? -1, 0, accuracy: 0.0001)
        surface.setAnimationsActive(false)
        XCTAssertEqual(loomView.runtime.value(of: "animating"), .bool(false))
    }
}
