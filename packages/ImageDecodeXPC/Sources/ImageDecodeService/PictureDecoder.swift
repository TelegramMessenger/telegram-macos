import Foundation
import ImageDecodeCore
import ImageDecodeTransport
import LoomMediaNative
import PlatformServices

enum PictureDecoder {
    static let maximumPixels = 1 << 24

    static func validDimensions(width: Int, height: Int) -> Bool {
        let (pixelCount, overflow) = width.multipliedReportingOverflow(by: height)
        return !overflow && ImageDecodeLimits.validSource(width: width, height: height) && pixelCount <= maximumPixels
    }

    static func decodeThumbnail(
        width: Int,
        height: Int,
        dataBytes: Int,
        extraBytes: Int = 0,
        requested: Int,
        workingSet: ImageDecodeWorkingSet,
        isCancelled: () -> Bool,
        pixels: () -> [UInt8]?
    ) throws -> PlatformImage? {
        guard !isCancelled(), let maximum = ImageDecodeLimits.thumbnailMaximum(width: width, height: height, requested: requested) else { return nil }
        let side = max(width, height)
        let outputWidth = max(1, Int(Int64(width) * Int64(maximum) / Int64(side)))
        let outputHeight = max(1, Int(Int64(height) * Int64(maximum) / Int64(side)))
        guard ImageDecodeLimits.validOutput(width: outputWidth, height: outputHeight) else { return nil }
        let (srcBytes, o1) = (width * height).multipliedReportingOverflow(by: 20)
        let (dstBytes, o2) = (outputWidth * outputHeight).multipliedReportingOverflow(by: 4)
        let (t1, o3) = dataBytes.addingReportingOverflow(srcBytes)
        let (t2, o4) = t1.addingReportingOverflow(dstBytes)
        let (total, o5) = t2.addingReportingOverflow(extraBytes)
        guard !o1, !o2, !o3, !o4, !o5 else { return nil }
        try workingSet.reserve(total)
        guard let decoded = pixels(), !isCancelled() else { return nil }
        return shrunk(decoded, width: width, height: height, to: (outputWidth, outputHeight))
    }

    private static func read(_ source: [UInt8], pixelCount: Int) -> (pixels: [UInt8], width: Int, height: Int)? {
        var pixels = [UInt8](repeating: 0, count: pixelCount * 4), width: UInt32 = 0, height: UInt32 = 0
        guard loom_picture_read(source, source.count, &pixels, pixels.count, &width, &height) else { return nil }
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
