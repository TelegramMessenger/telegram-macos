import LoomApp
import XCTest
@testable import ImageCanvasUI

final class EditImageCanvasBlurTests: XCTestCase {
    private func reds(_ image: LoomPixelImage, y: Int, xs: [Int]) throws -> [Int] {
        #if os(macOS)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let copy = try XCTUnwrap(context.makeImage())
        let bytes = [UInt8](try XCTUnwrap(copy.dataProvider?.data as Data?)), row = copy.bytesPerRow
        #else
        let bytes = [UInt8](try XCTUnwrap(PlatformImage(image).pixels).premultipliedRGBA), row = image.width * 4
        #endif
        return xs.map { Int(bytes[y * row + $0 * 4]) }
    }

    func testPreviewShowsTheSameBlurAtTwoScales() throws {
        try skipWithoutCanvasPainter()
        let size = CGSize(width: 128, height: 64)
        let source = try canvasBitmap(128, 64, space: canvasSRGB, [([0, 0, 0], CGRect(origin: .zero, size: size)), ([1, 1, 1], CGRect(x: 0, y: 0, width: 64, height: 64))])
        let blurred = try XCTUnwrap(editImageCanvasBlurredImage(source))
        let touch = EditImageDrawTouch(action: .blurAll, lines: [], canvasSize: size, color: .black, width: 1)
        let xs = [8, 56, 60, 68, 72, 120]
        let single = try XCTUnwrap(EditImageCanvasPaint.image([touch], size: size, scale: 1, blur: blurred))
        let double = try XCTUnwrap(EditImageCanvasPaint.image([touch], size: size, scale: 2, blur: blurred))
        XCTAssertEqual([single.width, single.height, double.width, double.height], [128, 64, 256, 128])
        let small = try reds(single, y: 32, xs: xs)
        let large = try reds(double, y: 64, xs: xs.map { $0 * 2 })
        for row in [small, large] {
            XCTAssertEqual(row, row.sorted(by: >))
            XCTAssertGreaterThan(row[0], 250)
            XCTAssertLessThan(row[5], 5)
            XCTAssertTrue((150 ... 250).contains(row[2]) && (50 ... 200).contains(row[3]), "The edge must be soft: \(row)")
        }
        for (one, two) in zip(small, large) {
            XCTAssertLessThanOrEqual(abs(one - two), 12, "\(small) and \(large)")
        }
        XCTAssertNotNil(editImageCanvasAsset(EditImageCanvasEntity(content: .weather(EditImageCanvasWeather(emoji: "\u{1F324}", temperature: 18)), position: .zero, referenceSize: size), cache: EditImageCanvasTextLayoutCache(), frame: nil, scale: 1))
        let dots = Array(repeating: EditImageDrawTouch(action: .draw, lines: [.zero, CGPoint(x: 1, y: 1)], canvasSize: size, color: .black, width: 1), count: 32)
        XCTAssertEqual(try reds(XCTUnwrap(EditImageCanvasPaint.image([touch] + dots, size: size, scale: 1, blur: blurred)), y: 32, xs: xs), small)
    }

    func testTextExportsFromABackgroundQueue() throws {
        try skipWithoutCanvasPainter()
        let size = CGSize(width: 240, height: 160)
        let source = try canvasBitmap(240, 160, space: canvasSRGB)
        let text = EditImageCanvasEntity.Text(string: "Hello", style: .filled, font: EditImageCanvasEntity.TextFont.allCases[0], alignment: .center, color: .white, fontSize: 0.2, width: 200)
        let entity = EditImageCanvasEntity(id: 1, content: .text(text), position: CGPoint(x: 120, y: 80), referenceSize: size)
        let done = expectation(description: "export")
        var exported: LoomPixelImage?
        DispatchQueue(label: "canvas.export").async {
            exported = EditedImageData(originalUrl: URL(fileURLWithPath: "/"), entities: [entity]).composed(source)
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        XCTAssertTrue(try reds(XCTUnwrap(exported), y: 80, xs: Array(60 ..< 180)).contains { $0 > 200 })
    }

    func testAnExportedPhotoKeepsItsDrawingCaptionStickerAndBlur() throws {
        try skipWithoutCanvasPainter()
        let size = CGSize(width: 200, height: 200)
        let photo = try canvasBitmap(200, 200, space: canvasSRGB, [([0, 0, 1], CGRect(origin: .zero, size: size)), ([1, 1, 1], CGRect(x: 0, y: 0, width: 100, height: 40))])
        let stroke = EditImageDrawTouch(action: .draw, lines: [CGPoint(x: 20, y: 80), CGPoint(x: 180, y: 80)], canvasSize: size, color: PlatformColor(red: 1, green: 0, blue: 0), width: 10)
        let blur = EditImageDrawTouch(action: .blurAll, lines: [], canvasSize: size, color: .black, width: 1)
        let text = EditImageCanvasEntity.Text(string: "Hello", style: .regular, font: EditImageCanvasEntity.TextFont.allCases[0], alignment: .center, color: .white, fontSize: 0.15, width: 180)
        let sticker = EditImageCanvasEntity.Sticker(image: try canvasBitmap(20, 20, space: canvasSRGB, [([0, 1, 0], CGRect(x: 0, y: 0, width: 20, height: 20))]), baseSize: CGSize(width: 30, height: 30), fileId: nil)
        let entities = [EditImageCanvasEntity(id: 1, content: .text(text), position: CGPoint(x: 100, y: 120), referenceSize: size),
                        EditImageCanvasEntity(id: 2, content: .sticker(sticker), position: CGPoint(x: 100, y: 170), referenceSize: size)]
        let exported = try XCTUnwrap(EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), paintings: [blur, stroke], entities: entities).composed(photo))
        let bitmap = CanvasBitmap(cgImage: exported)
        let color = { (x: Int, y: Int) -> [CGFloat] in bitmap.colorAt(x: x, y: y).map { [$0.redComponent, $0.greenComponent, $0.blueComponent] } ?? [] }
        let drawn = color(100, 80), stuck = color(100, 170), edge = color(98, 15)
        XCTAssertTrue(drawn[0] > 0.9 && drawn[2] < 0.1, "\(drawn)")
        XCTAssertTrue(stuck[1] > 0.9 && stuck[2] < 0.1, "\(stuck)")
        XCTAssertTrue((0.2 ... 0.98).contains(edge[0]), "\(edge)")
        XCTAssertTrue((100 ..< 140).contains { y in (40 ..< 160).contains { color($0, y)[0] > 0.8 } })
    }
}
