#if os(Linux)
import Foundation
import BoundedInflateNative
import ImageDecodeCore
import ImageDecodeTransport
import PlatformServices
import Svg

enum PortableSvgNano {
    static func reply(to request: ImageDecodeRequest, workingSet: ImageDecodeWorkingSet) throws -> ImageDecodeReply? {
        let options = request.options
        guard request.hasValidOptions, options.format == .svgNano, options.svgSlots.isEmpty,
              options.frameIndex == 0, !options.probeOnly, !options.preserveSourceColorSpace, !options.preserveSourceBitDepth,
              request.source.count <= 16 * 1024 * 1024 else { return nil }
        let width = Int(ceil(options.outputSize.width * options.scale)), height = Int(ceil(options.outputSize.height * options.scale))
        guard max(width, height) <= options.maxPixelSize, ImageDecodeLimits.validOutput(width: width, height: height),
              width * height * 4 <= IsolatedInlineBulk.maximumBytes else { return nil }
        try workingSet.reserve(request.source.count)
        let data: Data
        if request.source.starts(with: [0x1f, 0x8b]) {
            let maximumInflatedBytes = 8 * 1024 * 1024
            try workingSet.reserve(request.source.count + 2 * (maximumInflatedBytes + 1) + 128 * 1024)
            guard let inflated = NativeBoundedInflate.decompress(request.source, format: .gzip, maximumOutputSize: maximumInflatedBytes) else { return nil }
            data = inflated
        } else {
            data = request.source
        }
        guard data.count <= 16 * 1024 * 1024 else { return nil }
        let parserBytes = ImageDecodeWorkingSet.svgParserBytes(inputBytes: data.count)
        try workingSet.reserve(parserBytes * 2 + width * height * 16)
        SvgSetWorkingMemoryLimit(UInt(parserBytes))
        defer { SvgSetWorkingMemoryLimit(0) }
        guard ImageDecodeSVGText.isValid(data),
              let image = createSvgImageNano(data, CGSize(width: width, height: height), nil),
              !SvgWorkingMemoryLimitExceeded(),
              ImageDecodeLimits.validPixels(width: image.width, height: image.height, rowBytes: image.bytesPerRow,
                                            byteCount: image.pixels.count, maximumPixelSize: options.maxPixelSize),
              image.pixels.count <= IsolatedInlineBulk.maximumBytes else { return nil }
        var reply = ImageDecodeReply(width: image.width, height: image.height)
        reply.type = "public.svg-image"
        (reply.pixelWidth, reply.pixelHeight, reply.rowBytes) = (image.width, image.height, image.bytesPerRow)
        reply.pixels = Data(image.pixels)
        return reply
    }
}
#endif
