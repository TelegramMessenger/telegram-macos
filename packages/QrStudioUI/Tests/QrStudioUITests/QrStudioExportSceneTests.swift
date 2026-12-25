import Foundation
import LoomCore
import XCTest
@testable import QrStudioUI

final class QrStudioExportSceneTests: XCTestCase {
    private let size = CGSize(width: 400, height: 600)
    private let screenCard = CGRect(x: 150, y: 250, width: 100, height: 100)

    private func solid(_ color: LoomColor) throws -> LoomPixelImage {
        var drawing = qrStudioDrawing(width: 100, height: 100)
        drawing.fill(drawing.bounds, color)
        return try XCTUnwrap(drawing.image())
    }

    private func export(_ background: QrStudioExportScene.Background) throws -> LoomPixelImage {
        let scene = QrStudioExportScene(background: background, card: try solid(.white), screenSize: size, screenCard: screenCard, isLight: true)
        return try XCTUnwrap(qrStudioExportImage(scene, canvas: .screen(size: size, scale: 2)))
    }

    private func red(_ image: LoomPixelImage, _ x: Int, _ y: Int) throws -> CGFloat {
        try qrStudioTestPixel(image, x * 2, y * 2).r
    }

    private func render(_ view: QrStudioMeshBackgroundView, width: Int, height: Int, scale: CGFloat) throws -> LoomPixelImage {
        #if canImport(CoreGraphics)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: qrStudioSRGB, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        view.layer.render(in: context)
        return try XCTUnwrap(context.makeImage())
        #else
        let flat = try XCTUnwrap(view.layer.flattened(scale: scale, visible: CGRect(x: 0, y: 0, width: CGFloat(width) / scale, height: CGFloat(height) / scale)))
        var drawing = qrStudioDrawing(width: width, height: height)
        drawing.draw(flat.image, in: CGRect(x: flat.frame.minX * scale, y: flat.frame.minY * scale, width: flat.frame.width * scale, height: flat.frame.height * scale))
        return try XCTUnwrap(drawing.image())
        #endif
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

    func testExportShowsThePreviewMeshAtTheCentreEdgesAndCorners() throws {
        let palette = QrStudioPalette.profile(id: 1, center: 0xe0a364, edge: 0x4891ad)
        for size in [CGSize(width: 600, height: 600), CGSize(width: 960, height: 540)] {
            let preview = QrStudioMeshBackgroundView(palette: palette)
            preview.update(size: size, revealCenter: .zero)
            preview.tick(time: 0, pan: QrStudioPan(), drift: QrStudioDrift(), tilt: .zero)
            qrStudioEnsureTopDown(preview.layer)
            preview.layer.frame = CGRect(origin: .zero, size: size)
            for scale: CGFloat in [1, 2] {
                let width = Int(size.width * scale), height = Int(size.height * scale)
                let shown = try render(preview, width: width, height: height, scale: scale)
                let card = try XCTUnwrap(qrStudioDrawing(width: 2, height: 2).image())
                let scene = QrStudioExportScene(background: .mesh(palette.colors), card: card, screenSize: size, screenCard: CGRect(x: 10, y: 10, width: 2, height: 2), isLight: false)
                let saved = try XCTUnwrap(qrStudioExportImage(scene, canvas: .screen(size: size, scale: scale)))
                for (x, y) in [(width / 2, height / 2), (width / 4, height / 3), (width / 2, 2), (2, height / 2), (width - 3, height / 2), (2, 2), (width - 3, 2), (2, height - 3), (width - 3, height - 3)] {
                    let a = try qrStudioTestPixel(shown, x, y), b = try qrStudioTestPixel(saved, x, y)
                    XCTAssertEqual(a.r, b.r, accuracy: 0.012, "\(size) \(scale) \(x) \(y)")
                    XCTAssertEqual(a.g, b.g, accuracy: 0.012, "\(size) \(scale) \(x) \(y)")
                    XCTAssertEqual(a.b, b.b, accuracy: 0.012, "\(size) \(scale) \(x) \(y)")
                }
            }
        }
    }

    func testCardCastsItsShadowDownwards() throws {
        let image = try export(.image(try solid(.loomSRGB(red: 0.5, green: 0.5, blue: 0.5, alpha: 1))))
        let above = try red(image, 200, Int(screenCard.minY) - 8)
        let below = try red(image, 200, Int(screenCard.maxY) + 8)
        let far = try red(image, 200, 40)
        XCTAssertLessThan(below, above - 0.01)
        XCTAssertLessThan(below, far - 0.02)
    }
}
