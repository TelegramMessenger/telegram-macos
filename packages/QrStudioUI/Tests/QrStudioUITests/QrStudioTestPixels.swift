import Foundation
import LoomCore
import XCTest

extension LoomPixelImage {
    var qrStudioTestBytes: Data? {
        #if canImport(CoreGraphics)
        guard let data = dataProvider?.data else { return nil }
        return data as Data
        #else
        return Data(pixels)
        #endif
    }
}

struct QrStudioTestPixel {
    let r: CGFloat
    let g: CGFloat
    let b: CGFloat
    let a: CGFloat
}

func qrStudioTestPixel(_ image: LoomPixelImage, _ x: Int, _ y: Int) throws -> QrStudioTestPixel {
    let data = try XCTUnwrap(image.qrStudioTestBytes)
    let offset = y * image.bytesPerRow + x * 4
    XCTAssertLessThanOrEqual(offset + 4, data.count)
    let alpha = CGFloat(data[offset + 3]) / 255
    let divisor = max(alpha, 1.0 / 255)
    return QrStudioTestPixel(
        r: min(1, CGFloat(data[offset + 2]) / 255 / divisor),
        g: min(1, CGFloat(data[offset + 1]) / 255 / divisor),
        b: min(1, CGFloat(data[offset]) / 255 / divisor),
        a: alpha)
}
