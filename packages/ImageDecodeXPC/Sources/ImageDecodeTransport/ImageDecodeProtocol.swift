import Foundation
import CoreGraphics
import IOSurface
import BoundedMemory
import ImageDecodeTransportNative
@_exported import ImageDecodeValidation

public protocol ImageDecodeMessageHandler: AnyObject {
    func decodeMessage(_ header: Data, imageData: Data, slot: Int32, reply: @escaping (IOSurface?, Data?, Data?) -> Void)
}

@objc public protocol ImageDecodeServiceXPC {
    @objc optional func decodeMessage(_ header: Data, imageData: Data, slot: Int32, sequence: UInt64, reply: @escaping (IOSurface?, Data?, Data?) -> Void)
    @objc optional func skipSequence(_ sequence: UInt64, reply: @escaping () -> Void)
    @objc optional func setVisibleConsumer(_ visible: Bool)
    func ping(reply: @escaping (Bool) -> Void)
    @objc optional func pingProgress(reply: @escaping (Bool, UInt64) -> Void)
    func memory(reply: @escaping (UInt64) -> Void)
    func loadedFrameworks(reply: @escaping ([String], [String]) -> Void)
    func attachBoard(_ board: IOSurface)
    func decode(_ data: Data, options: NSDictionary, slot: Int32, reply: @escaping (IOSurface?, Data?, NSDictionary?) -> Void)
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

extension ImageDecodeNamedColorSpace {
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

    init(payload: ImageDecodeSVGSlotPayload) {
        pixels = payload.pixels; width = payload.width; height = payload.height; pattern = payload.pattern
    }

