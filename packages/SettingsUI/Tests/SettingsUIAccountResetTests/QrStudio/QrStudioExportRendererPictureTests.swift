import Foundation
import LoomApp
import XCTest
@testable import SettingsUI

final class QrStudioExportRendererPictureTests: QrStudioPictureTestCase {
    func testStoryCanvas() throws {
        let (size, scale) = QrStudioExport.story
        let card = try XCTUnwrap(qrStudioDrawing(width: 2, height: 2).image())
        let scene = QrStudioExportScene(colors: QrStudioPalette.fallback.colors, isGift: false, stickers: [], card: card, screenSize: size, screenCard: QrStudioPage.card(on: size, showsUsername: true))
        let image = try XCTUnwrap(qrStudioExportImage(scene, size: size, scale: scale))
        XCTAssertEqual([image.width, image.height], [1080, 1920])
    }

    func testExportRendererFillsTheCanvas() throws {
        let size = CGSize(width: 400, height: 740)
        let card = try XCTUnwrap(qrStudioCardImage(["ink": "#1a334d", "shape": [], "logo": 0, "line": .null], height: 300, plane: nil, scale: 1))
        let tinted = try XCTUnwrap(qrStudioTinted(card, color: .white))
        XCTAssertEqual(tinted.width, card.width)
        let screenCard = CGRect(x: 50, y: 100, width: 100, height: 100)
        let mesh = QrStudioPalette.fallback.colors, gift = [QrStudioColor(0.3, 0.4, 0.5), QrStudioColor(0.1, 0.2, 0.3)]
        for (colors, isGift, stickers) in [(mesh, false, []), (mesh, false, [nil]), (gift, true, [nil, nil])] as [([QrStudioColor], Bool, [LoomPixelImage?])] {
            let scene = QrStudioExportScene(colors: colors, isGift: isGift, stickers: stickers, card: card, screenSize: size, screenCard: screenCard)
            let out = try XCTUnwrap(qrStudioExportImage(scene, size: CGSize(width: 200, height: 300), scale: 1))
            XCTAssertEqual(out.width, 200)
            XCTAssertEqual(out.height, 300)
        }
    }
}
