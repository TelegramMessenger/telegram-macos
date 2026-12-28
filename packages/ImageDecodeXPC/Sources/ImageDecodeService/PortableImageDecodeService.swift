import DocumentIcons
#if os(Windows)
import DocumentWindowsPDFNative
#endif
import Foundation
import ImageDecodeCore
import ImageDecodeHEIF
#if canImport(ImageDecodeHEIFTiles)
import ImageDecodeHEIFTiles
#endif
import ImageDecodeTIFF
import ImageDecodeTransport
import IsolatedProcess
import PlatformServices
import Svg

extension ImageDecodeTransport.ImageDecodeOptions: ImageDecodeCore.ImageDecodeSessionOptions {}

@_cdecl("isolated_helper_main")
public func runImageDecodeHelper() {
    PortableFonts.prepare()
    #if os(Windows)
    document_windows_pdf_prepare()
    #endif
    ProcessIsolatedHelper.run(.imageDecode, work: PortableImageDecodeService.answer)
}

enum PortableImageDecodeService {
    private static let pool = ImageDecodeSessionPool(memory: ImageDecodeWorkingSet.sharedBudget, maximumBytes: 384 * 1024 * 1024, expiryQueue: DispatchQueue(label: "ImageDecode.session-expiry", qos: .utility))
    private static let sessions = ImageDecodeSourceSessions { ImageDecodeSourceSession<AnimatedPicture, ImageDecodeOptions>(pool: pool, clock: { ProcessInfo.processInfo.systemUptime }) { data, _ in try AnimatedPicture(data) } }

    static func answer(_ request: IsolatedHelperRequest, isCancelled: () -> Bool) -> Result<Data, IsolatedFailureCode> {
        if ImageDecodeOperation(request.operation) == .warmUp { return .success(Data()) }
        let workingSet = ImageDecodeWorkingSet()
        do {
            try workingSet.reserve(request.payload.count)
            guard let decode = ImageDecodeRequest(request.message), let colorSpace = decode.validatedColorSpace() else { return .failure(.malformedInput) }
            sessions.end(decode.endedSessions)
            var reply = try reply(to: decode, workingSet: workingSet, isCancelled: isCancelled)
            if let colorSpace { reply = try reply.flatMap { try converted($0, to: colorSpace, workingSet: workingSet) } }
            return withExtendedLifetime(workingSet) { reply.map { .success($0.message.data) } ?? .failure(.unsupportedInput) }
        } catch ImageDecodeWorkingSet.Failure.busy {
            return .failure(.resourceLimit)
        } catch {
            return .failure(.unsupportedInput)
        }
    }

    private static func reply(to request: ImageDecodeRequest, workingSet: ImageDecodeWorkingSet, isCancelled: () -> Bool) throws -> ImageDecodeReply? {
        if request.restrictsFormats { ImageDecodeImageIOPolicy.restrictFormats() }
        switch request.options.format {
        case .automatic, .webP, .pluginPNG, .pluginJPEG:
            if request.source.starts(with: [0x69, 0x63, 0x6e, 0x73]) {
                let options = request.options
                guard options.format == .automatic, !options.gifSession, !options.webPSession else { return nil }
                try workingSet.reserve(ImageDecodeWorkingSet.parserBytes(inputBytes: request.source.count, type: AppleIcon.type))
                guard let icon = AppleIcon(request.source),
                      ImageDecodeLimits.validFrame(options.frameIndex, count: icon.frameCount),
                      let size = icon.size(of: options.frameIndex),
                      ImageDecodeLimits.thumbnailMaximum(width: size.width, height: size.height, requested: options.maxPixelSize) != nil else { return nil }
                let reply = ImageDecodeReply.described(type: AppleIcon.type, width: size.width, height: size.height, count: icon.frameCount)
                if options.probeOnly { return reply }
                guard let image = try icon.decode(frame: options.frameIndex, maximum: options.maxPixelSize, workingSet: workingSet, isCancelled: isCancelled) else { return nil }
                return raster(image, reply: reply, opaque: !icon.hasAlpha(at: options.frameIndex), options: options)
            }
            if request.source.starts(with: PortableIcon.icoSignature) {
                return try icon(request, workingSet: workingSet, isCancelled: isCancelled)
            }
            if WindowsBitmap.matches(request.source) { return try bitmap(request, workingSet: workingSet, isCancelled: isCancelled) }
            if PhotoshopPicture.matches(request.source) { return try photoshop(request, workingSet: workingSet, isCancelled: isCancelled) }
            #if os(Windows) || os(Linux)
            if request.source.starts(with: "%PDF-".utf8) { return try pdf(request, workingSet: workingSet, isCancelled: isCancelled) }
            #endif
            if PlainPicture.matches(request.source) { return try plainPicture(request, workingSet: workingSet, isCancelled: isCancelled) }
            if request.options.format == .automatic, TIFFPicture.matches(request.source) { return try tiff(request, workingSet: workingSet, isCancelled: isCancelled) }
            if request.options.format == .automatic, HEIFPicture.hasHeader(request.source) { return try heif(request, workingSet: workingSet, isCancelled: isCancelled) }
            guard let header = ImageDecodeFileHeader(request.source) else {
                guard allowedPortableOptions(request) != nil else { return nil }
                return try svg(request, workingSet: workingSet, isCancelled: isCancelled)
            }
            return try picture(request, header: header, workingSet: workingSet)
        case .stickerThumbnail: return try outline(request, workingSet: workingSet)
        case .svgNano: return try svg(request, workingSet: workingSet, isCancelled: isCancelled)
        case .svg, .svgPrepared, .svgSlots: return nil
        }
    }

