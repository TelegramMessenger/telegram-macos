import Foundation
import LoomMediaNative
import PlatformServices

enum PictureDecoder {
    static let maximumPixels = 1 << 24

    private static func read(_ source: [UInt8], pixelCount: Int) -> (pixels: ArraySlice<UInt8>, width: Int, height: Int)? {
        var pixels = [UInt8](repeating: 0, count: pixelCount * 4), width: UInt32 = 0, height: UInt32 = 0
        guard loom_picture_read(source, source.count, &pixels, pixels.count, &width, &height) else { return nil }
        return (pixels.prefix(Int(width) * Int(height) * 4), Int(width), Int(height))
    }

    static func packedJPEG(_ source: [UInt8], width: Int, height: Int) -> [UInt8]? {
        guard let picture = read(source, pixelCount: width * height), (picture.width, picture.height) == (width, height) else { return nil }
        return Array(picture.pixels)
    }

    static func decode(_ source: [UInt8], pixelCount: Int, maximumSide: Int) -> PlatformImage? {
        guard let (pixels, width, height) = read(source, pixelCount: pixelCount) else { return nil }
        return picture(Data(pixels), width: width, height: height, maximumSide: maximumSide)
    }

    static func picture(_ pixels: Data, width: Int, height: Int, maximumSide: Int) -> PlatformImage? {
        let ratio = min(1, Double(maximumSide) / Double(max(width, height)))
        return PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: pixels))?
            .resized(width: max(1, Int(Double(width) * ratio)), height: max(1, Int(Double(height) * ratio)))
    }
}
