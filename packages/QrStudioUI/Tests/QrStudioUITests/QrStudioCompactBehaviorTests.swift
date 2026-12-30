import XCTest
@testable import QrStudioUI

final class QrStudioCompactBehaviorTests: XCTestCase {
    func testBackdropGlassBaseAndPrecedence() {
        XCTAssertEqual(QrStudioBackdrop.color(.fallback).glassBase, QrStudioBackdrop.color(.fallback).baseColor)
    }

    func testLookBackdropPrecedence() {
        var look = QrStudioLook()
        let p1 = QrStudioPalette.profile(id: 1, center: 0xe0a364, edge: 0xc4725d)
        let b2 = QrStudioPalette.backdrop(id: 2, center: 0x6ec2b7, edge: 0x4891ad, pattern: 0x112233, text: 0xffffff)
        look.palettes = [p1]
        look.backdrops = [b2]
        XCTAssertEqual(look.palette, QrStudioPalette.fallback)
        look.colorId = 1
        XCTAssertEqual(look.palette, p1)
        XCTAssertEqual(look.backdrop.key, "color-\(p1.name)")
        look.backdropId = 2
        XCTAssertEqual(look.palette, b2)
        XCTAssertEqual(look.ink, b2.ink)
    }

    func testGiftCanonicalItems() throws {
        let size = CGSize(width: 400, height: 740)
        let gift = QrStudioExportScene.Background.gift(inner: QrStudioColor(0.3, 0.4, 0.5), outer: QrStudioColor(0.1, 0.2, 0.3), symbol: nil, model: nil)
        let card = try XCTUnwrap(qrStudioDrawing(width: 2, height: 2).image())
        let scene = QrStudioExportScene(background: gift, card: card, screenSize: size, screenCard: QrStudioPage.card(on: size, showsUsername: false))
        let live = try XCTUnwrap(QrStudioPage().sprites(size: size, revealCenter: .zero, time: 2, bornAt: 0, shownAt: 0))
        let giftA = try XCTUnwrap(QrStudioExport(scene, on: size)).sprites
        let giftB = try XCTUnwrap(QrStudioExport(scene, on: size)).sprites
        XCTAssertEqual(giftA.map { [$0.x, $0.y, $0.scale] }, giftB.map { [$0.x, $0.y, $0.scale] })
        XCTAssertEqual(Set(live.map(\.kind)), [0, 1])
        XCTAssertTrue(giftA.contains { $0.kind == 1 })
        let glow = giftA.filter { $0.kind == 0 }.map(\.opacity)
        XCTAssertTrue(glow.allSatisfy { $0 > 0.0 && $0 <= 1.0 })
        XCTAssertGreaterThan((glow.max() ?? 0) - (glow.min() ?? 0), 0.3)
    }
}