    private static func icon(_ request: ImageDecodeRequest, workingSet: ImageDecodeWorkingSet, isCancelled: () -> Bool) throws -> ImageDecodeReply? {
        guard let options = allowedPortableOptions(request, anyFrame: true), !isCancelled(),
              let icon = PortableIcon(request.source), ImageDecodeLimits.validFrame(options.frameIndex, count: icon.count) else { return nil }
        let type = "com.microsoft.ico", pixelLimit = 256 * 256
        try workingSet.reserve(ImageDecodeWorkingSet.parserBytes(inputBytes: request.source.count, type: type) + pixelLimit * 32)
        guard let frame = icon.preview(fitting: nil, pixelLimit: pixelLimit, frameIndex: options.frameIndex), !isCancelled(),
              let maximum = ImageDecodeLimits.thumbnailMaximum(width: frame.width, height: frame.height, requested: options.maxPixelSize) else { return nil }
        let reply = ImageDecodeReply.described(type: type, width: frame.width, height: frame.height, count: icon.count)
        if options.probeOnly { return reply }
        let side = max(frame.width, frame.height)
        guard let original = PlatformImage(width: frame.width, height: frame.height, pixels: PlatformPixels(premultipliedRGBA: frame.data)),
              let image = original.resized(width: max(1, frame.width * maximum / side), height: max(1, frame.height * maximum / side)) else { return nil }
        return raster(image, reply: reply, opaque: false, options: options)
    }

    private static func picture(_ request: ImageDecodeRequest, header: ImageDecodeFileHeader, workingSet: ImageDecodeWorkingSet) throws -> ImageDecodeReply? {
        let options = request.options
        if header.isAnimated { return try animation(request, header: header, workingSet: workingSet) }
        guard options.frameIndex == 0, !options.gifSession,
              header.kind == .webP ? ImageDecodeLimits.validOutput(width: header.width, height: header.height) : options.format != .webP,
              let maximum = ImageDecodeLimits.thumbnailMaximum(width: header.width, height: header.height, requested: options.maxPixelSize) else { return nil }
        var reply = ImageDecodeReply.described(type: header.kind.rawValue, width: header.width, height: header.height, orientation: header.orientation)
        if header.kind == .webP { reply.properties["duration"] = NSNumber(value: 0) }
        if options.probeOnly { return reply }
        let ratio = min(1, Double(maximum) / Double(max(header.width, header.height)))
        let outputBytes = (Int(Double(header.width) * ratio) + 16) * (Int(Double(header.height) * ratio) + 16) * 4
        let pixelCount = min(header.width * header.height, PictureDecoder.maximumPixels)
        let decoderBytes = max(pixelCount * 20, header.kind == .webP ? min(request.source.count * 200, PictureDecoder.maximumPixels * 20) : 0)
        try workingSet.reserve(decoderBytes + request.source.count * 2 + outputBytes)
        let isThumbnail = ImageDecodeLimits.needsThumbnail(width: header.width, height: header.height, requested: options.maxPixelSize, thumbnail: options.thumbnail)
        var source = [UInt8](request.source)
        header.hideBlocks(in: &source, exceptFirstEXIF: isThumbnail && options.transform && header.orientation != 1)
        guard let picture = PictureDecoder.decode(source, pixelCount: pixelCount, maximumSide: maximum) else { return nil }
        return raster(picture, reply: reply, opaque: !header.hasAlpha, options: options)
    }

