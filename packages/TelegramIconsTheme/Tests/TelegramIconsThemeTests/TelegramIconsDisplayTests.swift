import XCTest
import AppKit
@testable import TelegramIconsTheme

final class TelegramIconsDisplayTests: XCTestCase {
    private let p3 = CGColorSpace(name: CGColorSpace.displayP3)!

    override func tearDown() {
        TelegramIconsDisplay.setColorSpace(nil)
        super.tearDown()
    }

    private func icon(space: CGColorSpace = CGColorSpaceCreateDeviceRGB(), width: Int = 24, height: Int = 20) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0.95, green: 0.3, blue: 0.3, alpha: 1))
        context.fillEllipse(in: CGRect(x: 2.5, y: 2.5, width: CGFloat(width) - 5, height: CGFloat(height) - 5))
        context.setFillColor(CGColor(red: 0.2, green: 0.55, blue: 0.95, alpha: 0.5))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        return context.makeImage()!
    }

    private func pixels(_ image: CGImage, in space: CGColorSpace) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return bytes
    }

    func testWithoutDisplayColorSpaceTheImageIsReturnedAsIs() {
        let source = icon()
        XCTAssertTrue(TelegramIconsDisplay.prepare(source) === source)
    }

    func testImageIsRedrawnInTheDisplayColorSpaceWithTheSamePixelsAsColorMatching() {
        TelegramIconsDisplay.setColorSpace(p3)
        let source = icon()
        let prepared = TelegramIconsDisplay.prepare(source)
        XCTAssertFalse(prepared === source)
        XCTAssertTrue(CFEqual(prepared.colorSpace!, p3))
        XCTAssertEqual(prepared.width, source.width)
        XCTAssertEqual(prepared.height, source.height)
        XCTAssertEqual(pixels(prepared, in: p3), pixels(source, in: p3))
    }

    func testImageAlreadyInTheDisplayColorSpaceIsNotCopied() {
        TelegramIconsDisplay.setColorSpace(p3)
        let source = icon(space: p3)
        XCTAssertTrue(TelegramIconsDisplay.prepare(source) === source)
    }

    func testDeviceImageIsRetaggedAsSRGBWithoutRedrawing() {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        TelegramIconsDisplay.setColorSpace(srgb)
        let source = icon()
        let prepared = TelegramIconsDisplay.prepare(source)
        XCTAssertTrue(CFEqual(prepared.colorSpace!, srgb))
        XCTAssertTrue(prepared.dataProvider === source.dataProvider)
        XCTAssertEqual(pixels(prepared, in: srgb), pixels(source, in: srgb))
    }

    func testNonRGBColorSpaceIsIgnored() {
        TelegramIconsDisplay.setColorSpace(CGColorSpaceCreateDeviceGray())
        let source = icon()
        XCTAssertTrue(TelegramIconsDisplay.prepare(source) === source)
    }

    func testOpaqueImageStaysOpaque() {
        TelegramIconsDisplay.setColorSpace(p3)
        let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.setFillColor(CGColor(red: 0.3, green: 0.6, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let source = context.makeImage()!
        let prepared = TelegramIconsDisplay.prepare(source)
        XCTAssertTrue(CFEqual(prepared.colorSpace!, p3))
        XCTAssertEqual(prepared.alphaInfo, .noneSkipFirst)
        XCTAssertEqual(pixels(prepared, in: p3), pixels(source, in: p3))
    }

    func testInsetsAreKept() {
        TelegramIconsDisplay.setColorSpace(p3)
        let insets = NSEdgeInsets(top: 1, left: 2, bottom: 3, right: 4)
        let prepared = TelegramIconsDisplay.prepare((icon(), insets))
        XCTAssertTrue(CFEqual(prepared.0.colorSpace!, p3))
        XCTAssertEqual(prepared.1.top, 1)
        XCTAssertEqual(prepared.1.left, 2)
        XCTAssertEqual(prepared.1.bottom, 3)
        XCTAssertEqual(prepared.1.right, 4)
    }
}
