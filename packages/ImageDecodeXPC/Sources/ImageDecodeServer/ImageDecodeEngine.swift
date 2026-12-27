import Foundation
import ImageDecodeCore
import ImageDecodeNative
import Svg
import ImageDecodeTransport
import MacPixels
import BoundedInflateNative
import BoundedMemory
import PlatformImageMac
import PlatformRasterMac
import ImageDecodeTransportNative
import PlatformServices

enum ImageDecodeNative {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    static let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
}

extension ImageDecodeNamedColorSpace {
    var native: CGColorSpace { MacColorSpaces.native(space) ?? ImageDecodeNative.sRGB }
    var bitmapInfo: UInt32 {
        if self == .sRGB { return ImageDecodeNative.bitmapInfo }
        return CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue | (self == .extendedLinearSRGB ? CGBitmapInfo.floatComponents.rawValue : 0)
    }

    static func preserving(_ space: CGColorSpace?) -> ImageDecodeNamedColorSpace {
        guard let space, space.model == .rgb else { return .sRGB }
        return allCases.first { CFEqual($0.native, space) } ?? .extendedLinearSRGB
    }
}


struct DecodeOptions: ImageDecodeSessionOptions {
    let options: ImageDecodeOptions
    let restrictImageFormats: Bool
    let displayColorSpace: ImageDecodeColorSpace?

    init?(_ request: ImageDecodeRequest) {
        guard let displayColorSpace = request.validatedColorSpace() else { return nil }
        self.displayColorSpace = displayColorSpace
        options = request.options
        restrictImageFormats = request.restrictsFormats
    }

    var incremental: Bool { options.incremental }
    var gifSession: Bool { options.gifSession }
    var webPSession: Bool { options.webPSession }

    func inputBytes(_ source: Data) -> Int { options.inputBytes(sourceBytes: source.count, profileBytes: displayColorSpace?.profile.count ?? 0) }
}

extension ImageDecodeSourceSession where Source == ImageDecodeEngine.Source, Options == DecodeOptions {
    convenience init(clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) { self.init(clock: clock, makeSource: { Source(data: $0, options: $1) }) }
    convenience init(makeSource: @escaping (Data, DecodeOptions) -> Source?) { self.init(clock: { ProcessInfo.processInfo.systemUptime }, makeSource: makeSource) }

    var decodedWebPFrameCount: Int { withSource { $0.webP.map { Int($0.decodedFrameCount) } } ?? 0 }
}

public enum ImageDecodeEngine {
    private static let outputBudget = ImageDecodeOutputBudget()
    final class Source: ImageDecodeSessionSource {
        let lock = NSLock()
        let imageIO: MacRaster.Source?
        let webP: ImageDecodeWebP?
        var retainsGIFCompositor = false
        var previousGIFFrame: Int?
        var retention: [ImageDecodeServiceAdmission.Ticket] = []

        init?(data: Data, options: DecodeOptions) {
            let isWebP = options.options.format == .webP || (data.count >= 12 && data.prefix(4) == Data("RIFF".utf8) && data.dropFirst(8).prefix(4) == Data("WEBP".utf8))
            guard isWebP || ImageDecodeImageIORestriction.apply(options.restrictImageFormats) else { return nil }
            webP = isWebP ? ImageDecodeWebP(data: data) : nil
            imageIO = isWebP ? nil : MacRaster.Source(data: data, incremental: options.incremental)
            guard webP != nil || imageIO != nil else { return nil }
        }

        var webPFrameCount: Int? { webP.map { Int($0.frameCount) } }

        func shape(isWebP: Bool, inputBytes: Int) -> ImageDecodeSessionShape? {
            if isWebP { return webP.map { ImageDecodeSessionShape(width: Int($0.width), height: Int($0.height), inputBytes: inputBytes) } }
            guard let imageIO, imageIO.type == "com.compuserve.gif", let frame = imageIO.frame(at: 0), ImageDecodeLimits.validFrameCount(imageIO.count) else { return nil }
            retainsGIFCompositor = true
            return ImageDecodeSessionShape(width: frame.width, height: frame.height, inputBytes: inputBytes)
        }
    }

    typealias SourceSession = ImageDecodeSourceSession<Source, DecodeOptions>

    private static let sources = MemoryCache<NSData, Source>(maximumCost: 32 * 1024 * 1024, maximumCount: 16, maximumAge: 120, waitsOnMainThread: false)

