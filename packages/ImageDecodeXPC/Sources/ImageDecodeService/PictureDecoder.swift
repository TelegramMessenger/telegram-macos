import Foundation
import LoomMediaNative
import PlatformServices

enum PictureDecoder {
    static let maximumPixels = 1 << 24

    static func decode(_ source: [UInt8], pixelCount: Int, maximumSide: Int) -> PlatformImage? {
        var pixels = [UInt8](repeating: 0, count: pixelCount * 4), width: UInt32 = 0, height: UInt32 = 0
        guard loom_picture_read(source, source.count, &pixels, pixels.count, &width, &height) else { return nil }
        let rgba = PlatformPixels(premultipliedRGBA: Data(pixels.prefix(Int(width) * Int(height) * 4))), ratio = min(1, Double(maximumSide) / Double(max(width, height)))
        return PlatformImage(width: Int(width), height: Int(height), pixels: rgba)?.resized(width: max(1, Int(Double(width) * ratio)), height: max(1, Int(Double(height) * ratio)))
    }
}