    private static func animation(_ request: ImageDecodeRequest, header: ImageDecodeFileHeader, workingSet: ImageDecodeWorkingSet) throws -> ImageDecodeReply? {
        let options = request.options, animation: AnimatedPicture
        guard ImageDecodeLimits.validOutput(width: header.width, height: header.height), header.kind == .webP || options.format != .webP,
              header.kind == .webP ? !options.gifSession : !options.webPSession else { return nil }
        if request.session != 0, options.gifSession || options.webPSession {
            guard let value = try sessions.session(request.session).requireSource(data: request.source, options: options) else { return nil }
            animation = value
        } else {
            guard let value = try AnimatedPicture(request.source), let shape = value.shape(isWebP: header.kind == .webP, inputBytes: request.source.count) else { return nil }
            try workingSet.reserve(shape.retainedBytes)
            animation = value
        }
        return try animation.withTimedLock {
            defer { animation.opening = nil }
            guard request.profile == nil || options.probeOnly || animation.canConvert(inputBytes: request.source.count, maximumSide: options.maxPixelSize) else { return nil }
            do {
                try workingSet.reserve(animation.neededBytes(inputBytes: request.source.count, probeOnly: options.probeOnly))
            } catch {
                if animation.isNew { sessions.end([request.session]) }
                throw error
            }
            guard ImageDecodeLimits.validFrame(options.frameIndex, count: animation.durations.count) else { return nil }
            var reply = ImageDecodeReply.described(type: header.kind.rawValue, width: header.width, height: header.height, count: animation.durations.count, orientation: header.orientation)
            reply.properties["Orientation"] = nil
            let duration = NSNumber(value: animation.durations[options.frameIndex])
            if header.kind == .webP { reply.properties["duration"] = duration } else { reply.properties["{GIF}"] = ["UnclampedDelayTime": duration] }
            if options.probeOnly { return reply }
            guard let picture = animation.frame(options.frameIndex, of: request.source, maximumSide: options.maxPixelSize) else { return nil }
            return raster(picture, reply: reply, opaque: false, options: options)
        }
    }

    private static func raster(_ picture: PlatformImage, reply: ImageDecodeReply, opaque: Bool, options: ImageDecodeOptions) -> ImageDecodeReply? {
        guard let rgba = picture.pixels?.premultipliedRGBA else { return nil }
        return reply.withPixels(ImageDecodeReply.swapRedAndBlue(rgba), width: picture.width, height: picture.height, opaque: opaque, preserveSourceColorSpace: options.preserveSourceColorSpace)
    }

    private static func plainPicture(_ request: ImageDecodeRequest, workingSet: ImageDecodeWorkingSet, isCancelled: () -> Bool) throws -> ImageDecodeReply? {
        guard let options = allowedPortableOptions(request) else { return nil }
        try workingSet.reserve(65536)
        guard let picture = PlainPicture(request.source) else { return nil }
        let reply = ImageDecodeReply.described(type: picture.type, width: picture.width, height: picture.height)
        if options.probeOnly { return reply }
        guard !isCancelled(),
              let maximum = ImageDecodeLimits.thumbnailMaximum(width: picture.width, height: picture.height, requested: options.maxPixelSize) else { return nil }
        let side = max(picture.width, picture.height)
        let width = max(1, Int(Int64(picture.width) * Int64(maximum) / Int64(side)))
        let height = max(1, Int(Int64(picture.height) * Int64(maximum) / Int64(side)))
        guard ImageDecodeLimits.validOutput(width: width, height: height),
              let needed = picture.neededBytes(width: width, height: height) else { return nil }
        try workingSet.reserve(needed)
        guard !isCancelled(), let pixels = picture.premultipliedBGRA(width: width, height: height), !isCancelled() else { return nil }
        return reply.withPixels(Data(pixels), width: width, height: height, opaque: true, preserveSourceColorSpace: options.preserveSourceColorSpace)
    }