    typealias Output = Result<ImageDecodeReply, IsolatedFailureCode>

    public static func decode(_ data: Data, options: ImageDecodeOptions = ImageDecodeOptions()) -> Result<ImageDecodeReply, IsolatedFailureCode> {
        guard !data.isEmpty, data.count <= ImageDecodeLimits.maximumInputBytes, let options = DecodeOptions(ImageDecodeRequest(data, options: options)) else { return .failure(.malformedInput) }
        return decode(data, options: options)
    }

    static func decode(_ encodedData: Data, options: DecodeOptions, session: SourceSession? = nil, retainOutput: ((ImageDecodeServiceAdmission.Ticket) -> Void)? = nil) -> Output {
        let workingSet = ImageDecodeWorkingSet()
        defer { withExtendedLifetime(workingSet) {} }
        do {
            return try autoreleasepool {
                try decode(encodedData, options: options, session: session, workingSet: workingSet, retainOutput: retainOutput)
            }.map(Result.success) ?? .failure(.unsupportedInput)
        } catch ImageDecodeWorkingSet.Failure.busy {
            return .failure(.resourceLimit)
        } catch {
            return .failure(.unsupportedInput)
        }
    }

    private static func decode(_ encodedData: Data, options decode: DecodeOptions, session: SourceSession?, workingSet: ImageDecodeWorkingSet, retainOutput: ((ImageDecodeServiceAdmission.Ticket) -> Void)?) throws -> ImageDecodeReply? {
        let options = decode.options
        let pluginImageType = options.format.pluginImageType
        if pluginImageType != nil, !options.format.permitsPluginImageData(encodedData) { return nil }
        let compressed = options.format != .stickerThumbnail && encodedData.starts(with: [0x1f, 0x8b])
        let raster = options.format == .automatic || options.format == .webP || pluginImageType != nil
        let initialBytes = decode.inputBytes(encodedData)
        let parserBytes = ImageDecodeWorkingSet.hasRasterHeader(encodedData) ? 65536 : encodedData.count * 8 + 65536
        try workingSet.reserve(initialBytes + (compressed ? 8 * 1024 * 1024 : (raster ? parserBytes : 0)))
        let data: Data
        if compressed {
            guard let inflated = NativeBoundedInflate.decompress(encodedData, format: .gzip, maximumOutputSize: 8 * 1024 * 1024) else { return nil }
            data = inflated
        } else {
            data = encodedData
        }
        switch options.format {
        case .stickerThumbnail:
            guard let outline = ImageDecodeStickerOutline.svg(data, size: options.outputSize, side: options.stickerSide ?? 512) else { return nil }
            return try svg(outline, options: decode, workingSet: workingSet, retainOutput: retainOutput)
        case .svg, .svgNano, .svgPrepared, .svgSlots:
            return try svg(data, options: decode, workingSet: workingSet, retainOutput: retainOutput)
        case .automatic, .webP, .pluginPNG, .pluginJPEG:
            break
        }
        if compressed { try workingSet.reserve(data.count * 8 + 65536) }
        let key = data as NSData
        let source: Source
        if !options.incremental, !options.gifSession, !options.webPSession, let cached = sources.value(forKey: key) {
            source = cached
        } else {
            let made: Source
            if (options.gifSession || options.webPSession), let session = session {
                guard let value = try session.requireSource(data: data, options: decode) else { return nil }
                made = value
            } else {
                guard let value = Source(data: data, options: decode) else { return nil }
                made = value
            }
            source = made
            if let webP = made.webP {
                guard ImageDecodeLimits.validOutput(width: Int(webP.width), height: Int(webP.height)) else { return nil }
                let cost = data.count * 9 + 65536 + Int(webP.width) * Int(webP.height) * 12
                if !options.incremental && !options.gifSession && !options.webPSession { sources.insert(made, forKey: key, cost: cost) }
            }
        }
        return try source.withTimedLock {
            if let webP = source.webP { return try webPImage(webP, options: decode, workingSet: workingSet, retainOutput: retainOutput) }
            guard let imageIO = source.imageIO else { return nil }
            let sourceType = imageIO.type
            if let pluginImageType, sourceType != pluginImageType || imageIO.count != 1 || !imageIO.complete { return nil }
            if !compressed {
                try workingSet.reserve(max(0, ImageDecodeWorkingSet.parserBytes(inputBytes: data.count, type: sourceType) - parserBytes))
            }
            if sourceType == "com.adobe.pdf" {
                return try pdf(data, options: decode, workingSet: workingSet, retainOutput: retainOutput)
            }
            let count = imageIO.count
            guard ImageDecodeLimits.validFrame(options.frameIndex, count: count),
                  let (width, height, orientation, depth, raw) = imageIO.frame(at: options.frameIndex),
                  let requestedMaximum = ImageDecodeLimits.thumbnailMaximum(width: width, height: height, requested: options.maxPixelSize) else { return nil }
            if pluginImageType != nil, max(width, height) > ImageDecodeLimits.maximumPluginImageSide { return nil }
            var metadata = ImageDecodeReply(width: width, height: height, count: count, orientation: orientation, type: sourceType, properties: ImageDecodeLimits.filteredProperties(raw, skippingInvalidProperties: true) ?? [:])
            if options.probeOnly { return metadata }
            guard (1 ... 32).contains(depth) else { return nil }
            let thumbnail = ImageDecodeLimits.needsThumbnail(width: width, height: height, requested: options.maxPixelSize, thumbnail: options.thumbnail)
            let bytesPerPixel = options.preserveSourceColorSpace ? 8 : 4
            var maximum = requestedMaximum
            var reservedRasterBytes = ImageDecodeWorkingSet.imageIOBytes(width: width, height: height, maximum: maximum, thumbnail: thumbnail, bitsPerComponent: depth, type: sourceType)
            if thumbnail, ImageDecodeWorkingSet.supportsImageIOSubsampling(type: sourceType), ImageDecodeWorkingSet.subsampleFactor(width: width, height: height, maximum: maximum) == 1,
               reservedRasterBytes + outputBytes(width: width, height: height, maximum: maximum, bytesPerPixel: bytesPerPixel) > ImageDecodeWorkingSet.maximumBytes - workingSet.bytes {
                maximum = max(1, min(maximum, max(width, height) / 2))
                reservedRasterBytes = ImageDecodeWorkingSet.imageIOBytes(width: width, height: height, maximum: maximum, thumbnail: thumbnail, bitsPerComponent: depth, type: sourceType)
            }
            try workingSet.reserve(reservedRasterBytes + outputBytes(width: width, height: height, maximum: maximum, bytesPerPixel: bytesPerPixel))
            defer {
                if source.retainsGIFCompositor {
                    if let previous = source.previousGIFFrame, previous != options.frameIndex { imageIO.evict(previous) }
                    source.previousGIFFrame = options.frameIndex
                } else { imageIO.evict(options.frameIndex) }
            }
            let factor = thumbnail && ImageDecodeWorkingSet.supportsImageIOSubsampling(type: sourceType) ? ImageDecodeWorkingSet.subsampleFactor(width: width, height: height, maximum: maximum) : 1
            guard let image = imageIO.image(at: options.frameIndex, thumbnail: thumbnail ? maximum : nil, transform: options.transform, subsample: factor, cache: source.retainsGIFCompositor),
                  !thumbnail || (image.width <= maximum && image.height <= maximum), image.bitsPerComponent <= 32 else { return nil }
            let actualRasterBytes = ImageDecodeWorkingSet.rasterBytes(width: image.width, height: image.height, webP: false, bitsPerComponent: image.bitsPerComponent)
            try workingSet.reserve(max(0, actualRasterBytes - reservedRasterBytes))
            metadata.orientation = orientation
            return try render(image, options: decode, metadata: metadata, retainOutput: retainOutput)
        }
    }

