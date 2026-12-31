import Foundation
import LoomApp; import LoomCore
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

    private func scene(_ background: QrStudioExportScene.Background) throws -> QrStudioExportScene {
        QrStudioExportScene(background: background, card: try solid(.white), screenSize: size, screenCard: screenCard)
    }

    private func export(_ background: QrStudioExportScene.Background) throws -> LoomPixelImage {
        try XCTUnwrap(qrStudioExportImage(try scene(background), canvas: .screen(size: size, scale: 2)))
    }

    private func sprite(_ background: QrStudioExportScene.Background, opacity: ClosedRange<Float>) throws -> (x: Int, y: Int, side: Int, opacity: CGFloat) {
        let sprites = try XCTUnwrap(QrStudioExport(try scene(background), on: size)).sprites
        let alone = try XCTUnwrap(sprites.first { sprite in
            let card = screenCard.insetBy(dx: -sprite.scale, dy: -sprite.scale)
            return opacity.contains(sprite.opacity) && !card.contains(CGPoint(x: sprite.x, y: sprite.y)) && sprites.allSatisfy {
                let distance = hypot($0.x - sprite.x, $0.y - sprite.y)
                return distance == 0 || distance > ($0.scale + sprite.scale) * 0.75
            }
        })
        return (Int(alone.x), Int(alone.y), Int(alone.scale.rounded(.up)), CGFloat(alone.opacity))
    }

    private func red(_ image: LoomPixelImage, _ x: Int, _ y: Int) throws -> CGFloat {
        try qrStudioTestPixel(image, x * 2, y * 2).r
    }

    func testStickersLandOnTheirPointsAndFadeAtTheEdge() throws {
        let sticker = QrStudioExportSticker(frames: [try solid(.loomSRGB(red: 1, green: 0, blue: 0, alpha: 1))], period: 0)
        let emoji = QrStudioExportScene.Background.emoji(colors: [QrStudioColor(0, 0, 0)], stickers: [sticker])
        let image = try export(emoji)
        let empty = try export(.emoji(colors: [QrStudioColor(0, 0, 0)], stickers: []))
        let whole = try sprite(emoji, opacity: 1 ... 1), faded = try sprite(emoji, opacity: 0.3 ... 0.7)
        XCTAssertGreaterThan(try red(image, whole.x, whole.y), 0.95)
        XCTAssertEqual(try red(image, whole.x, whole.y + whole.side), try red(empty, whole.x, whole.y + whole.side), accuracy: 0.01)
        XCTAssertGreaterThan(try red(image, faded.x, faded.y), try red(empty, faded.x, faded.y))
        XCTAssertEqual(try red(image, faded.x, faded.y), faded.opacity, accuracy: 0.05)
    }

    func testItemOpacityFadesTheSprite() throws {
        let black = QrStudioColor(0, 0, 0)
        let gift = QrStudioExportScene.Background.gift(inner: black, outer: black, symbol: try solid(.loomSRGB(red: 1, green: 0, blue: 0, alpha: 1)), model: nil)
        let symbol = try sprite(gift, opacity: 0.55 ... 0.65)
        XCTAssertEqual(try red(try export(gift), symbol.x, symbol.y), symbol.opacity, accuracy: 0.02)
    }

    func testCardCastsItsShadowDownwards() throws {
        let gray = QrStudioColor(0.5, 0.5, 0.5)
        let image = try export(.gift(inner: gray, outer: gray, symbol: nil, model: nil))
        let above = try red(image, 200, Int(screenCard.minY) - 8)
        let below = try red(image, 200, Int(screenCard.maxY) + 8)
        let far = try red(image, 200, 40)
        XCTAssertLessThan(below, above - 0.01)
        XCTAssertLessThan(below, far - 0.013)
    }
}