    static func allowedPortableOptions(_ request: ImageDecodeRequest, anyFrame: Bool = false) -> ImageDecodeOptions? {
        let options = request.options
        guard !ImageDecodeImageIOPolicy.formatsRestricted, options.format == .automatic, anyFrame || options.frameIndex == 0,
              !options.gifSession, !options.webPSession else { return nil }
        return options
    }

    private static func tiff(_ request: ImageDecodeRequest, workingSet: ImageDecodeWorkingSet, isCancelled: () -> Bool) throws -> ImageDecodeReply? {
        try workingSet.reserve(request.source.count)
        guard let picture = TIFFPicture([UInt8](request.source), page: request.options.frameIndex) else { return nil }
        return try reply(picture, "public.tiff", count: picture.pageCount, options: request.options, workingSet: workingSet) {
            picture.premultipliedBGRA(width: $0, height: $1, isTurned: $2, isCancelled: isCancelled, jpeg: PictureDecoder.packedJPEG)
        }
    }

    private static func photoshop(_ request: ImageDecodeRequest, workingSet: ImageDecodeWorkingSet, isCancelled: () -> Bool) throws -> ImageDecodeReply? {
        guard let options = allowedPortableOptions(request) else { return nil }
        try workingSet.reserve(request.source.count)
        guard let picture = PhotoshopPicture([UInt8](request.source)) else { return nil }
        return try reply(picture, PhotoshopPicture.type, options: options, workingSet: workingSet) {
            picture.premultipliedBGRA(width: $0, height: $1, isTurned: $2, isCancelled: isCancelled)
        }
    }

    private static func bitmap(_ request: ImageDecodeRequest, workingSet: ImageDecodeWorkingSet, isCancelled: () -> Bool) throws -> ImageDecodeReply? {
        guard let options = allowedPortableOptions(request) else { return nil }
        try workingSet.reserve(ImageDecodeWorkingSet.parserBytes(inputBytes: request.source.count, type: WindowsBitmap.type))
        guard let picture = WindowsBitmap([UInt8](request.source)),
              picture.width * picture.height <= PictureDecoder.maximumPixels,
              let maximum = ImageDecodeLimits.thumbnailMaximum(width: picture.width, height: picture.height, requested: options.maxPixelSize) else { return nil }
        let reply = ImageDecodeReply.described(type: WindowsBitmap.type, width: picture.width, height: picture.height)
        if options.probeOnly { return reply }
        let side = max(picture.width, picture.height)
        let width = max(1, picture.width * maximum / side), height = max(1, picture.height * maximum / side)
        guard ImageDecodeLimits.validOutput(width: width, height: height) else { return nil }
        try workingSet.reserve(request.source.count + picture.bufferBytes + width * height * 12)
        guard let decoded = picture.premultipliedBGRA(width: width, height: height, isCancelled: isCancelled) else { return nil }
        return reply.withPixels(Data(decoded.pixels), width: width, height: height, opaque: decoded.opaque, preserveSourceColorSpace: options.preserveSourceColorSpace)
    }

    private static func reply(_ picture: RowPicture, _ type: String, count: Int = 1, canDecode: Bool = true, options: ImageDecodeOptions, workingSet: ImageDecodeWorkingSet,
                              draw: (_ width: Int, _ height: Int, _ isTurned: Bool) -> [UInt8]?) throws -> ImageDecodeReply? {
        guard let maximum = ImageDecodeLimits.thumbnailMaximum(width: picture.width, height: picture.height, requested: options.maxPixelSize) else { return nil }
        let reply = ImageDecodeReply.described(type: type, width: picture.width, height: picture.height, count: count, orientation: picture.orientation)
        if options.probeOnly { return reply }
        guard canDecode else { return nil }
        var (width, height) = ImageDecodeLimits.scaledSize(width: picture.width, height: picture.height, maximum: maximum)
        let isThumbnail = ImageDecodeLimits.needsThumbnail(width: picture.width, height: picture.height, requested: options.maxPixelSize, thumbnail: options.thumbnail)
        let isTurned = isThumbnail && options.transform && picture.orientation > 1
        if isThumbnail, options.transform, let size = picture.correctedSize {
            let ratio = min(1, Double(maximum) / Double(max(picture.width, picture.height)))
            (width, height) = (max(1, Int((size.width * ratio).rounded())), max(1, Int((size.height * ratio).rounded())))
            guard ImageDecodeLimits.validOutput(width: width, height: height) else { return nil }
        }
        try workingSet.reserve(picture.bufferBytes + width * height * (isTurned ? 16 : 12))
        guard let pixels = draw(width, height, isTurned) else { return nil }
        let (pixelWidth, pixelHeight) = isTurned && picture.orientation > 4 ? (height, width) : (width, height)
        return reply.withPixels(Data(pixels), width: pixelWidth, height: pixelHeight, opaque: !picture.hasAlpha, preserveSourceColorSpace: options.preserveSourceColorSpace)
    }

