import Foundation
import PlatformServices
@_exported import ImageDecodeValidation

public struct ImageDecodeColorSpace: Hashable {
    public let profile: Data
    public var space: PlatformColorSpace {
        #if canImport(CoreGraphics)
        return .profile(profile)
        #else
        if profile == PlatformColorSpace.sRGB.portableProfile { return .sRGB }
        if profile == PlatformColorSpace.displayP3.portableProfile { return .displayP3 }
        return .profile(profile)
        #endif
    }

    private static let cache = MemoryCache<NSData, ImageDecodeColorSpace>(maximumCost: 4 * 1024 * 1024, maximumCount: 8, maximumAge: 120, waitsOnMainThread: false)

    public init?(iccData: Data) {
        guard !iccData.isEmpty, iccData.count <= ImageDecodeLimits.maximumColorSpaceBytes, ImageDecodeLimits.acceptsProfile(iccData) else { return nil }
        self.profile = iccData
    }

    public static func cached(iccData: Data) -> ImageDecodeColorSpace? {
        guard !iccData.isEmpty, iccData.count <= ImageDecodeLimits.maximumColorSpaceBytes else { return nil }
        let key = iccData as NSData
        if let cached = cache.value(forKey: key) { return cached }
        guard let space = ImageDecodeColorSpace(iccData: iccData) else { return nil }
        cache.insert(space, forKey: key, cost: iccData.count)
        return space
    }
}

public enum ImageDecodeNamedColorSpace: Int, CaseIterable {
    case sRGB = 1
    case displayP3
    case adobeRGB1998
    case itur2020
    case extendedLinearSRGB

    public var space: PlatformColorSpace {
        switch self {
        case .sRGB: return .sRGB
        case .displayP3: return .displayP3
        case .adobeRGB1998: return .named("kCGColorSpaceAdobeRGB1998")
        case .itur2020: return .named("kCGColorSpaceITUR_2020")
        case .extendedLinearSRGB: return .named("kCGColorSpaceExtendedLinearSRGB")
        }
    }

    public var bitsPerComponent: Int { self == .sRGB ? 8 : 16 }
    public var bytesPerPixel: Int { self == .sRGB ? 4 : 8 }
    public var format: PlatformPixelFormat { self == .sRGB ? .bgra8 : self == .extendedLinearSRGB ? .rgba16Float : .rgba16 }
}

public struct ImageDecodeSVGSlot: Hashable {
    static let maximumBytes = 4 * 1024 * 1024
    public let pixels: Data
    public let width: Int
    public let height: Int
    public let pattern: Bool

    public init?(pixels: Data, width: Int, height: Int, pattern: Bool) {
        guard ImageDecodeLimits.validOutput(width: width, height: height), pixels.count == width * height * 4, pixels.count <= Self.maximumBytes else { return nil }
        self.pixels = pixels
        self.width = width
        self.height = height
        self.pattern = pattern
    }
}

public struct ImageDecodeOptions: Hashable {
    public var maxPixelSize: Int
    public var frameIndex: Int
    public var thumbnail: Bool
    public var transform: Bool
    public var incremental: Bool
    public var probeOnly: Bool
    public var format: ImageDecodeFormat
    private var dimensions: SIMD2<Double>?
    public var size: CGSize? {
        get { dimensions.map { CGSize(width: $0.x, height: $0.y) } }
        set { dimensions = newValue.map { SIMD2(Double($0.width), Double($0.height)) } }
    }
    public var stickerSide: Double?
    public var scale: Double = 1
    public var backgroundRGBA: [Double]?
    public var foregroundRGBA: [Double]?
    public var opaque = false
    public var svgSlots: [ImageDecodeSVGSlot] = []
    public var gifSession = false
    public var webPSession = false
    public var displayColorSpace: ImageDecodeColorSpace?
    public var preserveSourceColorSpace = false
    public var preserveSourceBitDepth = false
    public var sourceIdentity: String?

    public init(maxPixelSize: Int = 4096, frameIndex: Int = 0, thumbnail: Bool = true, transform: Bool = true, incremental: Bool = false, probeOnly: Bool = false, format: ImageDecodeFormat = .automatic) {
        self.maxPixelSize = maxPixelSize
        self.frameIndex = frameIndex
        self.thumbnail = thumbnail
        self.transform = transform
        self.incremental = incremental
        self.probeOnly = probeOnly
        self.format = format
    }

    public var expectsPixels: Bool { !probeOnly && format != .svgSlots }
    public var outputSize: CGSize { size ?? CGSize(width: maxPixelSize, height: maxPixelSize) }
    public var slotBytes: Int { svgSlots.reduce(0) { $0 + $1.pixels.count } }

