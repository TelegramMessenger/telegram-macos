import Foundation
import BoundedInflateNative
import DocumentIcons
import ImageDecodeCore
import ImageDecodeTransport
import PlatformServices
import Svg

extension PortableImageDecodeService {
    static func svg(_ request: ImageDecodeRequest, workingSet: ImageDecodeWorkingSet, isCancelled: () -> Bool) throws -> ImageDecodeReply? {
        let options = request.options
        guard options.svgSlots.isEmpty, request.source.count <= 16 * 1024 * 1024, !isCancelled() else { return nil }
        if options.format == .svgNano, options.frameIndex != 0 || options.probeOnly || options.preserveSourceColorSpace || options.preserveSourceBitDepth { return nil }
        try workingSet.reserve(request.source.count)
        let data: Data
        if request.source.starts(with: [0x1f, 0x8b]) {
            let maximumInflatedBytes = 8 * 1024 * 1024
            try workingSet.reserve(request.source.count + 2 * (maximumInflatedBytes + 1) + 128 * 1024)
            guard let inflated = NativeBoundedInflate.decompress(request.source, format: .gzip, maximumOutputSize: maximumInflatedBytes) else { return nil }
            data = inflated
        } else {
            guard isSVGMarkup(request.source) else { return nil }
            data = request.source
        }
        let parserBytes = ImageDecodeWorkingSet.svgParserBytes(inputBytes: data.count)
        try workingSet.reserve(parserBytes * 2)
        SvgSetWorkingMemoryLimit(UInt(parserBytes))
        defer { SvgSetWorkingMemoryLimit(0) }
        guard ImageDecodeSVGText.isValid(data), !isCancelled() else { return nil }
        let width: Int, height: Int, draw: () -> SvgImage?
        var reply: ImageDecodeReply
        if options.format == .automatic {
            guard let vector = SvgColorPicture(data, fonts: PortableFonts.fonts), !isCancelled(), !SvgWorkingMemoryLimitExceeded(),
                  let w = Int(exactly: vector.size.width.rounded(.up)), let h = Int(exactly: vector.size.height.rounded(.up)),
                  let maximum = ImageDecodeLimits.thumbnailMaximum(width: w, height: h, requested: options.maxPixelSize) else { return nil }
            reply = described("public.svg-image", width: w, height: h, orientation: 1)
            if options.probeOnly { return reply }
            let side = max(vector.size.width, vector.size.height)
            let scale = side > CGFloat(maximum) ? (CGFloat(maximum) / side).nextDown : 1
            width = Int(ceil(vector.size.width * scale))
            height = Int(ceil(vector.size.height * scale))
            draw = { vector.image(scale: scale) }
        } else {
            width = Int(ceil(options.outputSize.width * options.scale))
            height = Int(ceil(options.outputSize.height * options.scale))
            reply = ImageDecodeReply(width: width, height: height)
            reply.type = "public.svg-image"
            draw = { createSvgImageNano(data, CGSize(width: width, height: height), nil) }
        }
        guard max(width, height) <= options.maxPixelSize, ImageDecodeLimits.validOutput(width: width, height: height),
              width * height * 4 <= IsolatedInlineBulk.maximumBytes, !isCancelled() else { return nil }
        try workingSet.reserve(width * height * 16)
        guard let image = draw(), !SvgWorkingMemoryLimitExceeded(), !isCancelled(),
              ImageDecodeLimits.validPixels(width: image.width, height: image.height, rowBytes: image.bytesPerRow,
                                            byteCount: image.pixels.count, maximumPixelSize: options.maxPixelSize),
              image.pixels.count <= IsolatedInlineBulk.maximumBytes else { return nil }
        reply.namedColorSpace = options.preserveSourceColorSpace ? ImageDecodeNamedColorSpace.sRGB.rawValue : nil
        (reply.pixelWidth, reply.pixelHeight, reply.rowBytes) = (image.width, image.height, image.bytesPerRow)
        reply.pixels = Data(image.pixels)
        return reply
    }
}
