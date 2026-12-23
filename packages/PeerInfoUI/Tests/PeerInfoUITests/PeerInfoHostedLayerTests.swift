import Colors
import InlineStickerLayer
import InputDataUI
import LoomAppKit
import LoomCore
import LoomUI
import PeerInfoLayout
import PlatformServices
import XCTest
@testable import PeerInfoUI

final class PeerInfoHostedLayerTests: XCTestCase {
    private final class FakeProfileGiftDropSurface: ProfileGiftDropSurface {
        let pass: ProfileGiftDropPass, backing = SimpleLayer()
        var layer: LoomHostLayer { backing }
        var opacity: Float { get { backing.opacity } set { backing.opacity = newValue } }
        var contentsScale: CGFloat { get { backing.contentsScale } set { backing.contentsScale = newValue } }
        var isHidden: Bool { get { backing.isHidden } set { backing.isHidden = newValue } }
        private(set) var cloneLayers: [LoomHostLayer] = [], lastFrame: CGRect?, lastParameters: ProfileGiftDropParameters?, lastStars: [Float] = [], lastSymbol: AnyObject?, clearCount = 0
        init(pass: ProfileGiftDropPass) { self.pass = pass }
        func setCloneLayers(_ layers: [LoomHostLayer]) { cloneLayers = layers }
        func clear() { clearCount += 1 }
        func update(frame: CGRect, parameters: ProfileGiftDropParameters, stars: [Float], symbol: AnyObject?) {
            backing.frame = frame; (lastFrame, lastParameters, lastStars, lastSymbol) = (frame, parameters, stars, symbol)
        }
    }

    private final class Plate: LoomLayerProvider {
        let content = SimpleLayer()
        var nativeContent: LoomHostLayer { content }
        func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {}
    }

    func testPatternMovesBetweenItsMountsAndFollowsTheirSize() throws {
        let own = PeerInfoPatternMount(source: "own"), cover = PeerInfoPatternMount(source: "cover")
        let host = LoomLayerHost(document: try XCTUnwrap(try? Document(nodes: [Node(kind: .spacer)])), trust: .app, startsSources: false)
        let element = try XCTUnwrap(host.runtime.root)
        own.update(element, size: CGSize(width: 180, height: 180), scale: 2, space: CGColorSpaceCreateDeviceRGB(), theme: .light)
        cover.update(element, size: CGSize(width: 400, height: 600), scale: 2, space: CGColorSpaceCreateDeviceRGB(), theme: .light)
        let pattern = PeerInfoSpawnEmojiPattern(size: CGSize(width: 180, height: 180))
        XCTAssertTrue(own.show(pattern))
        XCTAssertFalse(own.show(pattern))
        XCTAssertTrue(pattern.patternLayer.superlayer === own.nativeContent)
        own.show(nil)
        XCTAssertNil(pattern.patternLayer.superlayer)
        cover.show(pattern)
        XCTAssertTrue(pattern.patternLayer.superlayer === cover.nativeContent)
        XCTAssertEqual(pattern.size, CGSize(width: 400, height: 600))
        cover.update(element, size: CGSize(width: 500, height: 640), scale: 2, space: CGColorSpaceCreateDeviceRGB(), theme: .light)
        XCTAssertEqual(pattern.size, CGSize(width: 500, height: 640))
        let next = PeerInfoSpawnEmojiPattern(size: CGSize(width: 180, height: 180))
        cover.show(next)
        XCTAssertNil(pattern.patternLayer.superlayer)
        XCTAssertEqual(next.size, CGSize(width: 500, height: 640))
    }

