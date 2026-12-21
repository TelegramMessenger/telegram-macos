import CoreGraphics
import XCTest

func makeChatTestImage(_ size: CGSize, gray: CGFloat? = nil, alpha: CGFloat = 1) throws -> CGImage {
    let bitmap = try XCTUnwrap(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    if let gray {
        bitmap.setFillColor(CGColor(gray: gray, alpha: alpha))
        bitmap.fill(CGRect(origin: .zero, size: size))
    }
    return try XCTUnwrap(bitmap.makeImage())
}
