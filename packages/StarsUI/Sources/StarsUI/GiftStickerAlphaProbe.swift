import CoreGraphics
import Foundation

enum GiftStickerAlphaProbe {
    static func drawsSomething(_ image: CGImage) -> Bool {
        let side = 16
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return true }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let drawn = context.makeImage(), drawn.bytesPerRow == side * 4, let data = drawn.dataProvider?.data as Data? else { return true }
        let pixels = [UInt8](data.prefix(side * side * 4))
        return stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] > 0 }
    }
}
