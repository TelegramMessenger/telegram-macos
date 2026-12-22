import AppKit
import XCTest
@testable import QrStudioUI

final class QrStudioExportSceneTests: XCTestCase {
    private let size = CGSize(width: 400, height: 600)
    private let screenCard = CGRect(x: 150, y: 250, width: 100, height: 100)

    private func solid(_ color: CGColor) throws -> CGImage {
        try XCTUnwrap(qrStudioBitmapImage(width: 100, height: 100) { context in
            context.setFillColor(color)
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        })
    }

    private func export(_ background: QrStudioExportScene.Background) throws -> NSBitmapImageRep {
        let scene = QrStudioExportScene(background: background, card: try solid(.white), screenSize: size, screenCard: screenCard, isLight: true)
        return NSBitmapImageRep(cgImage: try XCTUnwrap(qrStudioExportImage(scene, canvas: .screen(size: size, scale: 2))))
    }

    private func red(_ image: NSBitmapImageRep, _ x: Int, _ y: Int) throws -> CGFloat {
        try XCTUnwrap(image.colorAt(x: x * 2, y: y * 2)).redComponent
    }

    func testStickersLandOnTheirPointsAndFadeAtTheEdge() throws {
        let sticker = QrStudioExportSticker(frames: [try solid(CGColor(red: 1, green: 0, blue: 0, alpha: 1))], period: 0)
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

    func testTemporaryImageWritesJPEGWithRequestedName() throws {
        let name = "qr-code-\(UUID().uuidString).jpg"
        let url = try XCTUnwrap(qrStudioWriteTemporaryImage(try solid(.white), name: name))
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(url.lastPathComponent, name)
        let data = try Data(contentsOf: url)
        XCTAssertTrue(data.starts(with: [0xff, 0xd8, 0xff]))
        XCTAssertTrue(data.suffix(2).elementsEqual([0xff, 0xd9]))
    }

    func testCardCastsItsShadowDownwards() throws {
        let image = try export(.image(try solid(CGColor(gray: 0.5, alpha: 1))))
        let above = try red(image, 200, Int(screenCard.minY) - 8)
        let below = try red(image, 200, Int(screenCard.maxY) + 8)
        let far = try red(image, 200, 40)
        XCTAssertLessThan(below, above - 0.01)
        XCTAssertLessThan(below, far - 0.02)
    }
}
