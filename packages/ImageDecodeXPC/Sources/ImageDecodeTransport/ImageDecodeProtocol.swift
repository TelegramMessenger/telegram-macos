import Foundation
import CoreGraphics
import IOSurface
import BoundedMemory
import ImageDecodeTransportNative

@objc public protocol ImageDecodeServiceXPC {
    @objc optional func decode(_ data: Data, options: NSDictionary, slot: Int32, sequence: UInt64, reply: @escaping (IOSurface?, Data?, NSDictionary?) -> Void)
    @objc optional func skipSequence(_ sequence: UInt64, reply: @escaping () -> Void)
    @objc optional func setVisibleConsumer(_ visible: Bool)
    func ping(reply: @escaping (Bool) -> Void)
    @objc optional func pingProgress(reply: @escaping (Bool, UInt64) -> Void)
    func memory(reply: @escaping (UInt64) -> Void)
    func loadedFrameworks(reply: @escaping ([String], [String]) -> Void)
    func attachBoard(_ board: IOSurface)
    func decode(_ data: Data, options: NSDictionary, slot: Int32, reply: @escaping (IOSurface?, Data?, NSDictionary?) -> Void)
}

public enum ImageDecodeFormat: Int {
    case automatic
    case webP
    case svg
    case svgNano
    case svgPrepared
    case svgSlots
    case pluginPNG
    case pluginJPEG
    case stickerThumbnail

    public var pluginImageType: String? {
        switch self {
        case .pluginPNG: return "public.png"
        case .pluginJPEG: return "public.jpeg"
        default: return nil
        }
    }

    public func permitsPluginImageData(_ data: Data) -> Bool {
        guard data.count <= ImageDecodeLimits.maximumPluginImageBytes else { return false }
        switch self {
        case .pluginPNG: return data.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        case .pluginJPEG: return data.starts(with: [0xff, 0xd8, 0xff])
        default: return false
        }
    }
}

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
    public let pixels: Data
    public let width: Int
    public let height: Int
    public let pattern: Bool

    public init?(image: CGImage, pattern: Bool) {
        guard ImageDecodeLimits.validOutput(width: image.width, height: image.height), image.width * image.height * 4 <= 4 * 1024 * 1024 else { return nil }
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

    var dictionary: [String: Any] { return ["pixels": pixels, "width": width, "height": height, "pattern": pattern] }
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

    public var dictionary: NSDictionary {
        var value: [String: Any] = ["maximum": maxPixelSize, "index": frameIndex, "thumbnail": thumbnail, "transform": transform, "incremental": incremental, "probe": probeOnly, "format": format.rawValue, "scale": scale, "opaque": opaque]
        if let size = size { value["width"] = Double(size.width); value["height"] = Double(size.height) }
        if let stickerSide { value["stickerSide"] = stickerSide }
        if let backgroundRGBA = backgroundRGBA { value["background"] = backgroundRGBA }
        if let foregroundRGBA = foregroundRGBA { value["foreground"] = foregroundRGBA }
        if !svgSlots.isEmpty { value["slots"] = svgSlots.map { $0.dictionary } }
        if gifSession { value["gifSession"] = true }
        if webPSession { value["webPSession"] = true }
        if let displayColorSpace = displayColorSpace { value["colorSpace"] = displayColorSpace.profile }
        if preserveSourceColorSpace { value["preserveSourceColorSpace"] = true }
        if preserveSourceBitDepth { value["preserveSourceBitDepth"] = true }
        if ImageDecodeImageIOPolicy.formatsRestricted { value["restrictImageFormats"] = true }
        return value as NSDictionary
    }
}

public struct ImageDecodeResult {
    public let image: CGImage?
    public let properties: [String: Any]
    public let frameCount: Int
    public let typeIdentifier: String?
    public let originalSize: CGSize
    public let orientation: Int