    public static func validRGBA(_ values: [Double]?) -> (red: Double, green: Double, blue: Double, alpha: Double)? {
        guard let values, values.count == 4, values.allSatisfy({ (0 ... 1).contains($0) }) else { return nil }
        return (values[0], values[1], values[2], values[3])
    }

    public func inputBytes(sourceBytes: Int, profileBytes: Int? = nil) -> Int {
        sourceBytes + slotBytes + (profileBytes ?? displayColorSpace?.profile.count ?? 0)
    }

    public func hasValidPluginImage(hasProfile: Bool) -> Bool {
        maxPixelSize <= ImageDecodeLimits.maximumPluginImageSide && frameIndex == 0 && !incremental &&
            !gifSession && !webPSession && !preserveSourceColorSpace && !preserveSourceBitDepth &&
            !hasProfile && svgSlots.isEmpty
    }
}

public struct ImageDecodeResult {
    public let raster: PlatformImage?
    public let properties: [String: Any]
    public let frameCount: Int
    public let typeIdentifier: String?
    public let originalSize: CGSize
    public let orientation: Int

    public init?(_ reply: ImageDecodeReply, options: ImageDecodeOptions = ImageDecodeOptions(maxPixelSize: ImageDecodeLimits.maximumSide), expectsPixels: Bool? = nil) {
        guard let layout = ImageDecodeLayout(reply, options: options, profile: options.displayColorSpace?.profile, expectsPixels: expectsPixels) else { return nil }
        raster = reply.raster(layout, colorSpace: options.displayColorSpace?.space ?? layout.sourceColorSpace?.space ?? .sRGB)
        guard raster != nil || !reply.hasPixels else { return nil }
        properties = layout.properties
        frameCount = reply.count
        typeIdentifier = reply.type
        originalSize = CGSize(width: reply.width, height: reply.height)
        orientation = reply.orientation
    }

    public var gifFrameDuration: Double? {
        guard let gif = properties["{GIF}"] as? [String: Any] else { return nil }
        return (gif["UnclampedDelayTime"] as? NSNumber)?.doubleValue ?? (gif["DelayTime"] as? NSNumber)?.doubleValue ?? 0.1
    }
}

extension ImageDecodeReply {
    func carriedRaster(_ layout: ImageDecodeLayout, colorSpace: PlatformColorSpace) -> PlatformImage? {
        guard let pixels = copyPixels() else { return nil }
        let format = layout.bitsPerComponent == 8 ? .bgra8 : layout.sourceColorSpace?.format ?? .bgra8
        return PlatformImage(data: pixels, layout: PlatformPixelLayout(width: pixelWidth, height: pixelHeight, bytesPerRow: rowBytes, format: format, isOpaque: opaque, colorSpace: colorSpace))
    }
}

struct ImageDecodeLayout {
    let properties: [String: Any]
    let sourceColorSpace: ImageDecodeNamedColorSpace?
    let bitsPerComponent: Int

    var bytesPerPixel: Int { bitsPerComponent / 2 }

    init?(_ reply: ImageDecodeReply, options: ImageDecodeOptions, profile: Data?, expectsPixels: Bool?) {
        let maximumPixelSize = options.maxPixelSize, hasPixels = reply.hasPixels
        guard maximumPixelSize > 0, maximumPixelSize <= ImageDecodeLimits.maximumSide, reply.hasOneCarrier,
              ImageDecodeLimits.validSource(width: reply.width, height: reply.height), ImageDecodeLimits.validFrameCount(reply.count),
              (1 ... 8).contains(reply.orientation), expectsPixels.map({ $0 == hasPixels }) ?? true,
              reply.type.map({ $0.utf8.count <= 256 }) ?? true, !options.preserveSourceColorSpace || profile == nil,
              reply.properties.count <= 128, var properties = ImageDecodeLimits.filteredProperties(reply.properties) else { return nil }
        if properties["PixelWidth"] != nil { properties["PixelWidth"] = reply.width }
        if properties["PixelHeight"] != nil { properties["PixelHeight"] = reply.height }
        if properties["Orientation"] != nil { properties["Orientation"] = reply.orientation }
        for fields in [properties, properties["{GIF}"] as? [String: Any] ?? [:]] {
            for key in ["duration", "DelayTime", "UnclampedDelayTime"] {
                if let duration = fields[key] as? NSNumber, !(0 ... 86400).contains(duration.doubleValue) { return nil }
            }
        }
        self.properties = properties
        var sourceColorSpace: ImageDecodeNamedColorSpace?
        if hasPixels {
            guard reply.colorSpace == profile else { return nil }
            if options.preserveSourceColorSpace {
                guard let space = reply.namedColorSpace.flatMap(ImageDecodeNamedColorSpace.init(rawValue:)) else { return nil }
                sourceColorSpace = space
            } else if reply.namedColorSpace != nil {
                return nil
            }
        }
        self.sourceColorSpace = sourceColorSpace
        if let depth = reply.sourceBitsPerComponent {
            guard options.preserveSourceBitDepth, depth == 8, let sourceColorSpace, sourceColorSpace != .extendedLinearSRGB else { return nil }
            bitsPerComponent = depth
        } else {
            bitsPerComponent = sourceColorSpace?.bitsPerComponent ?? 8
        }
        #if canImport(IsolatedBulk)
        if let surface = reply.surface {
            guard bytesPerPixel == 4, ImageDecodeLimits.validSurface(surface), surface.width <= maximumPixelSize, surface.height <= maximumPixelSize else { return nil }
        }
        #endif
        if let count = reply.pixelCount {
            guard ImageDecodeLimits.validPixels(width: reply.pixelWidth, height: reply.pixelHeight, bytesPerPixel: bytesPerPixel, rowBytes: reply.rowBytes, byteCount: count, maximumPixelSize: maximumPixelSize) else { return nil }
        }
    }
}