    func testHeaderCoverKeepsTheFadingPatternUntilTheDocumentFinishes() throws {
        UITestBootstrap.install()
        let page = PeerInfoLoomPage(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        page.attach(environment: testLightEnvironment(), account: NSObject())
        let runtime = try XCTUnwrap(page.screen?.loomView?.runtime)
        let pattern = PeerInfoSpawnEmojiPattern(size: CGSize(width: 180, height: 180)), other = PeerInfoSpawnEmojiPattern(size: CGSize(width: 180, height: 180))
        page.showProfilePattern(pattern, animated: false)
        XCTAssertTrue(page.coverPattern.pattern === pattern)
        page.hideProfilePattern(other, animated: false)
        XCTAssertTrue(page.coverPattern.pattern === pattern)
        page.hideProfilePattern(pattern, animated: true)
        XCTAssertTrue(page.coverPattern.pattern === pattern)
        page.showProfilePattern(other, animated: true)
        XCTAssertTrue(page.coverPattern.pattern === other)
        XCTAssertNotEqual(runtime.value(of: "profilePatternFade"), .null)
        page.hideProfilePattern(other, animated: true)
        let faded = expectation(description: "faded")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { faded.fulfill() }
        wait(for: [faded], timeout: 5)
        XCTAssertNil(page.coverPattern.pattern)
    }

    func testReturningPatternCancelsItsFade() throws {
        UITestBootstrap.install()
        let page = PeerInfoLoomPage(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        page.attach(environment: testLightEnvironment(), account: NSObject())
        let pattern = PeerInfoSpawnEmojiPattern(size: CGSize(width: 180, height: 180))
        page.showProfilePattern(pattern, animated: false)
        page.hideProfilePattern(pattern, animated: true)
        page.showProfilePattern(pattern, animated: true)
        let settled = expectation(description: "settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { settled.fulfill() }
        wait(for: [settled], timeout: 5)
        XCTAssertTrue(page.coverPattern.pattern === pattern)
    }

    private func avatarPage(move: Bool = false) throws -> (page: PeerInfoLoomPage, screen: LoomScreenController, view: LoomView) {
        UITestBootstrap.install()
        let page = PeerInfoLoomPage(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        page.attach(environment: testLightEnvironment(), account: NSObject())
        let screen = try XCTUnwrap(page.screen), view = try XCTUnwrap(screen.loomView)
        screen.view.setFrameSize(CGSize(width: 400, height: 600))
        let row: [String: Value] = ["media": .string("peerinfo-row:1"), "height": .double(320)]
        screen.set("rows", .list([record(row.merging(["id": .double(1)]) { $1 })]))
        screen.set("header", record(row.merging(["width": .double(400), "blockWidth": .double(380), "scale": .double(2), "top": .double(8), "profile": .bool(true)]) { $1 }))
        screen.set("headerAvatar", record(["x": .double(140), "y": .double(20), "w": .double(120), "h": .double(120), "scale": .double(1), "move": .bool(move),
                                           "ring": record(["ring": .double(120)]), "photo": record(["size": .double(120), "radius": .double(60)]), "peer": .string("42"),
                                           "frame": .list([3, 3, 114, 114].map { .double($0) })]))
        view.updateNow()
        return (page, screen, view)
    }

    private func record(_ fields: [String: Value]) -> Value { .record(fields) }

    func testAvatarBeatIsDrawnAtOnceWhileTheHeaderStillMoves() throws {
        for move in [false, true] {
            let (page, screen, view) = try avatarPage(move: move)
            defer { withExtendedLifetime(page) {} }
            for scale in [1.05, 1.03, 1.01, 1.04] {
                screen.set("avatarLight", record(["scale": .double(scale), "rim": .list([-7, -7, 134, 134].map { .double($0) })]))
                view.updateNow()
                let area = try XCTUnwrap(view.element(id: "peerHeader:avatar")?.renderObject as? CALayer), beat = try XCTUnwrap(area.sublayers?.first)
                XCTAssertTrue(CATransform3DIsIdentity(area.transform))
                XCTAssertEqual(beat.affineTransform().a, scale, accuracy: 0.0001)
                XCTAssertEqual((area.animationKeys() ?? []) + (beat.animationKeys() ?? []), [], "move \(move)")
                let rim = try XCTUnwrap(view.element(id: "peerHeader:avatar:rim")?.renderObject as? CALayer)
                XCTAssertTrue(rim.superlayer === beat)
                XCTAssertEqual(rim.animationKeys() ?? [], [])
            }
        }
    }

    func testAvatarRimIsMadeByTheFirstLightsOnly() throws {
        let (page, _, view) = try avatarPage(), planes = page.giftOrbitPlanes
        var made: [FakeProfileGiftDropSurface] = []
        func driver() -> ProfileGiftOrbitDriver {
            ProfileGiftOrbitDriver(makeRim: {
                let surface = FakeProfileGiftDropSurface(pass: .rim)
                made.append(surface)
                return surface
            })
        }
        func light(_ driver: ProfileGiftOrbitDriver, on: Bool) -> CALayer? {
            driver.lightAvatar(beat: 1.02, lights: on ? [60, 0, 20, 1, 1, 1, 1] : [],
                               rim: ["x": .double(-7), "y": .double(-7), "w": .double(134), "h": .double(134), "radius": .double(60), "opacity": .double(1)])
            view.updateNow()
            return view.element(id: "peerHeader:avatar:rim")?.renderObject as? CALayer
        }
        func shown(_ layer: CALayer?, _ rim: (any ProfileGiftDropSurface)?) -> Bool {
            layer != nil && rim?.layer.appKitLayer?.superlayer?.superlayer === layer
        }

        let first = driver()
        first.updateViewport(planes)
        first.resetGifts()
        first.lightAvatar()
        XCTAssertNil(light(first, on: false))
        XCTAssertEqual(made.count, 0)
        XCTAssertNil(first.avatarRim)
        XCTAssertNil(planes.rimMount)

        XCTAssertTrue(shown(light(first, on: true), first.avatarRim))
        XCTAssertNil(light(first, on: false))
        XCTAssertTrue(shown(light(first, on: true), first.avatarRim))
        XCTAssertEqual(made.count, 1)

        let second = driver()
        second.updateViewport(planes)
        XCTAssertEqual(made.count, 1)
        XCTAssertTrue(shown(light(second, on: true), second.avatarRim))
        XCTAssertNil(first.avatarRim?.layer.appKitLayer?.superlayer)
        XCTAssertEqual(made.count, 2)
    }

    func testProfileGiftGlassAndDropSurfaceParameters() throws {
        let previousHooks = PeerInfoUIHooks._shared
        defer { PeerInfoUIHooks.install(previousHooks ?? .placeholder) }
        PeerInfoUIHooks.install(.placeholder)
        XCTAssertNil(ProfileGiftGlass(tint: PlatformColor(rgb: 0x336699)))
        var surfaces: [ProfileGiftDropPass: FakeProfileGiftDropSurface] = [:]
        let atlas = NSObject()
        var hooks = PeerInfoUIHooks.placeholder
        hooks.makeProfileGiftDropSurface = { pass in let s = FakeProfileGiftDropSurface(pass: pass); surfaces[pass] = s; return s }
        hooks.makeProfileGiftSymbolAtlas = { _ in atlas }
        PeerInfoUIHooks.install(hooks)
        let glass = try XCTUnwrap(ProfileGiftGlass(tint: PlatformColor(rgb: 0x336699)))
        let body = try XCTUnwrap(surfaces[.body]), front = try XCTUnwrap(surfaces[.front])
        XCTAssertTrue(body.backing.superlayer === glass.back.appKitLayer && front.backing.superlayer === glass.cover.appKitLayer)
        let context = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        XCTAssertTrue(glass.setSymbol(image)); XCTAssertFalse(glass.setSymbol(image))
        let moment = ProfileOrbitMoment(id: "g", position: .zero, z: -50, radius: 28, pull: CGSize(width: 4, height: -2), squash: CGSize(width: 1.1, height: 0.9), pop: 0, isPlaying: false, grow: 0.5, held: false, glow: 0.8, liquid: 1, beat: 0, presence: 1, ringIndex: 0)
        glass.update(radius: 28, scale: 2, time: 12, moment: moment, stars: [1, 2, 3, 4], showsLens: false)
        XCTAssertEqual(body.contentsScale, 2); XCTAssertEqual(front.contentsScale, 2)
        XCTAssertEqual(body.lastStars, [1, 2, 3, 4]); XCTAssertEqual(front.lastStars, [1, 2, 3, 4])
        XCTAssertTrue(body.lastSymbol === atlas && front.lastSymbol === atlas)
        XCTAssertEqual(body.lastParameters, front.lastParameters)
        XCTAssertEqual(try XCTUnwrap(body.lastParameters).extra.y, 1); XCTAssertEqual(try XCTUnwrap(body.lastParameters).geometry.z, 28)
        glass.release(); XCTAssertEqual(body.clearCount, 1); XCTAssertEqual(front.clearCount, 1)

        let rim = FakeProfileGiftDropSurface(pass: .rim)
        rim.updateRim(size: CGSize(width: 134, height: 134), radius: 60, opacity: 0.75, scale: 2, lights: [10, 20, 30, 1, 0.5, 0.25, 1])
        XCTAssertEqual(rim.lastFrame, CGRect(x: 0, y: 0, width: 134, height: 134)); XCTAssertEqual(rim.opacity, 0.75, accuracy: 0.001)
        XCTAssertEqual(rim.lastParameters?.geometry, SIMD4<Float>(67, 67, 60, 2))
        let club = FakeProfileGiftDropSurface(pass: .club); club.isHidden = true
        club.updateClub(frame: CGRect(x: 0, y: 0, width: 400, height: 600), avatar: CGRect(x: 140, y: 20, width: 120, height: 120), night: 0.6, pulse: ProfileOrbitPulse(on: 0.8, beat: 0.5, bass: 0.25), fallback: PlatformColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1), lights: [100, 80, 40, 1, 0, 0, 1])
        XCTAssertFalse(club.isHidden); XCTAssertEqual(club.lastParameters?.geometry, SIMD4<Float>(200, 80, 60, 1))
        XCTAssertEqual(try XCTUnwrap(club.lastParameters).motion.x, 0.4, accuracy: 0.001); XCTAssertEqual(try XCTUnwrap(club.lastParameters).extra.x, 0.6, accuracy: 0.001)
        club.hideClub(); XCTAssertTrue(club.isHidden); XCTAssertEqual(club.clearCount, 1); club.hideClub(); XCTAssertEqual(club.clearCount, 1)
    }

    func testMediaPageClipFollowsTheScreenSize() throws {
        UITestBootstrap.install()
        let page = PeerInfoLoomPage(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        page.attach(environment: testLightEnvironment(), account: NSObject())
        let screen = try XCTUnwrap(page.screen)
        screen.pageClip = LoomPageClip(top: 128, cornerRadius: 20)
        XCTAssertEqual(screen.view.layer?.mask?.frame, CGRect(x: 0, y: 128, width: 400, height: 472))
        XCTAssertEqual(screen.view.layer?.mask?.cornerRadius, 20)
        screen.view.setFrameSize(CGSize(width: 300, height: 700))
        XCTAssertEqual(screen.view.layer?.mask?.frame, CGRect(x: 0, y: 128, width: 300, height: 572))
        screen.pageClip = nil
        XCTAssertNil(screen.view.layer?.mask)
        screen.clipsContent = false
        XCTAssertEqual(screen.view.layer?.masksToBounds, false)
    }

    func testGlassGiftKeepsTheNativeStickerPose() throws {
        var plates: [String: Plate] = [:]
        let host = LoomLayerHost(document: try ProfileGiftOrbitDriver.source.bundledDocument(), size: CGSize(width: 440, height: 600), layers: { element in
            let name = element.style.image
            guard name.hasPrefix("giftOrbit:") else { return nil }
            if plates[name] == nil { plates[name] = Plate() }
            return plates[name]
        }, trust: .app, scale: 2, startsSources: false)
        func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Value { .record(["x": .double(x), "y": .double(y), "w": .double(w), "h": .double(h)]) }
        XCTAssertTrue(host.handle("prepare", [.double(440), rect(160, 40, 120, 120), rect(0, -40, 440, 600), .double(0), .double(0), .double(0), .bool(false)]))
        XCTAssertTrue(host.handle("frame", [.double(2), .list([.record(["id": .string("a"), "x": .double(100), "y": .double(0), "z": .double(40), "radius": .double(30),
                                                                        "pullX": .double(20), "pullY": .double(-30), "squashX": .double(0), "squashY": .double(0),
                                                                        "glow": .double(0), "grow": .double(0.3), "glass": .bool(true)])]), .list([]), .bool(false)]))
        host.updateNow()
        guard case let .record(gift)? = host.value(of: "placements")?.asList?.first, case let .record(pose)? = gift["sticker"] else { return XCTFail("placement") }
        let group = try XCTUnwrap(host.element(id: "giftOrbit:a")?.renderObject as? CALayer)
        let sticker = try XCTUnwrap(plates["giftOrbit:sticker:a"]?.content), glass = try XCTUnwrap(plates["giftOrbit:glass:a"]?.content), front = try XCTUnwrap(plates["giftOrbit:front:a"]?.content)
        let size = pose.dimension("size"), radius = gift.dimension("radius"), angle = pose.dimension("angle")
        XCTAssertEqual(sticker.bounds.width, size, accuracy: 0.01)
        XCTAssertEqual(glass.bounds.size.width, radius * 2, accuracy: 0.01)
        XCTAssertEqual(front.convert(front.bounds, to: group), glass.convert(glass.bounds, to: group))
        let native = CGAffineTransform(translationX: pose.dimension("x"), y: pose.dimension("y")).rotated(by: angle).translatedBy(x: -size / 2, y: -size / 2)
        for corner in [CGPoint.zero, CGPoint(x: size, y: 0), CGPoint(x: size / 2, y: size / 2)] {
            let shown = sticker.convert(corner, to: group), expected = corner.applying(native)
            XCTAssertEqual(shown.x, expected.x, accuracy: 0.05)
            XCTAssertEqual(shown.y, expected.y, accuracy: 0.05)
        }
        XCTAssertEqual(group.opacity, Float(gift.dimension("opacity")), accuracy: 0.001)
        XCTAssertTrue(group.allowsGroupOpacity)
    }
}
