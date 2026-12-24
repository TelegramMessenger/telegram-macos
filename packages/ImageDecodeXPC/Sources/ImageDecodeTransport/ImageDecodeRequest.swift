import Foundation
#if canImport(IsolatedBulk)
import IsolatedBulk
#endif
import PlatformServices

public struct ImageDecodeRequest {
    public static let maximumEndedSessions = 16
    static let maximumSlots = 16
    public var options: ImageDecodeOptions
    public var profile: Data?
    public var restrictsFormats: Bool
    public var session: UInt64
    public var endedSessions: [UInt64]
    public var source: Data

    public init(_ source: Data, options: ImageDecodeOptions, restrictsFormats: Bool = ImageDecodeImageIOPolicy.formatsRestricted,
                session: UInt64 = 0, endedSessions: [UInt64] = []) {
        self.source = source
        self.options = options
        profile = options.displayColorSpace?.profile
        self.restrictsFormats = restrictsFormats
        self.session = session
        self.endedSessions = endedSessions
    }

    public init?(_ message: IsolatedMessage) {
        guard let parts = ImageDecodeBulkMessage(message), Self.hasOnlyBytes(parts), (1 ... ImageDecodeLimits.maximumInputBytes).contains(parts.count),
              let source = Self.source(of: parts) else { return nil }
        self.init(parts, source: source)
    }

    init?(describing message: IsolatedMessage) {
        guard let parts = ImageDecodeBulkMessage(message) else { return nil }
        self.init(parts, source: Data())
    }

    private init?(_ parts: ImageDecodeBulkMessage, source: Data) {
        guard let request = IsolatedReader.read(parts.head, { try ImageDecodeRequest(&$0, source: source) }) else { return nil }
        self = request
    }

    static func accepts(_ message: IsolatedMessage) -> Bool {
        guard let parts = ImageDecodeBulkMessage(message), hasOnlyBytes(parts) else { return false }
        return (1 ... ImageDecodeLimits.maximumInputBytes).contains(parts.count)
    }

    public var hasValidOptions: Bool {
        let maximum = options.maxPixelSize, format = options.format, scale = options.scale
        guard maximum > 0, maximum <= ImageDecodeLimits.maximumSide, (0 ..< ImageDecodeLimits.maximumFrames).contains(options.frameIndex) else { return false }
        let width = Double(options.outputSize.width), height = Double(options.outputSize.height), side = Double(ImageDecodeLimits.maximumSide)
        guard width.isFinite, height.isFinite, scale.isFinite, width > 0, height > 0, scale > 0, scale <= 4, width * scale <= side, height * scale <= side else { return false }
        if format != .automatic && format != .webP && format.pluginImageType == nil && !ImageDecodeLimits.validOutput(width: Int(ceil(width * scale)), height: Int(ceil(height * scale))) { return false }
        guard options.svgSlots.count <= Self.maximumSlots, options.slotBytes <= 16 * 1024 * 1024, (1 ... 65536).contains(options.stickerSide ?? 512),
              !options.preserveSourceColorSpace || profile == nil else { return false }
        if format.pluginImageType != nil {
            guard maximum <= ImageDecodeLimits.maximumPluginImageSide, options.frameIndex == 0, !options.incremental,
                  !options.gifSession, !options.webPSession, !options.preserveSourceColorSpace, !options.preserveSourceBitDepth,
                  profile == nil, options.svgSlots.isEmpty else { return false }
        }
        if options.gifSession && (format != .automatic || options.incremental) { return false }
        return !options.webPSession || ((format == .automatic || format == .webP) && !options.incremental && !options.gifSession)
    }

    public var message: IsolatedMessage {
        var head = IsolatedWriter()
        head.put(Int64(options.maxPixelSize))
        head.put(Int64(options.frameIndex))
        head.put(UInt8(options.format.rawValue))
        for flag in [options.thumbnail, options.transform, options.incremental, options.probeOnly, options.opaque, options.gifSession, options.webPSession,
                     options.preserveSourceColorSpace, options.preserveSourceBitDepth, restrictsFormats] { head.put(flag) }
        head.put(options.size) {
            $0.put(Double($1.width))
            $0.put(Double($1.height))
        }
        head.put(options.stickerSide) { $0.put($1) }
        head.put(options.scale)
        for color in [options.backgroundRGBA, options.foregroundRGBA] { head.put(color) { $0.put($1) { $0.put($1) } } }
        head.put(profile) { $0.put($1) }
        head.put(session)
        head.put(endedSessions) { $0.put($1) }
        head.put(options.svgSlots) {
            $0.put(UInt32(clamping: $1.width))
            $0.put(UInt32(clamping: $1.height))
            $0.put($1.pattern)
            $0.put($1.pixels)
        }
        return Self.bulkMessage(head: head.data, bulk: source)
    }

    private init(_ reader: inout IsolatedReader, source: Data) throws {
        var options = ImageDecodeOptions(maxPixelSize: Int(try reader.integer(in: 1 ... Int64(ImageDecodeLimits.maximumSide))),
                                         frameIndex: Int(try reader.integer(in: 0 ... Int64(ImageDecodeLimits.maximumFrames - 1))))
        guard let format = ImageDecodeFormat(rawValue: Int(try reader.integer(UInt8.self))) else { throw IsolatedFailureCode.malformedInput }
        options.format = format
        options.thumbnail = try reader.bool()
        options.transform = try reader.bool()
        options.incremental = try reader.bool()
        options.probeOnly = try reader.bool()
        options.opaque = try reader.bool()
        options.gifSession = try reader.bool()
        options.webPSession = try reader.bool()
        options.preserveSourceColorSpace = try reader.bool()
        options.preserveSourceBitDepth = try reader.bool()
        restrictsFormats = try reader.bool()
        options.size = try reader.optional { CGSize(width: try $0.double(), height: try $0.double()) }
        options.stickerSide = try reader.optional { try $0.double() }
        options.scale = try reader.double()
        options.backgroundRGBA = try reader.optional { try $0.array(maximum: 4) { try $0.double() } }
        options.foregroundRGBA = try reader.optional { try $0.array(maximum: 4) { try $0.double() } }
        profile = try reader.optional { try $0.bytes(maximum: ImageDecodeLimits.maximumColorSpaceBytes) }
        session = try reader.integer()
        endedSessions = try reader.array(maximum: Self.maximumEndedSessions) { try $0.integer() }
        options.svgSlots = try reader.array(maximum: Self.maximumSlots) { reader in
            let width = Int(try reader.integer(UInt32.self)), height = Int(try reader.integer(UInt32.self)), pattern = try reader.bool()
            let pixels = try reader.slice(maximum: ImageDecodeSVGSlot.maximumBytes)
            guard let slot = ImageDecodeSVGSlot(pixels: pixels, width: width, height: height, pattern: pattern) else { throw IsolatedFailureCode.malformedInput }
            return slot
        }
        self.options = options
        self.source = source
    }
}