extension ImageDecodeLimits {
    public static func bytesPerRow(width: Int, bytesPerPixel: Int = 4) -> Int {
        precondition(width > 0 && width <= maximumSide)
        return alignedRow((width * bytesPerPixel + 63) & ~63)
    }

    public static func thumbnailMaximum(width: Int, height: Int, requested: Int, bytesPerPixel: Int = 4) -> Int? {
        guard bytesPerPixel == 4 || bytesPerPixel == 8, validSource(width: width, height: height), requested > 0, requested <= maximumSide else { return nil }
        let larger = max(width, height)
        let areaScale = min(1, sqrt(Double(maximumCarriedBytes / bytesPerPixel) / Double(width * height)))
        var maximum = max(1, min(requested, Int(Double(larger) * areaScale)))
        while true {
            let outputWidth = max(1, (width * maximum + larger - 1) / larger)
            let outputHeight = max(1, (height * maximum + larger - 1) / larger)
            if bytesPerRow(width: outputWidth, bytesPerPixel: bytesPerPixel) * outputHeight <= maximumCarriedBytes,
               bytesPerRow(width: outputHeight, bytesPerPixel: bytesPerPixel) * outputWidth <= maximumCarriedBytes { break }
            maximum -= 1
        }
        return maximum
    }

    public static func filteredProperties(_ properties: [String: Any], depth: Int = 0, skippingInvalidProperties: Bool = false) -> [String: Any]? {
        var nodes = maximumPropertyNodes
        var bytes = 256 * 1024
        func filterItem(_ value: Any, depth: Int) -> Any?? {
            if let number = value as? NSNumber {
                guard number.doubleValue.isFinite else { return nil }
                bytes -= 8
                return .some(number)
            }
            if let string = value as? String {
                let stringBytes = string.utf8.count
                guard stringBytes <= 1024 else { return nil }
                bytes -= stringBytes
                return .some(string)
            }
            if let dictionary = value as? NSDictionary {
                guard dictionary.count <= 128, let fields = dictionary as? [String: Any], let filtered = filter(fields, depth: depth + 1) else { return nil }
                return .some(filtered)
            }
            return .some(nil)
        }
        func filter(_ properties: [String: Any], depth: Int) -> [String: Any]? {
            guard depth < maximumPropertyDepth, properties.count <= 128 else { return nil }
            var result: [String: Any] = [:]
            for (key, value) in properties {
                let keyBytes = key.utf8.count
                nodes -= 1
                bytes -= keyBytes
                guard nodes >= 0, bytes >= 0, keyBytes <= 256 else { return nil }
                if let array = value as? NSArray {
                    guard array.count <= 256 else { return nil }
                    nodes -= array.count
                    guard nodes >= 0 else { return nil }
                    var values: [Any] = []
                    for element in array {
                        guard let filtered = filterItem(element, depth: depth), let item = filtered else { return nil }
                        values.append(item)
                    }
                    result[key] = values
                } else {
                    guard let filtered = filterItem(value, depth: depth) else { return nil }
                    if let item = filtered { result[key] = item }
                }
                guard nodes >= 0, bytes >= 0 else { return nil }
            }
            return result
        }
        if skippingInvalidProperties {
            if let filtered = filter(properties, depth: depth) { return filtered }
            nodes = maximumPropertyNodes
            bytes = 256 * 1024
            guard depth < maximumPropertyDepth, properties.count <= 128 else { return nil }
            var result: [String: Any] = [:]
            for (key, value) in properties {
                let previousNodes = nodes
                let previousBytes = bytes
                if let filtered = filter([key: value], depth: depth) {
                    result[key] = filtered[key]
                } else {
                    nodes = previousNodes
                    bytes = previousBytes
                }
            }
            return result
        }
        return filter(properties, depth: depth)
    }
}
