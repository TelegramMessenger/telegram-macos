import Foundation
import ImageIO
import IOSurface
import ImageDecodeCore
import ImageDecodeNative
import Svg
import ImageDecodeTransport
import BoundedInflateNative
import BoundedMemory
import ImageDecodeTransportNative
import PlatformServices

struct DecodeOptions {
    private static let colorSpaces = ImageDecodeCache<NSData, ImageDecodeColorSpace>(maximumCost: 4 * 1024 * 1024, maximumCount: 8, maximumAge: 120)
    let maximum: Int
    let index: Int
    let thumbnail: Bool
    let transform: Bool
    let incremental: Bool
    let probe: Bool
    let format: ImageDecodeFormat
    let size: CGSize
    let stickerSide: Double
    let scale: Double
    let opaque: Bool
    let background: CGColor?
    let foreground: CGColor?
    let slots: [ImageDecodeSVGSlot]
    let slotBytes: Int
    let gifSession: Bool
    let webPSession: Bool
    let displayColorSpace: ImageDecodeColorSpace?
    let preserveSourceColorSpace: Bool
    let preserveSourceBitDepth: Bool
    let restrictImageFormats: Bool

    init?(_ request: ImageDecodeRequest) {
        let options = request.options, maximum = options.maxPixelSize, format = options.format
        guard maximum > 0, maximum <= ImageDecodeLimits.maximumSide, (0 ..< ImageDecodeLimits.maximumFrames).contains(options.frameIndex) else { return nil }
        let size = options.size ?? CGSize(width: maximum, height: maximum), scale = options.scale
        let width = Double(size.width), height = Double(size.height), side = Double(ImageDecodeLimits.maximumSide)
        guard width.isFinite, height.isFinite, scale.isFinite, width > 0, height > 0, scale > 0, scale <= 4, width * scale <= side, height * scale <= side else { return nil }
        if format != .automatic && format != .webP && format.pluginImageType == nil && !ImageDecodeLimits.validOutput(width: Int(ceil(width * scale)), height: Int(ceil(height * scale))) { return nil }
        slotBytes = options.svgSlots.reduce(0) { $0 + $1.pixels.count }
        guard options.svgSlots.count <= 16, slotBytes <= 16 * 1024 * 1024 else { return nil }
        self.maximum = maximum
        index = options.frameIndex
        thumbnail = options.thumbnail
        transform = options.transform
        incremental = options.incremental
        probe = options.probeOnly
        self.format = format
        self.size = size
        self.scale = scale
        stickerSide = options.stickerSide ?? 512
        guard (1...65536).contains(stickerSide) else { return nil }
        opaque = options.opaque
        background = Self.color(options.backgroundRGBA)
        foreground = Self.color(options.foregroundRGBA)
        slots = options.svgSlots
        gifSession = options.gifSession
        webPSession = options.webPSession
        preserveSourceColorSpace = options.preserveSourceColorSpace
        preserveSourceBitDepth = options.preserveSourceBitDepth
        restrictImageFormats = request.restrictsFormats
        guard !preserveSourceColorSpace || request.profile == nil else { return nil }
        if format.pluginImageType != nil {
            guard maximum <= ImageDecodeLimits.maximumPluginImageSide, index == 0, !incremental,
                  !gifSession, !webPSession, !preserveSourceColorSpace, !preserveSourceBitDepth,
                  request.profile == nil, slots.isEmpty else { return nil }
        }
        if gifSession && (format != .automatic || incremental) { return nil }
        if webPSession && ((format != .automatic && format != .webP) || incremental || gifSession) { return nil }
        guard let profile = request.profile else {
            displayColorSpace = nil
            return
        }
        guard !profile.isEmpty, profile.count <= ImageDecodeLimits.maximumColorSpaceBytes else { return nil }
        let key = profile as NSData
        if let cached = Self.colorSpaces.value(forKey: key) {
            displayColorSpace = cached
        } else {
            guard let colorSpace = ImageDecodeColorSpace(iccData: profile) else { return nil }
            Self.colorSpaces.insert(colorSpace, forKey: key, cost: profile.count)
            displayColorSpace = colorSpace
        }
    }