    private static func pdf(_ data: Data, options decode: DecodeOptions, workingSet: ImageDecodeWorkingSet, retainOutput: ((ImageDecodeServiceAdmission.Ticket) -> Void)?) throws -> ImageDecodeReply? {
        let options = decode.options
        let resources = try ImageDecodePDFResources(data: data, workingSet: workingSet)
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider), document.isUnlocked,
              ImageDecodeLimits.validFrame(options.frameIndex, count: document.numberOfPages),
              let page = document.page(at: options.frameIndex + 1) else { return nil }
        let box = page.getBoxRect(.cropBox).intersection(page.getBoxRect(.mediaBox))
        guard [box.minX, box.minY, box.width, box.height].allSatisfy({ $0.isFinite }),
              box.width > 0, box.height > 0, box.width <= 65536, box.height <= 65536,
              page.rotationAngle % 90 == 0 else { return nil }
        let rotated = page.rotationAngle % 180 != 0
        let width = max(1, Int((rotated ? box.height : box.width).rounded())), height = max(1, Int((rotated ? box.width : box.height).rounded()))
        let colorSpace: ImageDecodeNamedColorSpace = options.preserveSourceColorSpace ? .extendedLinearSRGB : .sRGB
        guard let maximum = ImageDecodeLimits.thumbnailMaximum(width: width, height: height, requested: options.maxPixelSize, bytesPerPixel: colorSpace.bytesPerPixel) else { return nil }
        let metadata = ImageDecodeReply(width: width, height: height, count: document.numberOfPages, type: "com.adobe.pdf", properties: ["PixelWidth": width, "PixelHeight": height])
        if options.probeOnly { return metadata }
        let (rasterWidth, rasterHeight) = ImageDecodeLimits.scaledSize(width: width, height: height, maximum: maximum)
        let rowBytes = ImageDecodeLimits.bytesPerRow(width: rasterWidth, bytesPerPixel: colorSpace.bytesPerPixel)
        try workingSet.reserve(rowBytes * rasterHeight * 2 + outputBytes(width: width, height: height, maximum: maximum, bytesPerPixel: colorSpace.bytesPerPixel))
        try resources.reserve(page: page)
        let image = MacRaster.image(width: rasterWidth, height: rasterHeight, space: colorSpace.native, MacRasterLayout(bits: colorSpace.bitsPerComponent, info: colorSpace.bitmapInfo), bytesPerRow: rowBytes) { context in
            let bounds = CGRect(x: 0, y: 0, width: rasterWidth, height: rasterHeight)
            context.clear(bounds)
            context.concatenate(page.getDrawingTransform(.cropBox, rect: bounds, rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(page)
        }
        guard let image else { return nil }
        return try render(image, options: decode, metadata: metadata, retainOutput: retainOutput)
    }

    private static func webPImage(_ decoder: ImageDecodeWebP, options decode: DecodeOptions, workingSet: ImageDecodeWorkingSet, retainOutput: ((ImageDecodeServiceAdmission.Ticket) -> Void)?) throws -> ImageDecodeReply? {
        let options = decode.options
        let width = Int(decoder.width), height = Int(decoder.height), count = Int(decoder.frameCount)
        guard ImageDecodeLimits.validOutput(width: width, height: height), ImageDecodeLimits.validFrame(options.frameIndex, count: count) else { return nil }
        let properties: [String: Any] = ["PixelWidth": width, "PixelHeight": height, "duration": decoder.frameDuration(at: UInt(options.frameIndex))]
        let metadata = ImageDecodeReply(width: width, height: height, count: count, type: "org.webmproject.webp", properties: properties)
        if options.probeOnly { return metadata }
        try workingSet.reserve(ImageDecodeWorkingSet.rasterBytes(width: width, height: height, webP: true) + outputBytes(width: width, height: height, maximum: options.maxPixelSize, bytesPerPixel: options.preserveSourceColorSpace ? 8 : 4))
        guard let image = decoder.createFrame(at: UInt(options.frameIndex)) else { return nil }
        return try render(image, options: decode, metadata: metadata, retainOutput: retainOutput)
    }

    private static func svg(_ data: Data, options decode: DecodeOptions, workingSet: ImageDecodeWorkingSet, retainOutput: ((ImageDecodeServiceAdmission.Ticket) -> Void)?) throws -> ImageDecodeReply? {
        let options = decode.options, size = options.outputSize
        let width = Int(ceil(size.width * options.scale)), height = Int(ceil(size.height * options.scale))
        guard ImageDecodeLimits.validOutput(width: width, height: height), data.count <= 16 * 1024 * 1024 else { return nil }
        let parserBytes = ImageDecodeWorkingSet.svgParserBytes(inputBytes: data.count)
        try workingSet.reserve(parserBytes * 2 + width * height * 8 + outputBytes(width: width, height: height, maximum: options.maxPixelSize, bytesPerPixel: options.preserveSourceColorSpace ? 8 : 4) + options.slotBytes)
        SvgSetWorkingMemoryLimit(UInt(parserBytes))
        defer { SvgSetWorkingMemoryLimit(0) }
        if options.format != .svgPrepared {
            guard validSVGText(data) else { return nil }
        }
        if options.format == .svgSlots {
            guard let values = svgSlotsDataFromSVG(data, size), let filtered = ImageDecodeLimits.filteredProperties(values) else { return nil }
            return ImageDecodeReply(width: width, height: height, type: "public.svg-image", properties: filtered)
        }
        let image: CGImage?
        switch options.format {
        case .svgNano:
            let slots: [SvgSlotImage] = options.svgSlots.compactMap { slot in
                guard let provider = CGDataProvider(data: slot.pixels as CFData), let image = CGImage(width: slot.width, height: slot.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: slot.width * 4, space: ImageDecodeNative.sRGB, bitmapInfo: CGBitmapInfo(rawValue: ImageDecodeNative.bitmapInfo), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
                return SvgSlotImage(image, isPattern: slot.pattern)
            }
            image = createSvgImageNano(data, CGSize(width: width, height: height), slots)
        case .svgPrepared:
            guard validPreparedSVG(data) else { return nil }
            image = createPreparedSvgImage(data, size, color(options.backgroundRGBA), CGFloat(options.scale))
        default:
            image = createSvgImage(data, size, color(options.backgroundRGBA), color(options.foregroundRGBA), CGFloat(options.scale), options.opaque)
        }
        guard let image = image, !SvgWorkingMemoryLimitExceeded() else { return nil }
        return try render(image, options: decode, metadata: ImageDecodeReply(width: width, height: height, type: "public.svg-image"), retainOutput: retainOutput)
    }

    private static func color(_ values: [Double]?) -> CGColor? {
        ImageDecodeOptions.validRGBA(values).flatMap { CGColor(colorSpace: ImageDecodeNative.sRGB, components: [CGFloat($0.red), CGFloat($0.green), CGFloat($0.blue), CGFloat($0.alpha)]) }
    }

    static func validSVGText(_ data: Data) -> Bool {
        SvgPreflight.isAcceptable(data)
    }

    static func validPreparedSVG(_ data: Data) -> Bool {
        validatePreparedSvg(data, dimensions: ImageDecodeLimits.validSource)
    }

    private static func outputBytes(width: Int, height: Int, maximum: Int, bytesPerPixel: Int) -> Int {
        let ratio = min(1, Double(maximum) / Double(max(width, height)))
        let outputWidth = max(1, Int(ceil(Double(width) * ratio)))
        let outputHeight = max(1, Int(ceil(Double(height) * ratio)))
        return max(ImageDecodeLimits.bytesPerRow(width: outputWidth, bytesPerPixel: bytesPerPixel) * outputHeight, ImageDecodeLimits.bytesPerRow(width: outputHeight, bytesPerPixel: bytesPerPixel) * outputWidth) * 2
    }

    static func render(_ image: CGImage, options decode: DecodeOptions, metadata: ImageDecodeReply, budget: ImageDecodeOutputBudget = outputBudget, retainOutput: ((ImageDecodeServiceAdmission.Ticket) -> Void)?) throws -> ImageDecodeReply? {
        let options = decode.options
        let namedColorSpace = options.preserveSourceColorSpace ? ImageDecodeNamedColorSpace.preserving(image.colorSpace) : nil
        let preserveEightBits = options.preserveSourceBitDepth && image.bitsPerComponent <= 8 && namedColorSpace != .extendedLinearSRGB
        let bytesPerPixel = preserveEightBits ? 4 : (namedColorSpace?.bytesPerPixel ?? 4)
        guard let maximum = ImageDecodeLimits.thumbnailMaximum(width: image.width, height: image.height, requested: options.maxPixelSize, bytesPerPixel: bytesPerPixel) else { return nil }
        let (width, height) = ImageDecodeLimits.scaledSize(width: image.width, height: image.height, maximum: maximum)
        guard ImageDecodeLimits.validOutput(width: width, height: height, bytesPerPixel: bytesPerPixel) else { return nil }
        let rowBytes = ImageDecodeLimits.bytesPerRow(width: width, bytesPerPixel: bytesPerPixel)
        let surfaceAlignment = bytesPerPixel == 4 ? SurfaceBytes.bgraAllocationAlignment : nil
        guard let bytes = ImageDecodeOutputBudget.allocationBytes(rowBytes: rowBytes, height: height, alignment: surfaceAlignment ?? 1) else { return nil }
        guard let ticket = budget.reserve(bytes: bytes) else { throw ImageDecodeWorkingSet.Failure.busy }
        defer { withExtendedLifetime(ticket) {} }
        let colorSpace = namedColorSpace?.native ?? decode.displayColorSpace.flatMap { MacColorSpaces.native($0.space) } ?? ImageDecodeNative.sRGB
        var reply = metadata
        reply.pixelWidth = width
        reply.pixelHeight = height
        reply.rowBytes = rowBytes
        guard writePixels(image, to: &reply, surfaceLimit: surfaceAlignment == nil ? nil : bytes, colorSpace: colorSpace, namedColorSpace: preserveEightBits ? nil : namedColorSpace) else { return nil }
        retainOutput?(ticket)
        reply.opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        reply.namedColorSpace = namedColorSpace?.rawValue
        reply.sourceBitsPerComponent = preserveEightBits ? 8 : nil
        reply.colorSpace = decode.displayColorSpace?.profile
        return reply
    }

    private static func writePixels(_ image: CGImage, to reply: inout ImageDecodeReply, surfaceLimit: Int?, colorSpace: CGColorSpace, namedColorSpace: ImageDecodeNamedColorSpace?) -> Bool {
        let width = reply.pixelWidth, height = reply.pixelHeight, rowBytes = reply.rowBytes
        let staged = namedColorSpace == nil ? ImageDecodeDisplayConversion.converter(source: image, destination: colorSpace) : nil
        let conversion = staged?.converter
        let drawSpace = staged?.source ?? colorSpace
        if let limit = surfaceLimit, let drawn = SurfaceBytes.withBGRASurface(width: width, height: height, bytesPerRow: rowBytes, limit: limit, validate: ImageDecodeLimits.validSurface, draw: { surface in
            func draw(_ space: CGColorSpace, convertingWith converter: CFTypeRef?) -> Bool {
                guard let context = SurfaceBytes.context(surface, width: width, height: height, bytesPerRow: surface.bytesPerRow, space: space, bitmapInfo: ImageDecodeNative.bitmapInfo) else { return false }
                context.setBlendMode(.copy)
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                guard let converter else { return true }
                return ImageDecodeConvertBitmapContextInPlace(converter, context)
            }
            if conversion == nil || !draw(drawSpace, convertingWith: conversion) {
                if conversion != nil { SurfaceBytes.zero(surface) }
                guard draw(colorSpace, convertingWith: nil) else { return false }
            }
            reply.surface = surface
            reply.pixels = nil
            reply.rowBytes = surface.bytesPerRow
            return true
        }) { return drawn }
        func render(_ space: CGColorSpace, convertingWith converter: CFTypeRef?) -> Data? {
            HeapBytes.render(width: width, height: height, bitsPerComponent: namedColorSpace?.bitsPerComponent ?? 8, bytesPerRow: rowBytes, space: space, bitmapInfo: namedColorSpace?.bitmapInfo ?? ImageDecodeNative.bitmapInfo, limit: ImageDecodeLimits.maximumOutputBytes) { context in
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                guard let converter else { return true }
                return ImageDecodeConvertBitmapContextInPlace(converter, context)
            }
        }
        guard let pixels = conversion.flatMap({ render(drawSpace, convertingWith: $0) }) ?? render(colorSpace, convertingWith: nil), pixels.count == rowBytes * height else { return false }
        reply.surface = nil
        reply.pixels = pixels
        return true
    }

}

enum ImageDecodeDisplayConversion {
    private static let lock = NSLock()
    private static var converters: [(source: CGColorSpace, destination: CGColorSpace, converter: CFTypeRef)] = []

    static func converter(source image: CGImage, destination: CGColorSpace) -> (source: CGColorSpace, converter: CFTypeRef)? {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            break
        default:
            return nil
        }
        guard image.bitsPerComponent == 8, let source = image.colorSpace, convertible(source), convertible(destination), !CFEqual(source, destination) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let cached = converters.first(where: { CFEqual($0.source, source) && CFEqual($0.destination, destination) }) {
            return (cached.source, cached.converter)
        }
        guard let converter = ImageDecodeCreateDisplayConverter(source, destination) else { return nil }
        if converters.count >= 8 { converters.removeFirst() }
        converters.append((source, destination, converter))
        return (source, converter)
    }

    private static func convertible(_ space: CGColorSpace) -> Bool {
        if #available(macOS 11.0, *), CGColorSpaceUsesITUR_2100TF(space) {
            return false
        }
        return space.model == .rgb && space.numberOfComponents == 3 && !CGColorSpaceUsesExtendedRange(space)
    }
}
