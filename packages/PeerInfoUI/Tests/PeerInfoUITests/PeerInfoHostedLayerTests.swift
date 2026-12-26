import Colors
import InlineStickerLayer
import InputDataUI
import LoomAppKit
import LoomCore
import LoomUI
import PlatformServices
import XCTest
@testable import PeerInfoUI

final class PeerInfoHostedLayerTests: XCTestCase {
    private final class Plate: LoomLayerProvider {
        let content = SimpleLayer()
        var nativeContent: LoomHostLayer { content }
        func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {}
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

    func testAvatarRimIsShownByLightsOnly() throws {
        let (page, _, view) = try avatarPage(), planes = page.giftOrbitPlanes
        func light(_ driver: ProfileGiftOrbitDriver, on: Bool) -> CALayer? {
            driver.lightAvatar(beat: 1.02, lights: .list(on ? [60, 0, 20, 1, 1, 1, 1].map { .double($0) } : []),
                               rim: ["x": .double(-7), "y": .double(-7), "w": .double(134), "h": .double(134), "radius": .double(60), "opacity": .double(0.75)])
            view.updateNow()
            return view.element(id: "peerHeader:avatar:rim")?.renderObject as? CALayer
        }
        func shown(_ layer: CALayer?, _ driver: ProfileGiftOrbitDriver) -> Bool {
            layer != nil && driver.avatarRim?.layer.superlayer?.superlayer === layer
        }

        let first = ProfileGiftOrbitDriver()
        first.updateViewport(planes)
        first.resetGifts()
        first.lightAvatar()
        XCTAssertNil(light(first, on: false))
        XCTAssertNil(planes.rim.host)

        XCTAssertTrue(shown(light(first, on: true), first))
        let rim = try XCTUnwrap(first.avatarRim?.element(id: "giftRim"))
        XCTAssertEqual(rim.frame.size, CGSize(width: 134, height: 134))
        XCTAssertEqual(rim.style.opacity, 0.75, accuracy: 0.001)
        XCTAssertNil(light(first, on: false))
        XCTAssertTrue(shown(light(first, on: true), first))

        let second = ProfileGiftOrbitDriver()
        second.updateViewport(planes)
        XCTAssertNil(planes.rim.host)
        XCTAssertTrue(shown(light(second, on: true), second))
        XCTAssertNil(first.avatarRim?.layer.superlayer)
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
        XCTAssertTrue(host.handle("prepare", [.double(440), rect(160, 40, 120, 120), rect(0, -40, 440, 600), .double(0), .double(0), .double(0), .bool(false), .double(2)]))
        XCTAssertTrue(host.handle("frame", [.double(2), .list([.record(["id": .string("a"), "x": .double(100), "y": .double(0), "z": .double(40), "radius": .double(30),
                                                                        "pullX": .double(20), "pullY": .double(-30), "squashX": .double(0), "squashY": .double(0),
                                                                        "glow": .double(0), "grow": .double(0.3), "glass": .bool(true)])]), .list([]), .bool(false)]))
        XCTAssertTrue(host.handle("sparkle", [.list([.string("a")]), .list([.list([1, 2, 8, 1, 0, 0.5, 0.2, 1].map { .double($0) })])]))
        host.updateNow()
        guard case let .record(gift)? = host.value(of: "placements")?.asList?.first, case let .record(pose)? = gift["sticker"] else { return XCTFail("placement") }
        let group = try XCTUnwrap(host.element(id: "giftOrbit:a")?.renderObject as? CALayer)
        let sticker = try XCTUnwrap(plates["giftOrbit:sticker:a"]?.content)
        XCTAssertNil(host.element(id: "giftOrbit:lens:a"))
        let size = pose.dimension("size"), radius = gift.dimension("radius"), angle = pose.dimension("angle")
        XCTAssertEqual(sticker.bounds.width, size, accuracy: 0.01)
        XCTAssertEqual(group.bounds.size.width, radius * 2, accuracy: 0.01)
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
