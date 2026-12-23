import Foundation
import IOSurface
import IsolatedBulk
import PlatformServices
import BoundedMemory
import ImageDecodeTransportNative
@_exported import ImageDecodeValidation

public struct ImageDecodeColorSpace: Hashable {
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.profile == rhs.profile }
    public func hash(into hasher: inout Hasher) { hasher.combine(profile) }

    public let colorSpace: CGColorSpace
    public let profile: Data

    public init?(_ colorSpace: CGColorSpace) {
        guard colorSpace.model == .rgb, colorSpace.numberOfComponents == 3,
              let profile = colorSpace.copyICCData() as Data?, !profile.isEmpty,
              profile.count <= ImageDecodeLimits.maximumColorSpaceBytes else { return nil }
        self.colorSpace = colorSpace
        self.profile = profile
    }

    public init?(iccData: Data) {
        guard !iccData.isEmpty, iccData.count <= ImageDecodeLimits.maximumColorSpaceBytes,
              let colorSpace = CGColorSpace(iccData: iccData as CFData),
              colorSpace.model == .rgb, colorSpace.numberOfComponents == 3 else { return nil }
        self.colorSpace = colorSpace
        self.profile = iccData
    }

    public static let displayP3 = ImageDecodeColorSpace(ImageDecodeNamedColorSpace.displayP3.colorSpace)!
}

public enum ImageDecodeNamedColorSpace: Int, CaseIterable {
    case sRGB = 1
    case displayP3
    case adobeRGB1998
    case itur2020
    case extendedLinearSRGB

    public var colorSpace: CGColorSpace {
        let name: CFString
        switch self {
        case .sRGB: name = CGColorSpace.sRGB
        case .displayP3: name = CGColorSpace.displayP3
        case .adobeRGB1998: name = CGColorSpace.adobeRGB1998
        case .itur2020: name = CGColorSpace.itur_2020
        case .extendedLinearSRGB: name = CGColorSpace.extendedLinearSRGB
        }
        return CGColorSpace(name: name)!
    }

    public var bitsPerComponent: Int { self == .sRGB ? 8 : 16 }
    public var bytesPerPixel: Int { self == .sRGB ? 4 : 8 }
    public var bitmapInfo: UInt32 {
        if self == .sRGB { return ImageDecodeLimits.bitmapInfo }
        return CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue | (self == .extendedLinearSRGB ? CGBitmapInfo.floatComponents.rawValue : 0)
    }

    public static func preserving(_ space: CGColorSpace?) -> ImageDecodeNamedColorSpace {
        guard let space = space, space.model == .rgb else { return .sRGB }
        return allCases.first { CFEqual($0.colorSpace, space) } ?? .extendedLinearSRGB
    }
}

public struct ImageDecodeSVGSlot: Hashable {
    static let maximumBytes = 4 * 1024 * 1024
    public let pixels: Data
    public let width: Int
    public let height: Int
    public let pattern: Bool

    public init?(image: CGImage, pattern: Bool) {
        guard ImageDecodeLimits.validOutput(width: image.width, height: image.height), image.width * image.height * 4 <= Self.maximumBytes else { return nil }
        let count = image.width * image.height * 4
        guard let pixels = HeapBytes.render(width: image.width, height: image.height, bytesPerRow: image.width * 4, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo, limit: count, draw: { context in
            guard context.bytesPerRow * context.height == count else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }), pixels.count == count else { return nil }
        self.pixels = pixels
        self.width = image.width
        self.height = image.height
        self.pattern = pattern
    }

    init?(pixels: Data, width: Int, height: Int, pattern: Bool) {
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

    public init?(displayThumbnail maxPixelSize: CGFloat, colorSpace: CGColorSpace) {
        guard maxPixelSize.isFinite, maxPixelSize >= 1, maxPixelSize <= CGFloat(ImageDecodeLimits.maximumSide) else { return nil }
        self.init(maxPixelSize: Int(maxPixelSize), thumbnail: true, transform: true)
        if !CFEqual(colorSpace, ImageDecodeLimits.colorSpace) {
            guard let space = ImageDecodeColorSpace(colorSpace) else { return nil }
            self.displayColorSpace = space
        }
    }

    public var expectsPixels: Bool { !probeOnly && format != .svgSlots }
}

public struct ImageDecodeResult {
    public let image: CGImage?
    public let properties: [String: Any]
    public let frameCount: Int
    public let typeIdentifier: String?
    public let originalSize: CGSize
    public let orientation: Int

