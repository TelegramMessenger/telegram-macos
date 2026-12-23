import CanvasMetrics
import CoreGraphics
import XCTest
@testable import ImageCanvasUI

final class EditImageCanvasBlurTests: XCTestCase {
    private func image(width: Int, height: Int) throws -> CGImage {
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        var values: [Float] = []
        for y in 0 ..< height {
            for x in 0 ..< width {
                let impulse: Float = x == width / 2 && y == height / 2 ? 1 : 0
                let edge: Float = x < width / 2 ? 0.75 : 0.1
                let texture = Float((x * 7 + y * 13) % 17) / 16
                values += [impulse, edge, texture, 1]
            }
        }
        let bytes = values.flatMap { value -> [UInt8] in (0 ..< 4).map { UInt8(truncatingIfNeeded: value.bitPattern >> UInt32($0 * 8)) } }
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        return try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: width * 16, space: space, bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    func testBlurredImageHoldsTheBlurredPixels() throws {
        for sigma in [0.5, 2, 8] {
            for (width, height) in [(1, 1), (33, 1), (1, 33), (64, 40)] {
                let source = try image(width: width, height: height)
                let pixels = try XCTUnwrap(editImageCanvasFloatPixels(source))
                let blurred = try XCTUnwrap(editImageCanvasGaussianBlur(source, sigma: sigma))
                XCTAssertEqual([blurred.width, blurred.height], [width, height])
                XCTAssertEqual(blurred.colorSpace, source.colorSpace)
                XCTAssertEqual(editImageCanvasFloatPixels(blurred), GaussianBlur(sigma: sigma)?.apply(to: pixels, width: width, height: height), "sigma \(sigma) at \(width)x\(height)")
            }
        }
    }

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
        let source = try XCTUnwrap(editImageCanvasGenerateImage(size, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) { size, context in
            context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(origin: .zero, size: size))
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: size.width / 2, height: size.height))
        })
        let blurred = try XCTUnwrap(editImageCanvasBlurredImage(source, size: size, colorSpace: source.colorSpace))
        let touch = EditImageDrawTouch(action: .blurAll, lines: [], canvasSize: size, color: .black, width: 1)
        let xs = [8, 56, 60, 68, 72, 120]
        let single = try XCTUnwrap(editImageCanvasPaintBuffer([touch], size: size, scale: 1, blur: blurred))
        let double = try XCTUnwrap(editImageCanvasPaintBuffer([touch], size: size, scale: 2, blur: blurred))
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

    func testInvalidSigmaProducesNoImage() throws {
        let source = try image(width: 4, height: 4)
        XCTAssertNil(editImageCanvasGaussianBlur(source, sigma: 0))
    }
}
