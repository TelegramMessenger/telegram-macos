import Foundation
import XCTest
@testable import QrStudioUI

final class QrStudioExportRendererPictureTests: QrStudioPictureTestCase {
    func testExportRendererFillsTheCanvas() throws {
        let size = CGSize(width: 400, height: 740)
        let cardSize = CGSize(width: 300, height: 300)
        let cardState = QrStudioCardState(size: cardSize, ink: QrStudioColor(0.1, 0.2, 0.3), fillColors: [QrStudioColor(0.2, 0.4, 0.8)], username: nil)
        let card = try XCTUnwrap(qrStudioCardImage(state: cardState, code: nil, plane: nil, scale: 1))
        let tinted = try XCTUnwrap(qrStudioTinted(card, color: .white))
        XCTAssertEqual(tinted.width, card.width)
        let canvas = QrStudioExportCanvas.screen(size: CGSize(width: 200, height: 300), scale: 1)
        let screenCard = CGRect(x: 50, y: 100, width: 100, height: 100)
        for bg in [
            QrStudioExportScene.Background.mesh(QrStudioPalette.fallback.colors),
            .image(card),
            .emoji(colors: QrStudioPalette.fallback.colors, stickers: [], items: []),
            .gift(inner: QrStudioColor(0.3, 0.4, 0.5), outer: QrStudioColor(0.1, 0.2, 0.3), symbol: nil, model: nil, items: []),
        ] {
            let scene = QrStudioExportScene(background: bg, card: card, screenSize: size, screenCard: screenCard, isLight: false)
            let out = try XCTUnwrap(qrStudioExportImage(scene, canvas: canvas))
            XCTAssertEqual(out.width, 200)
            XCTAssertEqual(out.height, 300)
        }
    }
}
