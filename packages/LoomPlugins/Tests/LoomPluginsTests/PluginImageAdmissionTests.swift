import CoreGraphics
import Foundation
import LoomCore
@testable import LoomPlugins
import LoomUI
import XCTest

final class PluginImageAdmissionTests: XCTestCase {
    func testWarmPluginImageDeliveryAvoidsDecoderAndRetainsPixelBudget() throws {
        guard LoomPlatform.supportsUntrustedContent else { throw XCTSkip("Plugins require macOS 10.15") }
        let previous = LoomPluginImageDecoding.isolatedDecode
        defer { LoomPluginImageDecoding.isolatedDecode = previous }
        let side = LoomPluginLimits.assetImagePixelDimension
        XCTAssertEqual(side * side, LoomPluginLimits.imagePixelsPerView)
        let context = try XCTUnwrap(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let pngHeader = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        var requests = 0
        var reply: ((CGImage?) -> Void)?
        LoomPluginImageDecoding.isolatedDecode = { bytes, kind, completion in
            XCTAssertEqual(bytes, pngHeader)
            XCTAssertEqual(kind, .png)
            requests += 1
            reply = completion
            return LoomImageRequest {}
        }
        let source = LoomPluginImages(files: ["assets/a.png": pngHeader, "assets/b.png": pngHeader])
        var result: CGImage?
        let request = source.loadImage("a.png", size: CGSize(width: 24, height: 24), scale: 1) { result = $0; XCTAssertFalse($1) }
        XCTAssertNotNil(request)
        XCTAssertNil(result)
        reply?(image)
        XCTAssertTrue(result === image)
        result = nil
        XCTAssertNil(source.loadImage("a.png", size: .zero, scale: 1) { result = $0; XCTAssertFalse($1) })
        XCTAssertTrue(result === image)
        XCTAssertNil(source.loadImage("b.png", size: .zero, scale: 1) { XCTAssertNil($0); XCTAssertFalse($1) })
        XCTAssertEqual(requests, 1)
    }
}