    private static func heif(_ request: ImageDecodeRequest, workingSet: ImageDecodeWorkingSet, isCancelled: () -> Bool) throws -> ImageDecodeReply? {
        let options = request.options
        guard options.frameIndex == 0, !options.gifSession, !options.webPSession else { return nil }
        try workingSet.reserve(request.source.count * 3)
        guard let picture = HEIFPicture([UInt8](request.source)),
              !ImageDecodeImageIOPolicy.formatsRestricted || ImageDecodeImageIOPolicy.allowedTypes.contains(picture.type) else { return nil }
        #if canImport(ImageDecodeHEIFTiles)
        return try reply(picture, picture.type, options: options, workingSet: workingSet) {
            picture.premultipliedBGRA(width: $0, height: $1, isTurned: $2, isCancelled: isCancelled, decode: HEIFTileDecoder().decode)
        }
        #else
        return try reply(picture, picture.type, canDecode: false, options: options, workingSet: workingSet) { _, _, _ in nil }
        #endif
    }

    private static func outline(_ request: ImageDecodeRequest, workingSet: ImageDecodeWorkingSet) throws -> ImageDecodeReply? {
        let options = request.options, size = options.outputSize
        guard let svg = ImageDecodeStickerOutline.svg(request.source, size: size, side: options.stickerSide ?? 512) else { return nil }
        let parserBytes = ImageDecodeWorkingSet.svgParserBytes(inputBytes: svg.count)
        try workingSet.reserve(parserBytes * 2 + Int(ceil(Double(size.width) * options.scale)) * Int(ceil(Double(size.height) * options.scale)) * 16)
        SvgSetWorkingMemoryLimit(UInt(parserBytes))
        defer { SvgSetWorkingMemoryLimit(0) }
        guard let image = createSvgImage(svg, size, color(options.backgroundRGBA), color(options.foregroundRGBA), CGFloat(options.scale), options.opaque),
              !SvgWorkingMemoryLimitExceeded(), max(image.width, image.height) <= options.maxPixelSize else { return nil }
        return ImageDecodeReply(width: image.width, height: image.height, type: "public.svg-image")
            .withPixels(Data(image.pixels), width: image.width, height: image.height, rowBytes: image.bytesPerRow)
    }

    private static func converted(_ reply: ImageDecodeReply, to colorSpace: ImageDecodeColorSpace, workingSet: ImageDecodeWorkingSet) throws -> ImageDecodeReply? {
        guard let pixels = reply.pixels else { return reply }
        guard reply.rowBytes == reply.pixelWidth * 4 else { return nil }
        try workingSet.reserve(pixels.count * 4)
        let source = PlatformPixels(premultipliedRGBA: ImageDecodeReply.swapRedAndBlue(pixels), colorSpace: .sRGB)
        guard let target = source.converted(to: colorSpace.space) else { return nil }
        var reply = reply
        reply.pixels = ImageDecodeReply.swapRedAndBlue(target.premultipliedRGBA)
        reply.colorSpace = colorSpace.profile
        return reply
    }

    private static func color(_ values: [Double]?) -> SvgColor? {
        ImageDecodeOptions.validRGBA(values).map { SvgColor(red: CGFloat($0.red), green: CGFloat($0.green), blue: CGFloat($0.blue), alpha: CGFloat($0.alpha)) }
    }
}