    public init?(_ reply: ImageDecodeReply, options: ImageDecodeOptions = ImageDecodeOptions(maxPixelSize: ImageDecodeLimits.maximumSide), expectsPixels: Bool? = nil) {
        guard let layout = ImageDecodeLayout(reply, options: options, profile: options.displayColorSpace?.profile, expectsPixels: expectsPixels) else { return nil }
        let colorSpace = options.displayColorSpace?.colorSpace ?? layout.sourceColorSpace?.colorSpace ?? ImageDecodeLimits.colorSpace
        if let surface = reply.surface {
            IOSurfaceRemoveAllValues(surface)
            image = ImageDecodeLimits.image(surface: surface, colorSpace: colorSpace, opaque: reply.opaque)
            guard image != nil else { return nil }
        } else if reply.pixelCount != nil {
            let bits = layout.bitsPerComponent
            guard let pixels = reply.copyPixels(), let provider = CGDataProvider(data: pixels as CFData) else { return nil }
            image = CGImage(width: reply.pixelWidth, height: reply.pixelHeight, bitsPerComponent: bits, bitsPerPixel: layout.bytesPerPixel * 8, bytesPerRow: reply.rowBytes, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: ImageDecodeLimits.imageBitmapInfo(opaque: reply.opaque, namedColorSpace: bits == 8 ? nil : layout.sourceColorSpace)), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            guard image != nil else { return nil }
        } else {
            image = nil
        }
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

struct ImageDecodeAttachments {
    var surface: IOSurface?
    private var carried: IsolatedBulkMessage?

    static func read(_ message: IsolatedMessage) -> (Data, Self)? {
        guard let parts = IsolatedBulkMessage(message),
              ImageDecodeLimits.validReplyPayload(byteCount: parts.count, hasSurface: parts.surface != nil) else { return nil }
        var attachments = Self()
        attachments.surface = parts.surface
        attachments.carried = parts.count > 0 ? parts : nil
        return (parts.head, attachments)
    }

    var count: Int? { carried?.count }
    func copyPixels() -> Data? { carried?.copyBytes() }

    func message(head: Data, pixels: Data?) -> IsolatedMessage {
        IsolatedMessage(head: head, bulk: pixels ?? Data(), surface: surface)
    }
}

extension ImageDecodeReply {
    public var surface: IOSurface? {
        get { attachments.surface }
        set { attachments.surface = newValue }
    }
}

struct ImageDecodeLayout {
    let properties: [String: Any]
    let sourceColorSpace: ImageDecodeNamedColorSpace?
    let bitsPerComponent: Int

    var bytesPerPixel: Int { bitsPerComponent / 2 }

    init?(_ reply: ImageDecodeReply, options: ImageDecodeOptions, profile: Data?, expectsPixels: Bool?) {
        let maximumPixelSize = options.maxPixelSize, hasPixels = reply.surface != nil || reply.pixelCount != nil
        guard maximumPixelSize > 0, maximumPixelSize <= ImageDecodeLimits.maximumSide, reply.surface == nil || reply.pixelCount == nil,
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
        if let surface = reply.surface {
            guard bytesPerPixel == 4, ImageDecodeLimits.validSurface(surface), surface.width <= maximumPixelSize, surface.height <= maximumPixelSize else { return nil }
        } else if let count = reply.pixelCount {
            guard ImageDecodeLimits.validPixels(width: reply.pixelWidth, height: reply.pixelHeight, bytesPerPixel: bytesPerPixel, rowBytes: reply.rowBytes, byteCount: count, maximumPixelSize: maximumPixelSize) else { return nil }
        }
    }
}

extension ImageDecodeLimits {
    public static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    public static let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    public static func imageBitmapInfo(opaque: Bool, namedColorSpace: ImageDecodeNamedColorSpace? = nil) -> UInt32 {
        let value = namedColorSpace?.bitmapInfo ?? bitmapInfo
        guard opaque else { return value }
        let alpha: CGImageAlphaInfo = (namedColorSpace?.bytesPerPixel ?? 4) == 4 ? .noneSkipFirst : .noneSkipLast
        return (value & ~CGBitmapInfo.alphaInfoMask.rawValue) | alpha.rawValue
    }

    public static func bytesPerRow(width: Int, bytesPerPixel: Int = 4) -> Int {
        precondition(width > 0 && width <= maximumSide)
        return IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, (width * bytesPerPixel + 63) & ~63)
    }

    public static func thumbnailMaximum(width: Int, height: Int, requested: Int, bytesPerPixel: Int = 4) -> Int? {
        guard bytesPerPixel == 4 || bytesPerPixel == 8, validSource(width: width, height: height), requested > 0, requested <= maximumSide else { return nil }
        let larger = max(width, height)
        let areaScale = min(1, sqrt(Double(maximumOutputBytes / bytesPerPixel) / Double(width * height)))
        var maximum = max(1, min(requested, Int(Double(larger) * areaScale)))
        while true {
            let outputWidth = max(1, (width * maximum + larger - 1) / larger)
            let outputHeight = max(1, (height * maximum + larger - 1) / larger)
            if bytesPerRow(width: outputWidth, bytesPerPixel: bytesPerPixel) * outputHeight <= maximumOutputBytes,
               bytesPerRow(width: outputHeight, bytesPerPixel: bytesPerPixel) * outputWidth <= maximumOutputBytes { break }
            maximum -= 1
        }
        return maximum
    }

    public static func validSurface(_ surface: IOSurface) -> Bool {
        validSurface(width: surface.width, height: surface.height, pixelFormat: surface.pixelFormat,
                     bytesPerElement: surface.bytesPerElement, planeCount: surface.planeCount,
                     rowBytes: surface.bytesPerRow, allocationSize: surface.allocationSize)
    }

    public static func image(surface: IOSurface, colorSpace: CGColorSpace = ImageDecodeLimits.colorSpace, opaque: Bool = false) -> CGImage? {
        guard validSurface(surface), let pixels = ImageDecodeSurfaceCreateReadOnlyBytes(surface, surface.bytesPerRow * surface.height) else { return nil }
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(width: surface.width, height: surface.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: surface.bytesPerRow, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: imageBitmapInfo(opaque: opaque)), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    public static func filteredProperties(_ properties: [String: Any], depth: Int = 0, skippingInvalidProperties: Bool = false) -> [String: Any]? {
        var nodes = maximumPropertyNodes
        var bytes = 256 * 1024
        func filter(_ properties: [String: Any], depth: Int) -> [String: Any]? {
            guard depth < maximumPropertyDepth, properties.count <= 128 else { return nil }
            var result: [String: Any] = [:]
            for (key, value) in properties {
                let keyBytes = key.utf8.count
                nodes -= 1
                bytes -= keyBytes
                guard nodes >= 0, bytes >= 0, keyBytes <= 256 else { return nil }
                if let number = value as? NSNumber {
                    guard number.doubleValue.isFinite else { return nil }
                    bytes -= 8
                    result[key] = number
                } else if let string = value as? String {
                    let stringBytes = string.utf8.count
                    guard stringBytes <= 1024 else { return nil }
                    bytes -= stringBytes
                    result[key] = string
                } else if let dictionary = value as? NSDictionary {
                    guard dictionary.count <= 128, let fields = dictionary as? [String: Any], let dictionary = filter(fields, depth: depth + 1) else { return nil }
                    result[key] = dictionary
                } else if let array = value as? NSArray {
                    guard array.count <= 256 else { return nil }
                    nodes -= array.count
                    guard nodes >= 0 else { return nil }
                    var values: [Any] = []
                    for value in array {
                        if let number = value as? NSNumber {
                            guard number.doubleValue.isFinite else { return nil }
                            bytes -= 8
                            values.append(number)
                        } else if let string = value as? String {
                            let stringBytes = string.utf8.count
                            guard stringBytes <= 1024 else { return nil }
                            bytes -= stringBytes
                            values.append(string)
                        } else if let dictionary = value as? NSDictionary {
                            guard dictionary.count <= 128, let fields = dictionary as? [String: Any], let dictionary = filter(fields, depth: depth + 1) else { return nil }
                            values.append(dictionary)
                        } else { return nil }
                    }
                    result[key] = values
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