    func inputBytes(_ source: Data) -> Int { source.count + slotBytes + (displayColorSpace?.profile.count ?? 0) }

    private static func color(_ values: [Double]?) -> CGColor? {
        guard let values, values.count == 4, values.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }) else { return nil }
        return CGColor(colorSpace: ImageDecodeLimits.colorSpace, components: values.map { CGFloat($0) })
    }
}

public enum ImageDecodeEngine {
    private static let outputBudget = ImageDecodeOutputBudget()
    private static let surfacesAvailable = IOSurface(properties: [.width: 16, .height: 1, .bytesPerElement: 4, .bytesPerRow: 64, .pixelFormat: 0x42475241]) != nil
    final class Source {
        let lock = NSLock()
        let imageIO: CGImageSource?
        let webP: ImageDecodeWebP?
        var retainsGIFCompositor = false
        var previousGIFFrame: Int?
        var retention: [ImageDecodeServiceAdmission.Ticket] = []

        init?(data: Data, options: DecodeOptions) {
            let isWebP = options.format == .webP || (data.count >= 12 && data.prefix(4) == Data("RIFF".utf8) && data.dropFirst(8).prefix(4) == Data("WEBP".utf8))
            if isWebP {
                self.webP = ImageDecodeWebP(data: data)
                self.imageIO = nil
                guard webP != nil else { return nil }
            } else {
                self.webP = nil
                guard ImageDecodeImageIORestriction.apply(options.restrictImageFormats) else { return nil }
                let properties = [kCGImageSourceShouldCache: false] as CFDictionary
                if options.incremental {
                    let source = CGImageSourceCreateIncremental(properties)
                    CGImageSourceUpdateData(source, data as CFData, false)
                    self.imageIO = source
                } else {
                    self.imageIO = CGImageSourceCreateWithData(data as CFData, properties)
                }
                guard imageIO != nil else { return nil }
            }
        }
    }

    final class SourceSession {
        fileprivate enum Lookup {
            case ready(Source)
            case busy
            case invalid
        }

        private static let gifAdmission = ImageDecodeServiceAdmission(maximumCount: 4, maximumBytes: 4)
        private static let webPAdmission = ImageDecodeServiceAdmission(maximumCount: 16, maximumBytes: 16)
        private static let memory = ImageDecodeOutputBudget(maximumBytes: 256 * 1024 * 1024)
        private final class Entry {
            weak var session: SourceSession?
            init(_ session: SourceSession) { self.session = session }
        }
        private static let sessionLock = NSLock()
        private static var sessions: [UUID: Entry] = [:]
        private let id = UUID()
        private let lock = NSLock()
        private let clock: () -> TimeInterval
        private let makeSource: (Data, DecodeOptions) -> Source?
        private var key: NSData?
        private var cached: Source?
        private var expires: TimeInterval = 0
        private var lastUse: TimeInterval = 0
        private let expiryTimer: DispatchSourceTimer
        private(set) var creationCount = 0

        init(clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, makeSource: @escaping (Data, DecodeOptions) -> Source? = { Source(data: $0, options: $1) }) {
            self.clock = clock
            self.makeSource = makeSource
            expiryTimer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            expiryTimer.schedule(deadline: .distantFuture)
            expiryTimer.setEventHandler { [weak self] in self?.clear() }
            expiryTimer.resume()
            Self.sessionLock.lock()
            Self.sessions[id] = Entry(self)
            Self.sessionLock.unlock()
        }

        deinit {
            expiryTimer.cancel()
            Self.sessionLock.lock()
            Self.sessions.removeValue(forKey: id)
            Self.sessionLock.unlock()
            Self.gifAdmission.removeWaiter(id)
            Self.webPAdmission.removeWaiter(id)
        }

        var isHoldingSource: Bool { lock.withLock { cached != nil } }

        var decodedWebPFrameCount: Int {
            lock.lock()
            let source = cached
            lock.unlock()
            guard let source = source else { return 0 }
            source.lock.lock()
            defer { source.lock.unlock() }
            return Int(source.webP?.decodedFrameCount ?? 0)
        }

        private func clear() {
            lock.lock()
            if clock() >= expires {
                key = nil
                cached = nil
            }
            lock.unlock()
        }

