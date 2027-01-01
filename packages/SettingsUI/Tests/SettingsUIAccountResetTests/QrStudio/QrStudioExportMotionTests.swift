import XCTest
@testable import SettingsUI

final class QrStudioExportMotionTests: XCTestCase {
    func testCanonicalEmojiPatternIsTheSameEveryTime() throws {
        let size = CGSize(width: 402.0, height: 874.0)
        let card = try XCTUnwrap(qrStudioDrawing(width: 2, height: 2).image())
        let scene = QrStudioExportScene(colors: [], isGift: false, stickers: [card, card, card], card: card, screenSize: size, screenCard: QrStudioPage.card(on: size, showsUsername: true))
        let a = try XCTUnwrap(QrStudioExport(scene, on: size)).sprites
        let b = try XCTUnwrap(QrStudioExport(scene, on: size)).sprites
        XCTAssertEqual(Set(a.map(\.index)), [0, 1, 2])
        XCTAssertEqual(a.map { [$0.x, $0.y] }, b.map { [$0.x, $0.y] })
        XCTAssertEqual(a.map(\.index), b.map(\.index))
    }
}
