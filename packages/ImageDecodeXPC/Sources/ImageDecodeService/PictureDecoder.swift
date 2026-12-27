import Foundation
import ImageDecodeCore
import ImageDecodeTransport
import LoomMediaNative
import PlatformServices

enum PictureDecoder {
    static let maximumPixels = 1 << 24

    private static func read(_ source: [UInt8], pixelCount: Int) -> (pixels: [UInt8], width: Int, height: Int)? {
        var pixels = [UInt8](repeating: 0, count: pixelCount * 4), width: UInt32 = 0, height: UInt32 = 0
        guard loom_picture_decode(source, source.count, &pixels, pixels.count, &width, &height) else { return nil }
        pixels.removeLast(pixels.count - Int(width) * Int(height) * 4)
        return (pixels, Int(width), Int(height))
    }

    static func packedJPEG(_ source: [UInt8], width: Int, height: Int) -> [UInt8]? {
        guard let picture = read(source, pixelCount: width * height), (picture.width, picture.height) == (width, height) else { return nil }
        return picture.pixels
    }

    static func decode(_ source: [UInt8], pixelCount: Int, maximumSide: Int) -> PlatformImage? {
        guard let (pixels, width, height) = read(source, pixelCount: pixelCount) else { return nil }
        return picture(pixels, width: width, height: height, maximumSide: maximumSide)
    }

    static func picture(_ pixels: [UInt8], width: Int, height: Int, maximumSide: Int) -> PlatformImage? {
        shrunk(pixels, width: width, height: height, to: ImageDecodeLimits.scaledSize(width: width, height: height, maximum: maximumSide))
    }

    private static func shrunk(_ pixels: [UInt8], width: Int, height: Int, to size: (width: Int, height: Int)) -> PlatformImage? {
        guard size != (width, height) else { return PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(pixels))) }
        var output = [UInt8](repeating: 0, count: size.width * size.height * 4)
        guard loom_picture_shrink(pixels, pixels.count, UInt32(width), UInt32(height), &output, output.count, UInt32(size.width), UInt32(size.height)) else { return nil }
        return PlatformImage(width: size.width, height: size.height, pixels: PlatformPixels(premultipliedRGBA: Data(output)))
    }
}
