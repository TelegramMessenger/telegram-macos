import CoreGraphics
import XCTest
@testable import ImageCanvasUI

final class EditImageCanvasBlurTests: XCTestCase {
    private func reds(_ image: CGImage, y: Int, xs: [Int]) throws -> [Int] {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let copy = try XCTUnwrap(context.makeImage())
        let bytes = [UInt8](try XCTUnwrap(copy.dataProvider?.data as Data?))
        return xs.map { Int(bytes[y * copy.bytesPerRow + $0 * 4]) }
    }

    func testPreviewShowsTheSameBlurAtTwoScales() throws {
        let size = CGSize(width: 128, height: 64)
        let context = try XCTUnwrap(CGContext(data: nil, width: 128, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: size.width / 2, height: size.height))
        let source = try XCTUnwrap(context.makeImage())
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
    }

    func testTextExportsFromABackgroundQueue() throws {
        let size = CGSize(width: 240, height: 160)
        let context = try XCTUnwrap(CGContext(data: nil, width: 240, height: 160, bitsPerComponent: 8, bytesPerRow: 0, space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let source = try XCTUnwrap(context.makeImage())
        let text = EditImageCanvasEntity.Text(string: "Hello", style: .filled, font: EditImageCanvasEntity.TextFont.allCases[0], alignment: .center, color: .white, fontSize: 0.2, width: 200)
        let entity = EditImageCanvasEntity(id: 1, content: .text(text), position: CGPoint(x: 120, y: 80), referenceSize: size)
        let done = expectation(description: "export")
        var exported: CGImage?
        DispatchQueue(label: "canvas.export").async {
            exported = EditedImageData(originalUrl: URL(fileURLWithPath: "/"), entities: [entity]).composed(source)
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        XCTAssertTrue(try reds(XCTUnwrap(exported), y: 80, xs: Array(60 ..< 180)).contains { $0 > 200 })
    }
}