        private func touch(_ source: Source) {
            lastUse = clock()
            let lifetime: TimeInterval = source.webP.map { $0.frameCount == 1 ? 1 : 5 } ?? 120
            expires = lastUse + lifetime
            expiryTimer.schedule(deadline: .now() + lifetime)
        }

        private static func evictWebPSession(excluding id: UUID) -> Bool {
            guard sessionLock.try() else { return false }
            let entries = Array(sessions.values)
            sessionLock.unlock()
            let candidates = entries.compactMap { entry -> (SourceSession, Source, TimeInterval)? in
                guard let session = entry.session, session.id != id, session.lock.try() else { return nil }
                defer { session.lock.unlock() }
                guard let source = session.cached, let webP = source.webP,
                      webP.frameCount == 1 || session.clock() - session.lastUse >= 1 else { return nil }
                return (session, source, session.lastUse)
            }.sorted { $0.2 < $1.2 }
            for (session, source, lastUse) in candidates {
                guard session.lock.try() else { continue }
                defer { session.lock.unlock() }
                guard session.cached === source, session.lastUse == lastUse, source.lock.try() else { continue }
                session.cached = nil
                session.key = nil
                session.expiryTimer.schedule(deadline: .distantFuture)
                source.lock.unlock()
                return true
            }
            return false
        }

        fileprivate func source(data: Data, options: DecodeOptions) -> Lookup {
            guard lock.try() else { return .busy }
            defer { lock.unlock() }
            if clock() >= expires {
                cached = nil
                key = nil
            }
            if !options.incremental, let cached = cached, key?.isEqual(to: data) == true {
                touch(cached)
                return .ready(cached)
            }
            guard let made = makeSource(data, options) else { return .invalid }
            creationCount += 1
            let width: Int
            let height: Int
            let admission: ImageDecodeServiceAdmission
            if options.webPSession, let webP = made.webP {
                width = Int(webP.width)
                height = Int(webP.height)
                admission = Self.webPAdmission
            } else if options.gifSession, let imageIO = made.imageIO,
                      CGImageSourceGetType(imageIO) as String? == "com.compuserve.gif",
                      let raw = CGImageSourceCopyPropertiesAtIndex(imageIO, 0, nil) as? [String: Any],
                      let w = raw[kCGImagePropertyPixelWidth as String] as? Int,
                      let h = raw[kCGImagePropertyPixelHeight as String] as? Int,
                      ImageDecodeLimits.validFrameCount(CGImageSourceGetCount(imageIO)) {
                width = w
                height = h
                admission = Self.gifAdmission
                made.retainsGIFCompositor = true
            } else {
                return .invalid
            }
            guard ImageDecodeLimits.validOutput(width: width, height: height) else { return .invalid }
            let bytes = data.count * 9 + 65536 + width * height * 12
            guard bytes <= 256 * 1024 * 1024 else { return .invalid }
            cached = nil
            key = nil
            func reserve() -> [ImageDecodeServiceAdmission.Ticket]? {
                guard let ticket = admission.reserve(owner: id, bytes: 1), let memory = Self.memory.reserve(bytes: bytes) else { return nil }
                return [ticket, memory]
            }
            var retention = reserve()
            while retention == nil, options.webPSession, Self.evictWebPSession(excluding: id) { retention = reserve() }
            guard let retention = retention else { return .busy }
            made.retention = retention
            key = data as NSData
            cached = made
            touch(made)
            return .ready(made)
        }
    }

    private static let sources = ImageDecodeCache<NSData, Source>(maximumCost: 32 * 1024 * 1024, maximumCount: 16, maximumAge: 120)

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

