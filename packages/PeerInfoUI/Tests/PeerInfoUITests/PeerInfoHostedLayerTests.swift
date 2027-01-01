import Colors
import InputDataUI
import LoomAppKit
import LoomCore
import LoomUI
import PlatformServices
import XCTest
@testable import PeerInfoUI

final class PeerInfoHostedLayerTests: XCTestCase {
    private func avatarPage(move: Bool = false) throws -> (page: PeerInfoLoomPage, screen: LoomScreenController, view: any LoomPageView) {
        let page = testPage(), screen = try XCTUnwrap(page.screen), view = try XCTUnwrap(screen.platformView)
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
                let beat = try XCTUnwrap(view.attachmentLayer(id: "peerHeader:avatar:beat")), area = try XCTUnwrap(beat.superlayer)
                XCTAssertEqual(view.pageRect(id: "peerHeader:avatar"), CGRect(x: 140, y: 20, width: 120, height: 120))
                XCTAssertTrue(CATransform3DIsIdentity(area.transform))
                XCTAssertEqual(beat.affineTransform().a, scale, accuracy: 0.0001)
                XCTAssertEqual((area.animationKeys() ?? []) + (beat.animationKeys() ?? []), [], "move \(move)")
                let rim = try XCTUnwrap(view.attachmentLayer(id: "peerHeader:avatar:rim"))
                XCTAssertTrue(sequence(first: rim, next: { $0.superlayer }).contains { $0 === beat })
                XCTAssertEqual(rim.animationKeys() ?? [], [])
            }
        }
    }

    private func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Value { record(["x": .double(x), "y": .double(y), "w": .double(w), "h": .double(h)]) }

    private func gift(_ name: String) -> Value {
        record(["id": .string("1"), "slug": .string(name), "pinned": .bool(true), "source": .string("frames:" + name), "icon": .int(0), "tint": .string("#5588bb"), "light": .list([0.3, 0.5, 0.7].map { .double($0) })])
    }

    private func place(_ host: LoomLayerHost, shown: Bool = true) {
        XCTAssertTrue(host.handle("place", [record(["shown": .bool(shown), "scheduled": .bool(false), "awake": .bool(true), "page": record(["span": .double(140)]), "scrolled": .bool(false), "scrolling": .bool(false),
                                                    "avatar": box(160, 40, 120, 120), "area": box(0, -40, 440, 600), "width": .double(440), "colored": .bool(false), "plain": .bool(false), "glass": .bool(true)])]))
        host.updateNow()
    }

    func testAvatarRimIsShownByLightsOnly() throws {
        let (page, _, view) = try avatarPage(), planes = page.giftOrbitPlanes
        func shown(_ driver: ProfileGiftOrbitDriver) -> Bool {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            view.updateNow()
            guard let layer = view.attachmentLayer(id: "peerHeader:avatar:rim"), let rim = driver.avatarRim?.layer else { return false }
            return sequence(first: rim, next: { $0.superlayer }).contains { $0 === layer }
        }
        func light(_ driver: ProfileGiftOrbitDriver, _ gifts: [Value]) throws {
            let host = try XCTUnwrap(driver.host)
            host.handle("select", [.list(gifts), .null])
            place(host)
        }

        let first = ProfileGiftOrbitDriver()
        first.updateViewport(planes)
        XCTAssertFalse(shown(first))
        XCTAssertNil(planes.rim.host)
        try light(first, [gift("a")])
        XCTAssertTrue(shown(first))
        XCTAssertEqual(try XCTUnwrap(first.avatarRim?.element(id: "giftRim")).frame.size, CGSize(width: 134, height: 134))
        place(try XCTUnwrap(first.host), shown: false)
        XCTAssertFalse(shown(first))
        try light(first, [gift("a")])
        XCTAssertTrue(shown(first))

        let second = ProfileGiftOrbitDriver()
        second.updateViewport(planes)
        XCTAssertNil(planes.rim.host)
        try light(second, [gift("b")])
        XCTAssertTrue(shown(second))
        XCTAssertNil(first.avatarRim?.layer.superlayer)
    }

    func testMediaPageClipFollowsTheScreenSize() throws {
        let page = testPage()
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

    func testGiftsMoveInCoreAnimationWithoutUpdates() throws {
        let host = LoomLayerHost(document: try ProfileGiftOrbitDriver.source.bundledDocument(), size: CGSize(width: 440, height: 600), trust: .app, scale: 2, startsSources: false)
        host.handle("select", [.list([gift("a"), gift("b")]), .null])
        place(host)
        let group = try XCTUnwrap(host.element(id: "giftOrbit:a")?.renderObject as? CALayer), sticker = try XCTUnwrap(host.element(id: "giftOrbit:sticker:a")?.renderObject as? CALayer)
        func tracks(_ layer: CALayer) -> [CAKeyframeAnimation] { (layer.animationKeys() ?? []).compactMap { layer.animation(forKey: $0) as? CAKeyframeAnimation } }
        XCTAssertGreaterThanOrEqual(tracks(group).count, 2)
        XCTAssertTrue(tracks(group).allSatisfy { abs($0.duration - 2.2) < 0.001 && $0.values?.count == 133 })
        guard case let .record(track)? = host.value(of: "track"), case let .record(first)? = track["gifts"]?.asList?.first else { return XCTFail("track") }
        XCTAssertEqual(group.bounds.width, first.dimension("side") * 2, accuracy: 0.01)
        XCTAssertEqual(sticker.bounds.width, first.dimension("side") * 0.95, accuracy: 0.51)
        let passes = host.renderPasses
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        XCTAssertLessThanOrEqual(host.renderPasses - passes, 1)
    }
}
