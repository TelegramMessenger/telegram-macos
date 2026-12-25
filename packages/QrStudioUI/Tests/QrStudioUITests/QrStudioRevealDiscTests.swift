import Foundation
import XCTest
@testable import QrStudioUI

final class QrStudioRevealDiscTests: XCTestCase {
    func testCachedRevealDiscKeepsTheOriginalAlphaProfile() throws {
        let image = try XCTUnwrap(qrStudioRevealDiscImage)
        XCTAssertTrue(qrStudioRevealDiscImage === image)
        var isBGRA = true
        #if canImport(CoreGraphics)
        isBGRA = image.bitsPerPixel == 32 && image.bitsPerComponent == 8 && image.alphaInfo == .premultipliedFirst
            && image.bitmapInfo.intersection(.byteOrderMask) == .byteOrder32Little
        #endif
        guard image.width == 128, image.height == 128, isBGRA else {
            XCTFail("Unexpected reveal disc bitmap format")
            return
        }
        let pixels = try XCTUnwrap(image.qrStudioTestBytes)
        guard image.bytesPerRow >= 512, pixels.count >= image.bytesPerRow * 128 else { XCTFail("Incomplete bitmap"); return }
        for (x, y) in [(64, 64), (109, 64), (119, 64), (64, 119), (8, 64), (127, 64), (0, 0)] {
            let radius = hypot(Double(x) + 0.5 - 64, Double(y) + 0.5 - 64) / 64
            let alpha = 1 - min(1, max(0, (radius - 0.72) / 0.28))
            let actual = Int(pixels[y * image.bytesPerRow + x * 4 + 3])
            XCTAssertLessThanOrEqual(abs(actual - Int((alpha * 255).rounded())), 3, "\(x),\(y)")
        }
    }
}