    public init?(surface: IOSurface?, pixels: Data? = nil, metadata: NSDictionary, maximumPixelSize: Int = ImageDecodeLimits.maximumSide, expectsPixels: Bool? = nil, displayColorSpace: ImageDecodeColorSpace? = nil, preserveSourceColorSpace: Bool = false, preserveSourceBitDepth: Bool = false) {
        guard metadata.count <= 16, maximumPixelSize > 0, maximumPixelSize <= ImageDecodeLimits.maximumSide,
              surface == nil || pixels == nil, pixels == nil || pixels!.count <= ImageDecodeLimits.maximumOutputBytes,
              let width = metadata["width"] as? Int, let height = metadata["height"] as? Int,
              ImageDecodeLimits.validSource(width: width, height: height),
              let frameCount = metadata["count"] as? Int, (1 ... ImageDecodeLimits.maximumFrames).contains(frameCount),
              let orientation = metadata["orientation"] as? Int, (1 ... 8).contains(orientation) else { return nil }
        guard let propertyDictionary = metadata["properties"] as? NSDictionary, propertyDictionary.count <= 128,
              let propertyFields = propertyDictionary as? [String: Any], var properties = ImageDecodeLimits.filteredProperties(propertyFields) else { return nil }
        if properties["PixelWidth"] != nil { properties["PixelWidth"] = width }
        if properties["PixelHeight"] != nil { properties["PixelHeight"] = height }
        if properties["Orientation"] != nil { properties["Orientation"] = orientation }
        for key in ["duration", "DelayTime", "UnclampedDelayTime"] {
            if let duration = properties[key] as? NSNumber, !(0 ... 86400).contains(duration.doubleValue) { return nil }
        }
        if let gif = properties["{GIF}"] as? [String: Any] {
            for key in ["DelayTime", "UnclampedDelayTime"] {
                if let duration = gif[key] as? NSNumber, !(0 ... 86400).contains(duration.doubleValue) { return nil }
            }
        }
        if let expectsPixels = expectsPixels, expectsPixels != (surface != nil || pixels != nil) { return nil }
        let type = metadata["type"] as? String
        guard type == nil || type!.utf8.count <= 256 else { return nil }
        let opaque: Bool
        if let value = metadata["opaque"] {
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
            opaque = number.boolValue
        } else {
            opaque = false
        }
        var sourceColorSpace: ImageDecodeNamedColorSpace?
        guard !preserveSourceColorSpace || displayColorSpace == nil else { return nil }
        if surface != nil || pixels != nil {
            if let displayColorSpace = displayColorSpace {
                guard metadata["namedColorSpace"] == nil, let profile = metadata["colorSpace"] as? Data, profile == displayColorSpace.profile else { return nil }
            } else if preserveSourceColorSpace {
                guard metadata["colorSpace"] == nil, let value = metadata["namedColorSpace"] as? Int, let space = ImageDecodeNamedColorSpace(rawValue: value) else { return nil }
                sourceColorSpace = space
            } else if metadata["colorSpace"] != nil || metadata["namedColorSpace"] != nil {
                return nil
            }
        }
        let colorSpace = displayColorSpace?.colorSpace ?? sourceColorSpace?.colorSpace ?? ImageDecodeLimits.colorSpace
        var bitsPerComponent = sourceColorSpace?.bitsPerComponent ?? 8
        if let value = metadata["sourceBitsPerComponent"] {
            guard preserveSourceBitDepth, let depth = value as? Int, depth == 8,
                  let sourceColorSpace, sourceColorSpace != .extendedLinearSRGB else { return nil }
            bitsPerComponent = depth
        }
        let bytesPerPixel = bitsPerComponent / 2
        if let surface = surface {
            guard bytesPerPixel == 4, ImageDecodeLimits.validSurface(surface), surface.width <= maximumPixelSize, surface.height <= maximumPixelSize else { return nil }
            IOSurfaceRemoveAllValues(surface)
            self.image = ImageDecodeLimits.image(surface: surface, colorSpace: colorSpace, opaque: opaque)
            guard image != nil else { return nil }
        } else if let pixels = pixels {
            guard let pixelWidth = metadata["pixelWidth"] as? Int, let pixelHeight = metadata["pixelHeight"] as? Int,
                  let rowBytes = metadata["rowBytes"] as? Int, ImageDecodeLimits.validOutput(width: pixelWidth, height: pixelHeight, bytesPerPixel: bytesPerPixel), pixelWidth <= maximumPixelSize, pixelHeight <= maximumPixelSize,
                  rowBytes >= pixelWidth * bytesPerPixel, rowBytes <= pixelWidth * bytesPerPixel + 4096, rowBytes % bytesPerPixel == 0,
                  pixels.count <= ImageDecodeLimits.maximumOutputBytes, pixels.count == rowBytes * pixelHeight,
                  let provider = CGDataProvider(data: pixels as CFData) else { return nil }
            self.image = CGImage(width: pixelWidth, height: pixelHeight, bitsPerComponent: bitsPerComponent, bitsPerPixel: bytesPerPixel * 8, bytesPerRow: rowBytes, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: ImageDecodeLimits.imageBitmapInfo(opaque: opaque, namedColorSpace: bitsPerComponent == 8 ? nil : sourceColorSpace)), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            guard image != nil else { return nil }
        } else {
            self.image = nil
        }
        self.properties = properties
        self.frameCount = frameCount
        self.typeIdentifier = type
        self.originalSize = CGSize(width: width, height: height)
        self.orientation = orientation
    }
}

