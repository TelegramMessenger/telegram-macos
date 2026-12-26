import Foundation
import LoomCore
import XCTest
@testable import QrStudioUI

final class QrStudioGiftGradientTests: QrStudioPictureTestCase {
    private let inner = QrStudioColor(rgb: 0x8fb4ff)
    private let outer = QrStudioColor(rgb: 0x1b2a55)

    private func pixel(_ image: LoomPixelImage, _ x: Int, _ y: Int) throws -> [Int] {
        let data = try XCTUnwrap(image.qrStudioTestBytes)
        let row = x * 4 + y * image.bytesPerRow
        return [Int(data[row + 2]), Int(data[row + 1]), Int(data[row])]
    }

    private func expected(_ distance: CGFloat) -> [Int] {
        let color = QrStudioColor.mix(inner, outer, min(1, distance / 500))
        return [color.r, color.g, color.b].map { Int(($0 * 255).rounded()) }
    }

    func testExportKeepsTheRadialGradientAtPreviewAndExportScales() throws {
        for size in [CGSize(width: 600, height: 600), CGSize(width: 960, height: 540)] {
            for scale: CGFloat in [1, 2] {
                let card = try XCTUnwrap(qrStudioDrawing(width: 2, height: 2).image())
                let scene = QrStudioExportScene(background: .gift(inner: inner, outer: outer, symbol: nil, model: nil, items: []), card: card,
                    screenSize: size, screenCard: CGRect(x: size.width / 2 - 1, y: size.height / 2 - 1, width: 2, height: 2), isLight: false)
                let image = try XCTUnwrap(qrStudioExportImage(scene, canvas: .screen(size: size, scale: scale)))
                let k = QrStudioExportLayout.cardRect(canvas: size, cardSize: scene.screenCard.size, screenSize: size, screenCard: scene.screenCard).width / 2
                for point in [CGPoint(x: size.width / 2 + 8, y: size.height / 2), CGPoint(x: size.width / 2, y: 4), CGPoint(x: 4, y: 4), CGPoint(x: size.width - 4, y: size.height - 4)] {
                    let sample = try pixel(image, Int(point.x * scale), Int(point.y * scale))
                    let target = expected(hypot(point.x - size.width / 2, point.y - size.height / 2) / k)
                    for (value, wanted) in zip(sample, target) {
                        XCTAssertLessThanOrEqual(abs(value - wanted), 3, "\(size) \(scale) \(point) \(sample) \(target)")
                    }
                }
            }
        }
    }

    func testDiscRunsFromTheInnerToTheOuterColor() throws {
        let disc = try XCTUnwrap(qrStudioGiftDisc(inner: inner, outer: outer))
        XCTAssertEqual(disc.width, 512)
        for (value, wanted) in zip(try pixel(disc, 256, 256), expected(0)) { XCTAssertLessThanOrEqual(abs(value - wanted), 3) }
        for (value, wanted) in zip(try pixel(disc, 256, 3), expected(494)) { XCTAssertLessThanOrEqual(abs(value - wanted), 3) }
    }
}
