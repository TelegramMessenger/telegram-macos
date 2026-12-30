import Foundation
import LoomCore
import XCTest
@testable import QrStudioUI

final class QrStudioExportSceneTests: QrStudioPictureTestCase {
    private let size = CGSize(width: 400, height: 600)
    private let screenCard = CGRect(x: 150, y: 250, width: 100, height: 100)

    private func solid(_ color: LoomColor) throws -> LoomPixelImage {
        var drawing = qrStudioDrawing(width: 100, height: 100)
        drawing.fill(drawing.bounds, color)
        return try XCTUnwrap(drawing.image())
    }

    private func export(_ background: QrStudioExportScene.Background) throws -> LoomPixelImage {
        let scene = QrStudioExportScene(background: background, card: try solid(.white), screenSize: size, screenCard: screenCard)
        return try XCTUnwrap(qrStudioExportImage(scene, canvas: .screen(size: size, scale: 2)))
    }

    private func red(_ image: LoomPixelImage, _ x: Int, _ y: Int) throws -> CGFloat {
        try qrStudioTestPixel(image, x * 2, y * 2).r
    }

    func testStickersLandOnTheirPointsAndFadeAtTheEdge() throws {
        let sticker = QrStudioExportSticker(frames: [try solid(.loomSRGB(red: 1, green: 0, blue: 0, alpha: 1))], period: 0)
        let items = [CGPoint(x: 120, y: 120), CGPoint(x: 6, y: 300)].map {
            QrStudioExportPatternItem(content: .sticker(0), point: $0, side: 40, degrees: 30, hash: 0)
        }
        let dark = [QrStudioColor(0, 0, 0)]
        let image = try export(.emoji(colors: dark, stickers: [sticker], items: items))
        let empty = try export(.emoji(colors: dark, stickers: [sticker], items: []))
        XCTAssertGreaterThan(try red(image, 120, 120), 0.95)
        XCTAssertEqual(try red(image, 120, 150), try red(empty, 120, 150), accuracy: 0.01)
        let squeeze = QrStudioEdgeSqueeze(size: size)
        let (point, scale) = squeeze.apply(items[1].point)
        let faded = try red(image, Int(point.x), Int(point.y))
        XCTAssertGreaterThan(faded, try red(empty, Int(point.x), Int(point.y)))
        XCTAssertEqual(faded, CGFloat(squeeze.alpha(scale)), accuracy: 0.05)
    }

    func testItemOpacityFadesTheSprite() throws {
        let sticker = QrStudioExportSticker(frames: [try solid(.loomSRGB(red: 1, green: 0, blue: 0, alpha: 1))], period: 0)
        let item = QrStudioExportPatternItem(content: .sticker(0), point: CGPoint(x: 120, y: 120), side: 40, degrees: 0, hash: 0, opacity: 0.6)
        XCTAssertEqual(try red(try export(.emoji(colors: [], stickers: [sticker], items: [item])), 120, 120), 0.6, accuracy: 0.02)
    }

    func testCardCastsItsShadowDownwards() throws {
        let gray = QrStudioColor(0.5, 0.5, 0.5)
        let image = try export(.gift(inner: gray, outer: gray, symbol: nil, model: nil, items: []))
        let above = try red(image, 200, Int(screenCard.minY) - 8)
        let below = try red(image, 200, Int(screenCard.maxY) + 8)
        let far = try red(image, 200, 40)
        XCTAssertLessThan(below, above - 0.01)
        XCTAssertLessThan(below, far - 0.013)
    }
}
