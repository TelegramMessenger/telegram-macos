import Foundation
import LoomApp; import LoomUI
import XCTest
@testable import SettingsUI

extension QrStudioExportSceneTests {
    private func render(_ view: QrStudioMeshBackgroundView, width: Int, height: Int, scale: CGFloat) throws -> LoomPixelImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: LoomRasterSpace.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        view.layer.render(in: context)
        return try XCTUnwrap(context.makeImage())
    }

    func testExportShowsThePreviewMeshAtTheCentreEdgesAndCorners() throws {
        let palette = QrStudioPalette.profile(id: 1, center: 0xe0a364, edge: 0x4891ad)
        for size in [CGSize(width: 600, height: 600), CGSize(width: 960, height: 540)] {
            let preview = QrStudioMeshBackgroundView(palette: palette)
            preview.update(size: size, revealCenter: .zero)
            let page = QrStudioPage()
            page.frame(at: 0, in: size)
            preview.tick(time: 0, page: page)
            qrStudioEnsureTopDown(preview.layer)
            preview.layer.frame = CGRect(origin: .zero, size: size)
            for scale: CGFloat in [1, 2] {
                let width = Int(size.width * scale), height = Int(size.height * scale)
                let shown = try render(preview, width: width, height: height, scale: scale)
                let card = try XCTUnwrap(qrStudioDrawing(width: 2, height: 2).image())
                let scene = QrStudioExportScene(colors: palette.colors, isGift: false, stickers: [], card: card, screenSize: size, screenCard: CGRect(x: 10, y: 10, width: 2, height: 2))
                let saved = try XCTUnwrap(qrStudioExportImage(scene, size: size, scale: scale))
                for (x, y) in [(width / 2, height / 2), (width / 4, height / 3), (width / 2, 2), (2, height / 2), (width - 3, height / 2), (2, 2), (width - 3, 2), (2, height - 3), (width - 3, height - 3)] {
                    let a = try qrStudioTestPixel(shown, x, y), b = try qrStudioTestPixel(saved, x, y)
                    XCTAssertEqual(a.r, b.r, accuracy: 0.012, "\(size) \(scale) \(x) \(y)")
                    XCTAssertEqual(a.g, b.g, accuracy: 0.012, "\(size) \(scale) \(x) \(y)")
                    XCTAssertEqual(a.b, b.b, accuracy: 0.012, "\(size) \(scale) \(x) \(y)")
                }
            }
        }
    }
}