    private static func decode(_ encodedData: Data, options: DecodeOptions, session: SourceSession?, workingSet: ImageDecodeWorkingSet, retainOutput: ((ImageDecodeServiceAdmission.Ticket) -> Void)?) throws -> ImageDecodeReply? {
        let pluginImageType = options.format.pluginImageType
        if pluginImageType != nil, !options.format.permitsPluginImageData(encodedData) { return nil }
        let compressed = options.format != .stickerThumbnail && encodedData.starts(with: [0x1f, 0x8b])
        let raster = options.format == .automatic || options.format == .webP || pluginImageType != nil
        let initialBytes = encodedData.count + options.slotBytes + (options.displayColorSpace?.profile.count ?? 0)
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
            guard !data.isEmpty, data.count <= 16 * 1024 else { return nil }
            let alphabet = Array("AACAAAAHAAALMAAAQASTAVAAAZaacaaaahaaalmaaaqastava.az0123456789-,".utf8)
            let size = options.size
            let factor = max(size.width, size.height) / options.stickerSide
            var svg = #"<svg width="\#(size.width)" height="\#(size.height)"><path transform="scale(\#(factor))" d="M"#
            for byte in data {
                if byte >= 192 {
                    svg.unicodeScalars.append(Unicode.Scalar(alphabet[Int(byte) - 192]))
                } else {
                    if byte >= 64 { svg += byte < 128 ? "-" : "," }
                    svg += String(byte & 63)
                }
            }
            svg += #"z"/></svg>"#
            return try self.svg(Data(svg.utf8), options: options, workingSet: workingSet, retainOutput: retainOutput)
        case .svg, .svgNano, .svgPrepared, .svgSlots:
            return try svg(data, options: options, workingSet: workingSet, retainOutput: retainOutput)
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
                switch session.source(data: data, options: options) {
                case let .ready(value): made = value
                case .busy: throw ImageDecodeWorkingSet.Failure.busy
                case .invalid: return nil
                }
            } else {
                guard let value = Source(data: data, options: options) else { return nil }
                made = value
            }
            source = made
            if let webP = made.webP {
                guard ImageDecodeLimits.validOutput(width: Int(webP.width), height: Int(webP.height)) else { return nil }
                let cost = data.count * 9 + 65536 + Int(webP.width) * Int(webP.height) * 12
                if !options.incremental && !options.gifSession && !options.webPSession { sources.insert(made, forKey: key, cost: cost) }
            }
        }
        guard source.lock.try() || source.lock.lock(before: Date(timeIntervalSinceNow: 0.25)) else { throw ImageDecodeWorkingSet.Failure.busy }
        defer { source.lock.unlock() }
        if let webP = source.webP { return try webPImage(webP, options: options, workingSet: workingSet, retainOutput: retainOutput) }
        guard let imageIO = source.imageIO else { return nil }
        let sourceType = CGImageSourceGetType(imageIO) as String?
        if let pluginImageType, sourceType != pluginImageType || CGImageSourceGetCount(imageIO) != 1 || CGImageSourceGetStatus(imageIO) != .statusComplete {
            return nil
        }
        if !compressed {
            try workingSet.reserve(max(0, ImageDecodeWorkingSet.parserBytes(inputBytes: data.count, type: sourceType) - parserBytes))
        }
        if sourceType == "com.adobe.pdf" {
            return try pdf(data, options: options, workingSet: workingSet, retainOutput: retainOutput)
        }
        let count = CGImageSourceGetCount(imageIO)
        guard ImageDecodeLimits.validFrame(options.index, count: count),
              let raw = CGImageSourceCopyPropertiesAtIndex(imageIO, options.index, nil) as? [String: Any],
              let width = raw[kCGImagePropertyPixelWidth as String] as? Int, let height = raw[kCGImagePropertyPixelHeight as String] as? Int,
              let requestedMaximum = ImageDecodeLimits.thumbnailMaximum(width: width, height: height, requested: options.maximum) else { return nil }
        if pluginImageType != nil, max(width, height) > ImageDecodeLimits.maximumPluginImageSide { return nil }
        let orientation = (raw[kCGImagePropertyOrientation as String] as? Int) ?? 1
        var metadata = Self.metadata(width: width, height: height, count: count, orientation: orientation, type: sourceType, properties: ImageDecodeLimits.filteredProperties(raw, skippingInvalidProperties: true) ?? [:])
        if options.probe { return metadata }
        let depth = (raw[kCGImagePropertyDepth as String] as? Int) ?? 16
        guard (1 ... 32).contains(depth) else { return nil }
        let thumbnail = options.thumbnail || max(width, height) > options.maximum || !ImageDecodeLimits.validOutput(width: width, height: height)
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
                if let previous = source.previousGIFFrame, previous != options.index { CGImageSourceRemoveCacheAtIndex(imageIO, previous) }
                source.previousGIFFrame = options.index
            } else {
                CGImageSourceRemoveCacheAtIndex(imageIO, options.index)
            }
        }
        let image: CGImage?
        if thumbnail {
            var settings: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: options.transform, kCGImageSourceThumbnailMaxPixelSize: maximum, kCGImageSourceShouldCache: source.retainsGIFCompositor]
            let factor = ImageDecodeWorkingSet.subsampleFactor(width: width, height: height, maximum: maximum)
            if factor > 1, ImageDecodeWorkingSet.supportsImageIOSubsampling(type: sourceType) { settings[kCGImageSourceSubsampleFactor] = factor }
            image = CGImageSourceCreateThumbnailAtIndex(imageIO, options.index, settings as CFDictionary)
        } else {
            image = CGImageSourceCreateImageAtIndex(imageIO, options.index, [kCGImageSourceShouldCache: source.retainsGIFCompositor] as CFDictionary)
        }
        guard let image = image, !thumbnail || (image.width <= maximum && image.height <= maximum), image.bitsPerComponent <= 32 else { return nil }
        let actualRasterBytes = ImageDecodeWorkingSet.rasterBytes(width: image.width, height: image.height, webP: false, bitsPerComponent: image.bitsPerComponent)
        try workingSet.reserve(max(0, actualRasterBytes - reservedRasterBytes))
        metadata.orientation = orientation
        return try render(image, options: options, metadata: metadata, retainOutput: retainOutput)
    }

    private static func pdf(_ data: Data, options: DecodeOptions, workingSet: ImageDecodeWorkingSet, retainOutput: ((ImageDecodeServiceAdmission.Ticket) -> Void)?) throws -> ImageDecodeReply? {
        let resources = try ImageDecodePDFResources(data: data, workingSet: workingSet)
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider), document.isUnlocked,
              ImageDecodeLimits.validFrame(options.index, count: document.numberOfPages),
              let page = document.page(at: options.index + 1) else { return nil }
        let box = page.getBoxRect(.cropBox).intersection(page.getBoxRect(.mediaBox))
        guard [box.minX, box.minY, box.width, box.height].allSatisfy({ $0.isFinite }),
              box.width > 0, box.height > 0, box.width <= 65536, box.height <= 65536,
              page.rotationAngle % 90 == 0 else { return nil }
        let rotated = page.rotationAngle % 180 != 0
        let width = max(1, Int((rotated ? box.height : box.width).rounded())), height = max(1, Int((rotated ? box.width : box.height).rounded()))
        let colorSpace: ImageDecodeNamedColorSpace = options.preserveSourceColorSpace ? .extendedLinearSRGB : .sRGB
        guard let maximum = ImageDecodeLimits.thumbnailMaximum(width: width, height: height, requested: options.maximum, bytesPerPixel: colorSpace.bytesPerPixel) else { return nil }
        let properties: [String: Any] = [kCGImagePropertyPixelWidth as String: width, kCGImagePropertyPixelHeight as String: height]
        let metadata = Self.metadata(width: width, height: height, count: document.numberOfPages, type: "com.adobe.pdf", properties: properties)
        if options.probe { return metadata }
        let ratio = min(1, Double(maximum) / Double(max(width, height)))
        let rasterWidth = max(1, Int(Double(width) * ratio)), rasterHeight = max(1, Int(Double(height) * ratio))
        let rowBytes = ImageDecodeLimits.bytesPerRow(width: rasterWidth, bytesPerPixel: colorSpace.bytesPerPixel)
        try workingSet.reserve(rowBytes * rasterHeight * 2 + outputBytes(width: width, height: height, maximum: maximum, bytesPerPixel: colorSpace.bytesPerPixel))
        try resources.reserve(page: page)
        guard let pixels = HeapBytes.render(width: rasterWidth, height: rasterHeight, bitsPerComponent: colorSpace.bitsPerComponent, bytesPerRow: rowBytes, space: colorSpace.colorSpace, bitmapInfo: colorSpace.bitmapInfo, limit: ImageDecodeLimits.maximumOutputBytes, draw: { context in
            let bounds = CGRect(x: 0, y: 0, width: rasterWidth, height: rasterHeight)
            context.concatenate(page.getDrawingTransform(.cropBox, rect: bounds, rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(page)
            return true
        }),
              let pixelProvider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(width: rasterWidth, height: rasterHeight, bitsPerComponent: colorSpace.bitsPerComponent, bitsPerPixel: colorSpace.bytesPerPixel * 8, bytesPerRow: rowBytes, space: colorSpace.colorSpace, bitmapInfo: CGBitmapInfo(rawValue: colorSpace.bitmapInfo), provider: pixelProvider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return try render(image, options: options, metadata: metadata, retainOutput: retainOutput)
    }

    private static func metadata(width: Int, height: Int, count: Int = 1, orientation: Int = 1, type: String?, properties: [String: Any]) -> ImageDecodeReply {
        var metadata = ImageDecodeReply(width: width, height: height)
        metadata.count = count
        metadata.orientation = min(8, max(1, orientation))
        metadata.type = type
        metadata.properties = properties
        return metadata
    }

    private static func webPImage(_ decoder: ImageDecodeWebP, options: DecodeOptions, workingSet: ImageDecodeWorkingSet, retainOutput: ((ImageDecodeServiceAdmission.Ticket) -> Void)?) throws -> ImageDecodeReply? {
        let width = Int(decoder.width), height = Int(decoder.height), count = Int(decoder.frameCount)
        guard ImageDecodeLimits.validOutput(width: width, height: height), ImageDecodeLimits.validFrame(options.index, count: count) else { return nil }
        let properties: [String: Any] = [kCGImagePropertyPixelWidth as String: width, kCGImagePropertyPixelHeight as String: height, "duration": decoder.frameDuration(at: UInt(options.index))]
        let metadata = Self.metadata(width: width, height: height, count: count, type: "org.webmproject.webp", properties: properties)
        if options.probe { return metadata }
        try workingSet.reserve(ImageDecodeWorkingSet.rasterBytes(width: width, height: height, webP: true) + outputBytes(width: width, height: height, maximum: options.maximum, bytesPerPixel: options.preserveSourceColorSpace ? 8 : 4))
        guard let image = decoder.createFrame(at: UInt(options.index)) else { return nil }
        return try render(image, options: options, metadata: metadata, retainOutput: retainOutput)
    }

    private static func svg(_ data: Data, options: DecodeOptions, workingSet: ImageDecodeWorkingSet, retainOutput: ((ImageDecodeServiceAdmission.Ticket) -> Void)?) throws -> ImageDecodeReply? {
        let width = Int(ceil(options.size.width * options.scale)), height = Int(ceil(options.size.height * options.scale))
        guard ImageDecodeLimits.validOutput(width: width, height: height), data.count <= 16 * 1024 * 1024 else { return nil }
        let parserBytes = ImageDecodeWorkingSet.svgParserBytes(inputBytes: data.count)
        try workingSet.reserve(parserBytes * 2 + width * height * 8 + outputBytes(width: width, height: height, maximum: options.maximum, bytesPerPixel: options.preserveSourceColorSpace ? 8 : 4) + options.slotBytes)
        SvgSetWorkingMemoryLimit(UInt(parserBytes))
        defer { SvgSetWorkingMemoryLimit(0) }
        if options.format != .svgPrepared {
            guard validSVGText(data) else { return nil }
        }
        if options.format == .svgSlots {
            guard let values = svgSlotsDataFromSVG(data, options.size) as? [String: Any], let filtered = ImageDecodeLimits.filteredProperties(values) else { return nil }
            return metadata(width: width, height: height, type: "public.svg-image", properties: filtered)
        }
        let image: CGImage?
        switch options.format {
        case .svgNano:
            let slots: [[AnyHashable: Any]] = options.slots.compactMap { slot in
                guard let provider = CGDataProvider(data: slot.pixels as CFData), let image = CGImage(width: slot.width, height: slot.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: slot.width * 4, space: ImageDecodeLimits.colorSpace, bitmapInfo: CGBitmapInfo(rawValue: ImageDecodeLimits.bitmapInfo), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
                return ["cgImage": image, "pattern": slot.pattern]
            }
            image = createSvgImageNano(data, CGSize(width: width, height: height), slots)
        case .svgPrepared:
            guard validPreparedSVG(data) else { return nil }
            image = createPreparedSvgImage(data, options.size, options.background, CGFloat(options.scale))
        default:
            image = createSvgImage(data, options.size, options.background, options.foreground, CGFloat(options.scale), options.opaque)
        }
        guard let image = image, !SvgWorkingMemoryLimitExceeded() else { return nil }
        return try render(image, options: options, metadata: metadata(width: width, height: height, type: "public.svg-image", properties: [:]), retainOutput: retainOutput)
    }

    static func validSVGText(_ data: Data) -> Bool {
        guard !data.contains(0), let text = String(data: data, encoding: .utf8),
              !text.contains("<!ENTITY"), !text.contains("<!DOCTYPE") else { return false }
        let document = text.drop { $0 == "\u{feff}" || $0.isWhitespace }
        guard document.hasPrefix("<?xml") else { return true }
        guard let end = document.range(of: "?>") else { return false }
        let declaration = document[..<end.lowerBound]
        guard let encodingKey = declaration.range(of: "encoding") else { return true }
        let assignment = declaration[encodingKey.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard assignment.first == "=" else { return false }
        let quoted = assignment.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
        guard let quote = quoted.first, quote == "\"" || quote == "'",
              let endQuote = quoted.dropFirst().firstIndex(of: quote) else { return false }
        let encoding = quoted[quoted.index(after: quoted.startIndex) ..< endQuote].lowercased()
        return ["utf-8", "utf8", "us-ascii", "ascii"].contains(encoding)
    }

    static func validPreparedSVG(_ data: Data) -> Bool {
        let bytes = [UInt8](data)
        guard bytes.count >= 8 else { return false }
        func word(_ offset: Int) -> UInt32 {
            return UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
        }
        guard ImageDecodeLimits.validSource(width: Int(word(0)), height: Int(word(4))) else { return false }
        var offset = 8
        while offset < bytes.count {
            let command = bytes[offset]
            offset += 1
            let count: Int
            let floats: [Int]
            switch command {
            case 1: count = 1; floats = []
            case 2: count = 11; floats = [1, 5]
            case 3, 7 ... 10: count = 0; floats = []
            case 4, 5: count = 8; floats = [0, 4]
            case 6: count = 24; floats = [0, 4, 8, 12, 16, 20]
            default: return false
            }
            guard count <= bytes.count - offset else { return false }
            for index in floats {
                let value = Float(bitPattern: word(offset + index))
                guard value.isFinite, abs(value) <= 1_000_000 else { return false }
            }
            if command == 2 && (bytes[offset + 9] > 2 || bytes[offset + 10] > 2) { return false }
            offset += count
        }
        return true
    }

    private static func outputBytes(width: Int, height: Int, maximum: Int, bytesPerPixel: Int) -> Int {
        let ratio = min(1, Double(maximum) / Double(max(width, height)))
        let outputWidth = max(1, Int(ceil(Double(width) * ratio)))
        let outputHeight = max(1, Int(ceil(Double(height) * ratio)))
        return max(ImageDecodeLimits.bytesPerRow(width: outputWidth, bytesPerPixel: bytesPerPixel) * outputHeight, ImageDecodeLimits.bytesPerRow(width: outputHeight, bytesPerPixel: bytesPerPixel) * outputWidth) * 2
    }

    private static func render(_ image: CGImage, options: DecodeOptions, metadata: ImageDecodeReply, retainOutput: ((ImageDecodeServiceAdmission.Ticket) -> Void)?) throws -> ImageDecodeReply? {
        let namedColorSpace = options.preserveSourceColorSpace ? ImageDecodeNamedColorSpace.preserving(image.colorSpace) : nil
        let preserveEightBits = options.preserveSourceBitDepth && image.bitsPerComponent <= 8 && namedColorSpace != .extendedLinearSRGB
        let bytesPerPixel = preserveEightBits ? 4 : (namedColorSpace?.bytesPerPixel ?? 4)
        guard let maximum = ImageDecodeLimits.thumbnailMaximum(width: image.width, height: image.height, requested: options.maximum, bytesPerPixel: bytesPerPixel) else { return nil }
        let ratio = min(1, Double(maximum) / Double(max(image.width, image.height)))
        let width = max(1, Int(Double(image.width) * ratio)), height = max(1, Int(Double(image.height) * ratio))
        guard ImageDecodeLimits.validOutput(width: width, height: height, bytesPerPixel: bytesPerPixel) else { return nil }
        let rowBytes = ImageDecodeLimits.bytesPerRow(width: width, bytesPerPixel: bytesPerPixel)
        guard rowBytes * height <= ImageDecodeLimits.maximumOutputBytes else { return nil }
        guard let ticket = outputBudget.reserve(bytes: rowBytes * height) else { throw ImageDecodeWorkingSet.Failure.busy }
        defer { withExtendedLifetime(ticket) {} }
        let colorSpace = namedColorSpace?.colorSpace ?? options.displayColorSpace?.colorSpace ?? ImageDecodeLimits.colorSpace
        guard let pixels = pixels(image, width: width, height: height, colorSpace: colorSpace, namedColorSpace: preserveEightBits ? nil : namedColorSpace) else { return nil }
        retainOutput?(ticket)
        var reply = metadata
        (reply.surface, reply.pixels, reply.pixelWidth, reply.pixelHeight, reply.rowBytes) = pixels
        reply.opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        reply.namedColorSpace = namedColorSpace?.rawValue
        reply.sourceBitsPerComponent = preserveEightBits ? 8 : nil
        reply.colorSpace = options.displayColorSpace?.profile
        return reply
    }

    private static func pixels(_ image: CGImage, width: Int, height: Int, colorSpace: CGColorSpace, namedColorSpace: ImageDecodeNamedColorSpace?) -> (IOSurface?, Data?, Int, Int, Int)? {
        let bytesPerPixel = namedColorSpace?.bytesPerPixel ?? 4
        let rowBytes = ImageDecodeLimits.bytesPerRow(width: width, bytesPerPixel: bytesPerPixel)
        let staged = namedColorSpace == nil ? ImageDecodeDisplayConversion.converter(source: image, destination: colorSpace) : nil
        let conversion = staged?.converter
        let drawSpace = staged?.source ?? colorSpace
        if bytesPerPixel == 4, surfacesAvailable, let surface = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .bytesPerRow: rowBytes, .pixelFormat: 0x42475241]), ImageDecodeLimits.validSurface(surface), surface.lock(options: [], seed: nil) == kIOReturnSuccess {
            defer { surface.unlock(options: [], seed: nil) }
            func draw(_ space: CGColorSpace, convertingWith converter: CFTypeRef?) -> Bool {
                guard let context = SurfaceBytes.context(surface, width: width, height: height, bytesPerRow: surface.bytesPerRow, space: space, bitmapInfo: ImageDecodeLimits.bitmapInfo) else { return false }
                context.setBlendMode(.copy)
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                guard let converter else { return true }
                return ImageDecodeConvertBitmapContextInPlace(converter, context)
            }
            if let conversion, draw(drawSpace, convertingWith: conversion) {
                return (surface, nil, width, height, surface.bytesPerRow)
            }
            if conversion != nil {
                SurfaceBytes.zero(surface)
            }
            guard draw(colorSpace, convertingWith: nil) else { return nil }
            return (surface, nil, width, height, surface.bytesPerRow)
        }
        guard height > 0, rowBytes <= ImageDecodeLimits.maximumOutputBytes / height else { return nil }
        func render(_ space: CGColorSpace, convertingWith converter: CFTypeRef?) -> Data? {
            HeapBytes.render(width: width, height: height, bitsPerComponent: namedColorSpace?.bitsPerComponent ?? 8, bytesPerRow: rowBytes, space: space, bitmapInfo: namedColorSpace?.bitmapInfo ?? ImageDecodeLimits.bitmapInfo, limit: ImageDecodeLimits.maximumOutputBytes) { context in
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                guard let converter else { return true }
                return ImageDecodeConvertBitmapContextInPlace(converter, context)
            }
        }
        guard let pixels = conversion.flatMap({ render(drawSpace, convertingWith: $0) }) ?? render(colorSpace, convertingWith: nil), pixels.count == rowBytes * height else { return nil }
        return (nil, pixels, width, height, rowBytes)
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
