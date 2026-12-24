import Foundation
import LoomCore
import LoomUI
import TelegramTheme

#if canImport(CoreGraphics)
extension LoomPixelImage {
    var isOpaque: Bool { [.none, .noneSkipFirst, .noneSkipLast].contains(alphaInfo) }
    var hasFloatComponents: Bool { bitmapInfo.contains(.floatComponents) }
    var isByteRGBA: Bool { isByteRGB && [.first, .last, .premultipliedFirst, .premultipliedLast].contains(alphaInfo) }
    var isDeviceBGRA: Bool { colorSpace.map { CFEqual($0, deviceColorSpace) } == true && bitsPerComponent == 8 && bitmapInfo == CGBitmapInfo(rawValue: LoomBitmap.bgra) }
    var isByteRGB: Bool { bitsPerComponent == 8 && bitsPerPixel == 32 && colorSpace != nil }

    var bytes: [UInt8]? {
        guard isByteRGB, let data = dataProvider?.data as Data?, height <= data.count / bytesPerRow else { return nil }
        return Array(data.prefix(bytesPerRow * height))
    }

    func replacing(_ bytes: [UInt8]) -> LoomPixelImage? {
        guard let colorSpace, let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return LoomPixelImage(width: width, height: height, bitsPerComponent: bitsPerComponent, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: colorSpace,
                              bitmapInfo: bitmapInfo, provider: provider, decode: nil, shouldInterpolate: shouldInterpolate, intent: renderingIntent)
    }
}
#else
extension LoomPixelImage {
    var isOpaque: Bool { !stride(from: 3, to: pixels.count, by: 4).contains { $0 % bytesPerRow < width * 4 && pixels[$0] < 255 } }
    var utType: String? { nil }
    var hasFloatComponents: Bool { false }
    var isByteRGB: Bool { true }
    var isByteRGBA: Bool { true }
    var isDeviceBGRA: Bool { true }
    var bytes: [UInt8]? { Array(pixels.prefix(bytesPerRow * height)) }
    func replacing(_ bytes: [UInt8]) -> LoomPixelImage? { LoomPixelImage(width: width, height: height, bytesPerRow: bytesPerRow, pixels: bytes) }
}
#endif

extension LoomPixelImage {
    func redrawn(_ size: CGSize) -> LoomPixelImage? {
        var drawing = LoomPictureDrawing(size: size, space: deviceColorSpace)
        drawing.draw(self, in: drawing.bounds)
        return drawing.image()
    }
}
