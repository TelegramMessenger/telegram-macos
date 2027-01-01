import XCTest
@testable import SettingsUI

final class QrStudioCompactBehaviorTests: XCTestCase {
    func testGiftCanonicalItems() throws {
        let size = CGSize(width: 400, height: 740)
        let card = try XCTUnwrap(qrStudioDrawing(width: 2, height: 2).image())
        let scene = QrStudioExportScene(colors: [QrStudioColor(0.3, 0.4, 0.5), QrStudioColor(0.1, 0.2, 0.3)], isGift: true, stickers: [nil, nil], card: card, screenSize: size, screenCard: QrStudioPage.card(on: size, showsUsername: false))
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
