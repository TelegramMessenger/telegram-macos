import AppKit
import XCTest
@testable import PlatformMac

final class MacDisplayImageTests: XCTestCase {
    private let services = MacPlatform.makePlatformServices()
    private let p3 = CGColorSpace(name: CGColorSpace.displayP3)!

    private func icon(space: CGColorSpace = CGColorSpaceCreateDeviceRGB(), alpha: CGImageAlphaInfo = .premultipliedFirst) -> CGImage {
        let context = CGContext(data: nil, width: 24, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.clear(CGRect(x: 0, y: 0, width: 24, height: 20))
        context.setFillColor(CGColor(red: 0.95, green: 0.3, blue: 0.3, alpha: 1))
        context.fillEllipse(in: CGRect(x: 2.5, y: 2.5, width: 19, height: 15))
        context.setFillColor(CGColor(red: 0.2, green: 0.55, blue: 0.95, alpha: 0.5))
        context.fill(CGRect(x: 0, y: 0, width: 12, height: 20))
        return context.makeImage()!
    }

    private func pixels(_ image: CGImage, in space: CGColorSpace) -> [UInt8] {
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return [UInt8](context.makeImage()!.dataProvider!.data! as Data)
    }

    private func shown(_ image: AnyObject, in space: PlatformColorSpace) -> CGImage? {
        services.displayImage(image, in: space).map { $0 as! CGImage }
    }

    func testAnImageIsRedrawnWithTheSamePixelsAsColorMatching() throws {
        for alpha in [CGImageAlphaInfo.premultipliedFirst, .noneSkipFirst] {
            let source = icon(alpha: alpha), image = try XCTUnwrap(shown(source, in: .displayP3))
            XCTAssertTrue(CFEqual(image.colorSpace!, p3))
            XCTAssertEqual([image.width, image.height], [source.width, source.height])
            XCTAssertEqual(image.alphaInfo, alpha)
            XCTAssertEqual(pixels(image, in: p3), pixels(source, in: p3))
        }
    }

    func testADisplayProfileGivesTheSameImageAsItsName() throws {
        let source = icon(), profile = PlatformColorSpace.profile(try XCTUnwrap(p3.copyICCData()) as Data)
        XCTAssertEqual(pixels(try XCTUnwrap(shown(source, in: profile)), in: p3), pixels(source, in: p3))
        XCTAssertNil(shown(icon(space: p3), in: profile))
    }

    func testADeviceImageIsRetaggedAsSRGBWithoutRedrawing() throws {
        let source = icon(), image = try XCTUnwrap(shown(source, in: .sRGB)), srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        XCTAssertTrue(CFEqual(image.colorSpace!, srgb))
        XCTAssertTrue(image.dataProvider === source.dataProvider)
        XCTAssertEqual(pixels(image, in: srgb), pixels(source, in: srgb))
    }

    func testNothingIsRedrawnWhenTheImageFitsOrTheDisplayIsUnknown() {
        XCTAssertNil(shown(icon(space: p3), in: .displayP3))
        XCTAssertNil(shown(icon(), in: .named(CGColorSpace.genericGrayGamma2_2 as String)))
        XCTAssertNil(shown(icon(), in: .profile(Data([1]))))
        XCTAssertNil(shown(NSObject(), in: .displayP3))
    }
}