    var payload: ImageDecodeSVGSlotPayload? {
        ImageDecodeSVGSlotPayload(width: width, height: height, pattern: pattern, pixels: pixels)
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

    public init?(_ wire: ImageDecodeRequestOptions) {
        guard wire.isValid else { return nil }
        self.init(maxPixelSize: wire.maxPixelSize, frameIndex: wire.frameIndex, thumbnail: wire.thumbnail, transform: wire.transform, incremental: wire.incremental, probeOnly: wire.probeOnly, format: wire.format)
        if let width = wire.width, let height = wire.height { size = CGSize(width: width, height: height) }
        stickerSide = wire.stickerSide
        scale = wire.scale
        backgroundRGBA = wire.backgroundRGBA
        foregroundRGBA = wire.foregroundRGBA
        opaque = wire.opaque
        svgSlots = wire.svgSlots.map(ImageDecodeSVGSlot.init(payload:))
        gifSession = wire.gifSession
        webPSession = wire.webPSession
        if let profile = wire.displayColorSpaceProfile {
            guard let space = ImageDecodeColorSpace(iccData: profile) else { return nil }
            displayColorSpace = space
        }
        preserveSourceColorSpace = wire.preserveSourceColorSpace
        preserveSourceBitDepth = wire.preserveSourceBitDepth
    }

    public func wireOptions(formatsRestricted: Bool = ImageDecodeImageIOPolicy.formatsRestricted) -> ImageDecodeRequestOptions? {
        var payloads: [ImageDecodeSVGSlotPayload] = []
        payloads.reserveCapacity(svgSlots.count)
        for slot in svgSlots {
            guard let payload = slot.payload else { return nil }
            payloads.append(payload)
        }
        let wire = ImageDecodeRequestOptions(maxPixelSize: maxPixelSize, frameIndex: frameIndex, thumbnail: thumbnail, transform: transform, incremental: incremental, probeOnly: probeOnly, format: format, width: size.map { Double($0.width) }, height: size.map { Double($0.height) }, stickerSide: stickerSide ?? 512, scale: scale, backgroundRGBA: backgroundRGBA, foregroundRGBA: foregroundRGBA, opaque: opaque, svgSlots: payloads, gifSession: gifSession, webPSession: webPSession, displayColorSpaceProfile: displayColorSpace?.profile, preserveSourceColorSpace: preserveSourceColorSpace, preserveSourceBitDepth: preserveSourceBitDepth, restrictImageFormats: formatsRestricted)
        return wire.isValid ? wire : nil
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

public extension ImageDecodePropertyValue {
    init?(foundationValue value: Any) {
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { self = .bool(number.boolValue) }
            else if CFNumberIsFloatType(number) {
                guard number.doubleValue.isFinite else { return nil }
                self = .double(number.doubleValue)
            } else { self = .int(number.int64Value) }
        } else if let text = value as? String {
            self = .string(text)
        } else if let fields = (value as? NSDictionary) as? [String: Any], let converted = Self.fromFoundationDictionary(fields) {
            self = .dictionary(converted)
        } else if let array = value as? NSArray {
            var items: [ImageDecodePropertyValue] = []
            items.reserveCapacity(array.count)
            for element in array {
                guard let converted = ImageDecodePropertyValue(foundationValue: element) else { return nil }
                items.append(converted)
            }
            self = .array(items)
        } else { return nil }
    }

    var foundationValue: Any {
        switch self {
        case let .int(number): return Int(exactly: number) ?? number
        case let .double(number): return number
        case let .bool(flag): return flag
        case let .string(text): return text
        case let .array(items): return items.map { $0.foundationValue }
        case let .dictionary(dictionary): return Self.toFoundationDictionary(dictionary)
        }
    }

    static func fromFoundationDictionary(_ fields: [String: Any]) -> [String: ImageDecodePropertyValue]? {
        var result: [String: ImageDecodePropertyValue] = [:]
        result.reserveCapacity(fields.count)
        for (key, value) in fields {
            guard let converted = ImageDecodePropertyValue(foundationValue: value) else { return nil }
            result[key] = converted
        }
        return result
    }

    static func toFoundationDictionary(_ dictionary: [String: ImageDecodePropertyValue]) -> [String: Any] {
        var result: [String: Any] = [:]
        result.reserveCapacity(dictionary.count)
        for (key, value) in dictionary { result[key] = value.foundationValue }
        return result
    }
}

public extension ImageDecodeReply {
    init?(surface: IOSurface?, pixels: Data? = nil, metadata: NSDictionary, expectsPixels: Bool? = nil, maximumPixelSize: Int = ImageDecodeLimits.maximumSide) {
        if metadata["status"] as? String == "busy" {
            guard surface == nil, pixels == nil else { return nil }
            self = .busy
            return
        }
        guard metadata.count <= 16, surface == nil || pixels == nil,
              let width = metadata["width"] as? Int, let height = metadata["height"] as? Int,
              let frameCount = metadata["count"] as? Int, let orientation = metadata["orientation"] as? Int,
              let propertyDictionary = metadata["properties"] as? NSDictionary, propertyDictionary.count <= 128,
              let propertyFields = propertyDictionary as? [String: Any],
              let filteredProperties = ImageDecodeLimits.filteredProperties(propertyFields),
              let wireProperties = ImageDecodePropertyValue.fromFoundationDictionary(filteredProperties),
              let probe = ImageDecodeProbeMetadata(width: width, height: height, frameCount: frameCount, orientation: orientation, typeIdentifier: metadata["type"] as? String, properties: wireProperties) else { return nil }
        if surface == nil && pixels == nil {
            guard expectsPixels != true else { return nil }
            self = .probe(probe)
            return
        }
        guard expectsPixels != false else { return nil }
        let opaque: Bool
        if let value = metadata["opaque"] {
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
            opaque = number.boolValue
        } else { opaque = false }
        let colorSpaceProfile = metadata["colorSpace"] as? Data
        if metadata["colorSpace"] != nil && colorSpaceProfile == nil { return nil }
        var namedColorSpace: ImageDecodeNamedColorSpace?
        if let rawNamed = metadata["namedColorSpace"] {
            guard let value = rawNamed as? Int, let space = ImageDecodeNamedColorSpace(rawValue: value) else { return nil }
            namedColorSpace = space
        }
        var sourceBitsPerComponent: Int?
        if let rawBits = metadata["sourceBitsPerComponent"] {
            guard let bits = rawBits as? Int else { return nil }
            sourceBitsPerComponent = bits
        }
        let bits = sourceBitsPerComponent ?? (namedColorSpace?.bitsPerComponent ?? 8)
        guard let pixelFormat = ImageDecodePixelFormat(namedColorSpace: namedColorSpace, bitsPerComponent: bits) else { return nil }
        if let surface {
            guard ImageDecodeLimits.validSurface(surface) else { return nil }
            let pixelWidth = (metadata["pixelWidth"] as? Int) ?? surface.width
            let pixelHeight = (metadata["pixelHeight"] as? Int) ?? surface.height
            let rowBytes = (metadata["rowBytes"] as? Int) ?? surface.bytesPerRow
            guard pixelWidth == surface.width, pixelHeight == surface.height, rowBytes == surface.bytesPerRow,
                  let raster = ImageDecodeRasterReply(metadata: probe, pixelWidth: pixelWidth, pixelHeight: pixelHeight, rowBytes: rowBytes, pixelFormat: pixelFormat, opaque: opaque, namedColorSpace: namedColorSpace, sourceBitsPerComponent: sourceBitsPerComponent, colorSpaceProfile: colorSpaceProfile, hasSurface: true, pixels: nil, maximumPixelSize: maximumPixelSize) else { return nil }
            self = .raster(raster)
            return
        }
        guard let pixels, let pixelWidth = metadata["pixelWidth"] as? Int, let pixelHeight = metadata["pixelHeight"] as? Int, let rowBytes = metadata["rowBytes"] as? Int,
              let raster = ImageDecodeRasterReply(metadata: probe, pixelWidth: pixelWidth, pixelHeight: pixelHeight, rowBytes: rowBytes, pixelFormat: pixelFormat, opaque: opaque, namedColorSpace: namedColorSpace, sourceBitsPerComponent: sourceBitsPerComponent, colorSpaceProfile: colorSpaceProfile, hasSurface: false, pixels: pixels, maximumPixelSize: maximumPixelSize) else { return nil }
        self = .raster(raster)
    }
}

public struct ImageDecodeResult {
    public let image: CGImage?
    public let properties: [String: Any]
    public let frameCount: Int
    public let typeIdentifier: String?
    public let originalSize: CGSize
    public let orientation: Int

    public init?(reply: ImageDecodeReply, surface: IOSurface?, maximumPixelSize: Int = ImageDecodeLimits.maximumSide, expectsPixels: Bool? = nil, displayColorSpace: ImageDecodeColorSpace? = nil, preserveSourceColorSpace: Bool = false, preserveSourceBitDepth: Bool = false) {
        guard maximumPixelSize > 0, maximumPixelSize <= ImageDecodeLimits.maximumSide,
              !preserveSourceColorSpace || displayColorSpace == nil else { return nil }
        switch reply {
        case .busy:
            return nil
        case let .probe(probe):
            guard expectsPixels != true, surface == nil else { return nil }
            image = nil
            properties = ImageDecodePropertyValue.toFoundationDictionary(probe.properties)
            frameCount = probe.frameCount
            typeIdentifier = probe.typeIdentifier
            originalSize = CGSize(width: probe.width, height: probe.height)
            orientation = probe.orientation
        case let .raster(raster):
            guard expectsPixels != false else { return nil }
            if let displayColorSpace {
                guard raster.namedColorSpace == nil, raster.colorSpaceProfile == displayColorSpace.profile, raster.sourceBitsPerComponent == nil else { return nil }
            } else if preserveSourceColorSpace {
                guard raster.colorSpaceProfile == nil, raster.namedColorSpace != nil else { return nil }
                if raster.sourceBitsPerComponent != nil && !preserveSourceBitDepth { return nil }
            } else {
                guard raster.colorSpaceProfile == nil, raster.namedColorSpace == nil, raster.sourceBitsPerComponent == nil else { return nil }
            }
            let colorSpace = displayColorSpace?.colorSpace ?? raster.namedColorSpace?.colorSpace ?? ImageDecodeLimits.colorSpace
            let bitsPerComponent = raster.pixelFormat.bitsPerComponent
            let bytesPerPixel = raster.pixelFormat.bytesPerPixel
            if let surface {
                guard raster.hasSurface, raster.pixels == nil, bytesPerPixel == 4, ImageDecodeLimits.validSurface(surface),
                      surface.width == raster.pixelWidth, surface.height == raster.pixelHeight, surface.bytesPerRow == raster.rowBytes,
                      surface.width <= maximumPixelSize, surface.height <= maximumPixelSize else { return nil }
                IOSurfaceRemoveAllValues(surface)
                guard let image = ImageDecodeLimits.image(surface: surface, colorSpace: colorSpace, opaque: raster.opaque) else { return nil }
                self.image = image
            } else if let pixels = raster.pixels {
                guard !raster.hasSurface,
                      ImageDecodeLimits.validPixels(width: raster.pixelWidth, height: raster.pixelHeight, bytesPerPixel: bytesPerPixel, rowBytes: raster.rowBytes, byteCount: pixels.count, maximumPixelSize: maximumPixelSize),
                      let provider = CGDataProvider(data: pixels as CFData),
                      let image = CGImage(width: raster.pixelWidth, height: raster.pixelHeight, bitsPerComponent: bitsPerComponent, bitsPerPixel: bytesPerPixel * 8, bytesPerRow: raster.rowBytes, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: ImageDecodeLimits.imageBitmapInfo(opaque: raster.opaque, namedColorSpace: bitsPerComponent == 8 ? nil : raster.namedColorSpace)), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
                self.image = image
            } else { return nil }
            properties = ImageDecodePropertyValue.toFoundationDictionary(raster.metadata.properties)
            frameCount = raster.metadata.frameCount
            typeIdentifier = raster.metadata.typeIdentifier
            originalSize = CGSize(width: raster.metadata.width, height: raster.metadata.height)
            orientation = raster.metadata.orientation
        }
    }

    public init?(surface: IOSurface?, pixels: Data? = nil, metadata: NSDictionary, maximumPixelSize: Int = ImageDecodeLimits.maximumSide, expectsPixels: Bool? = nil, displayColorSpace: ImageDecodeColorSpace? = nil, preserveSourceColorSpace: Bool = false, preserveSourceBitDepth: Bool = false) {
        guard metadata.count <= 16, maximumPixelSize > 0, maximumPixelSize <= ImageDecodeLimits.maximumSide,
              surface == nil || pixels == nil, pixels == nil || pixels!.count <= ImageDecodeLimits.maximumOutputBytes,
              let width = metadata["width"] as? Int, let height = metadata["height"] as? Int,
              ImageDecodeLimits.validSource(width: width, height: height),
              let frameCount = metadata["count"] as? Int, ImageDecodeLimits.validFrameCount(frameCount),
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
                  let rowBytes = metadata["rowBytes"] as? Int,
                  ImageDecodeLimits.validPixels(width: pixelWidth, height: pixelHeight, bytesPerPixel: bytesPerPixel, rowBytes: rowBytes, byteCount: pixels.count, maximumPixelSize: maximumPixelSize),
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

    #if os(macOS)
    public static func interface() -> NSXPCInterface {
        let interface = NSXPCInterface(with: ImageDecodeServiceXPC.self)
        let classes = NSSet(array: [NSDictionary.self, NSArray.self, NSString.self, NSNumber.self, NSData.self]) as! Set<AnyHashable>
        interface.setClasses(classes, for: #selector(ImageDecodeServiceXPC.decode(_:options:slot:reply:)), argumentIndex: 1, ofReply: false)
        interface.setClasses(classes, for: #selector(ImageDecodeServiceXPC.decode(_:options:slot:reply:)), argumentIndex: 2, ofReply: true)
        let stringClasses = NSSet(array: [NSArray.self, NSString.self]) as! Set<AnyHashable>
        interface.setClasses(stringClasses, for: #selector(ImageDecodeServiceXPC.loadedFrameworks(reply:)), argumentIndex: 0, ofReply: true)
        interface.setClasses(stringClasses, for: #selector(ImageDecodeServiceXPC.loadedFrameworks(reply:)), argumentIndex: 1, ofReply: true)
        return interface
    }
    #endif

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
