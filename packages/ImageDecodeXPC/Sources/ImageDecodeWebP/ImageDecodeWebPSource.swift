import Foundation
import ImageDecodeCore
import ImageDecodeValidation
import ImageDecodeWebPNative

public final class ImageDecodeWebPSource {
    public let width: Int
    public let height: Int
    public let frameCount: Int
    private let decoder: OpaquePointer

    public init?(data: Data, workingSet: ImageDecodeWorkingSet) throws {
        guard !data.isEmpty, data.count <= ImageDecodeLimits.maximumInputBytes else { return nil }
        try workingSet.reserve(data.count * 2 + ImageDecodeWorkingSet.parserBytes(inputBytes: data.count, type: nil))
        guard let decoder = ImageDecodeWebPDecoderCreateCopy([UInt8](data), data.count) else { return nil }
        self.decoder = decoder
        width = ImageDecodeWebPDecoderWidth(decoder)
        height = ImageDecodeWebPDecoderHeight(decoder)
        frameCount = ImageDecodeWebPDecoderFrameCount(decoder)
        guard ImageDecodeLimits.validOutput(width: width, height: height), ImageDecodeLimits.validFrameCount(frameCount) else { return nil }
    }

    deinit {
        ImageDecodeWebPDecoderRelease(decoder)
    }

    public var allocationLimitExceeded: Bool {
        return ImageDecodeWebPDecoderAllocationLimitExceeded(decoder)
    }

    public func duration(at index: Int) -> TimeInterval? {
        guard ImageDecodeLimits.validFrame(index, count: frameCount) else { return nil }
        return ImageDecodeWebPDecoderFrameDuration(decoder, index)
    }

    public func premultipliedBGRA(at index: Int, workingSet: ImageDecodeWorkingSet) throws -> [UInt8]? {
        guard ImageDecodeLimits.validFrame(index, count: frameCount) else { return nil }
        try workingSet.reserve(ImageDecodeWorkingSet.raster(width: width, height: height, webP: true).bytes)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard ImageDecodeWebPDecoderCopyFrame(decoder, index, &pixels, pixels.count) else { return nil }
        return pixels
    }
}