public enum ImageDecodeLimits {
    public static let maximumPluginImageBytes = 512 * 1024
    public static let maximumPluginImageSide = 1024
    public static let bundleName = "ImageDecodeService.xpc"
    public static let maximumInputBytes = 64 * 1024 * 1024
    public static let maximumOutputBytes = 64 * 1024 * 1024
    public static let maximumColorSpaceBytes = 1024 * 1024
    public static let maximumSide = 8192
    public static let maximumSourcePixels = 100_000_000
    public static let maximumFrames = 4096
    public static let maximumQueued = 128
    public static let maximumPending = 16
    public static let maximumPendingBytes = 128 * 1024 * 1024
    public static let maximumMainThreadLookupBytes = 256 * 1024
    public static let timeout: TimeInterval = 6
    public static let watchdog: TimeInterval = 5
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

    public static func interface() -> NSXPCInterface {
        let interface = NSXPCInterface(with: ImageDecodeServiceXPC.self)
        let classes = NSSet(array: [NSDictionary.self, NSArray.self, NSString.self, NSNumber.self, NSData.self]) as! Set<AnyHashable>
        interface.setClasses(classes, for: #selector(ImageDecodeServiceXPC.decode(_:options:slot:reply:)), argumentIndex: 1, ofReply: false)
        interface.setClasses(classes, for: #selector(ImageDecodeServiceXPC.decode(_:options:slot:reply:)), argumentIndex: 2, ofReply: true)
        interface.setClasses(classes, for: #selector(ImageDecodeServiceXPC.decode(_:options:slot:sequence:reply:)), argumentIndex: 1, ofReply: false)
        interface.setClasses(classes, for: #selector(ImageDecodeServiceXPC.decode(_:options:slot:sequence:reply:)), argumentIndex: 2, ofReply: true)
        let stringClasses = NSSet(array: [NSArray.self, NSString.self]) as! Set<AnyHashable>
        interface.setClasses(stringClasses, for: #selector(ImageDecodeServiceXPC.loadedFrameworks(reply:)), argumentIndex: 0, ofReply: true)
        interface.setClasses(stringClasses, for: #selector(ImageDecodeServiceXPC.loadedFrameworks(reply:)), argumentIndex: 1, ofReply: true)
        return interface
    }

    public static func validSource(width: Int, height: Int) -> Bool {
        return width > 0 && height > 0 && width <= 65536 && height <= 65536 && width * height <= maximumSourcePixels
    }

    public static func validOutput(width: Int, height: Int, bytesPerPixel: Int = 4) -> Bool {
        return (bytesPerPixel == 4 || bytesPerPixel == 8) && width > 0 && height > 0 && width <= maximumSide && height <= maximumSide && width * height <= maximumOutputBytes / bytesPerPixel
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
        guard validOutput(width: surface.width, height: surface.height), surface.pixelFormat == 0x42475241, surface.bytesPerElement == 4, surface.planeCount == 0,
              surface.bytesPerRow >= surface.width * 4, surface.bytesPerRow <= surface.width * 4 + 4096,
              surface.bytesPerRow % 4 == 0, surface.allocationSize >= surface.bytesPerRow * surface.height,
              surface.allocationSize <= maximumOutputBytes else { return false }
        return true
    }

    public static func image(surface: IOSurface, colorSpace: CGColorSpace = ImageDecodeLimits.colorSpace, opaque: Bool = false) -> CGImage? {
        guard validSurface(surface), let pixels = ImageDecodeSurfaceCreateReadOnlyBytes(surface, surface.bytesPerRow * surface.height) else { return nil }
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(width: surface.width, height: surface.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: surface.bytesPerRow, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: imageBitmapInfo(opaque: opaque)), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    public static func filteredProperties(_ properties: [String: Any], depth: Int = 0, skippingInvalidProperties: Bool = false) -> [String: Any]? {
        var nodes = 4096
        var bytes = 256 * 1024
        func filter(_ properties: [String: Any], depth: Int) -> [String: Any]? {
            guard depth < 6, properties.count <= 128 else { return nil }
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
            nodes = 4096
            bytes = 256 * 1024
            guard depth < 6, properties.count <= 128 else { return nil }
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

    public static func makeBoard() -> IOSurface? {
        return IOSurface(properties: [.width: maximumPending, .height: 1, .bytesPerElement: 4, .bytesPerRow: maximumPending * 4, .pixelFormat: 0x42475241])
    }

    public struct Marker {
        fileprivate let word: BoardWord

        public var value: UInt32 {
            get { word.value }
            nonmutating set { word.value = newValue }
        }

        public func withCrashMarker<T>(_ body: () -> T) -> T {
            word.withCrashMarker(body)
        }
    }

    public static func marker(_ board: IOSurface, slot: Int32) -> Marker? {
        guard slot >= 0, slot < maximumPending, board.allocationSize >= maximumPending * 4, board.allocationSize <= 65536, board.planeCount == 0,
              let word = BoardWord(board, offset: Int(slot) * 4) else { return nil }
        return Marker(word: word)
    }
}
