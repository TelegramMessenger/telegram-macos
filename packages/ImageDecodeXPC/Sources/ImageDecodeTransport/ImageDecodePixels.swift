#if canImport(CoreGraphics)
import BoundedMemory
import Foundation
import IsolatedBulk
import PlatformRasterMac
import PlatformServices

public typealias ImageDecodeImage = MacTransportImage
public typealias ImageDecodeNativeColorSpace = MacTransportColorSpace
public typealias ImageDecodeSurface = MacTransportSurface

public struct ImageDecodeColorSpace: Hashable {
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.profile == rhs.profile }
    public func hash(into hasher: inout Hasher) { hasher.combine(profile) }

    public let colorSpace: ImageDecodeNativeColorSpace
    public let profile: Data

    public init?(_ colorSpace: ImageDecodeNativeColorSpace) {
        guard colorSpace.model == .rgb, colorSpace.numberOfComponents == 3,
              let profile = colorSpace.copyICCData() as Data?, !profile.isEmpty,
              profile.count <= ImageDecodeLimits.maximumColorSpaceBytes else { return nil }
        self.colorSpace = colorSpace
        self.profile = profile
    }

    public init?(iccData: Data) {
        guard !iccData.isEmpty, iccData.count <= ImageDecodeLimits.maximumColorSpaceBytes,
              let colorSpace = MacRaster.transportColorSpace(iccData: iccData),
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

    public var colorSpace: ImageDecodeNativeColorSpace {
        switch self {
        case .sRGB: return MacRaster.transportSRGB
        case .displayP3: return MacRaster.transportDisplayP3
        case .adobeRGB1998: return MacRaster.transportAdobeRGB1998
        case .itur2020: return MacRaster.transportITUR2020
        case .extendedLinearSRGB: return MacRaster.transportExtendedLinearSRGB
        }
    }

    public var bitsPerComponent: Int { self == .sRGB ? 8 : 16 }
    public var bytesPerPixel: Int { self == .sRGB ? 4 : 8 }
    public var bitmapInfo: UInt32 {
        if self == .sRGB { return ImageDecodeLimits.bitmapInfo }
        return CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue | (self == .extendedLinearSRGB ? CGBitmapInfo.floatComponents.rawValue : 0)
    }

    public static func preserving(_ space: ImageDecodeNativeColorSpace?) -> ImageDecodeNamedColorSpace {
        guard let space = space, space.model == .rgb else { return .sRGB }
        return allCases.first { CFEqual($0.colorSpace, space) } ?? .extendedLinearSRGB
    }
}

public extension ImageDecodeSVGSlot {
    init?(image: ImageDecodeImage, pattern: Bool) {
        guard ImageDecodeLimits.validOutput(width: image.width, height: image.height), image.width * image.height * 4 <= Self.maximumBytes else { return nil }
        let count = image.width * image.height * 4
        guard let pixels = image.bytes(in: ImageDecodeLimits.colorSpace, MacRasterLayout(bits: 8, info: ImageDecodeLimits.bitmapInfo), limit: count) else { return nil }
        self.init(pixels: pixels, width: image.width, height: image.height, pattern: pattern)
    }
}

struct ImageDecodeAttachments {
    var surface: ImageDecodeSurface?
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
    public var surface: ImageDecodeSurface? {
        get { attachments.surface }
        set { attachments.surface = newValue }
    }

    var hasPixels: Bool { surface != nil || pixelCount != nil }
    var hasOneCarrier: Bool { surface == nil || pixelCount == nil }

    func image(_ layout: ImageDecodeLayout, colorSpace: ImageDecodeNativeColorSpace) -> ImageDecodeImage? {
        if let surface {
            MacRaster.transportClearSurfaceValues(surface)
            return ImageDecodeLimits.image(surface: surface, colorSpace: colorSpace, opaque: opaque)
        }
        let bits = layout.bitsPerComponent
        guard let pixels = copyPixels(), let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return MacRaster.transportImage(width: pixelWidth, height: pixelHeight, bitsPerComponent: bits, bitsPerPixel: layout.bytesPerPixel * 8, bytesPerRow: rowBytes, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: ImageDecodeLimits.imageBitmapInfo(opaque: opaque, namedColorSpace: bits == 8 ? nil : layout.sourceColorSpace)), provider: provider)
    }
}

extension ImageDecodeRequest {
    static func source(of parts: IsolatedBulkMessage) -> Data? {
        parts.carrier.map { BMSurfaceCreateReadOnlyBytes($0, parts.count) as Data? } ?? parts.copyBytes()
    }

    static func hasOnlyBytes(_ parts: IsolatedBulkMessage) -> Bool { parts.surface == nil }
}

extension ImageDecodeLimits {
    public static let colorSpace = MacRaster.transportSRGB
    public static let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    public static func imageBitmapInfo(opaque: Bool, namedColorSpace: ImageDecodeNamedColorSpace? = nil) -> UInt32 {
        let value = namedColorSpace?.bitmapInfo ?? bitmapInfo
        guard opaque else { return value }
        let alpha: CGImageAlphaInfo = (namedColorSpace?.bytesPerPixel ?? 4) == 4 ? .noneSkipFirst : .noneSkipLast
        return (value & ~CGBitmapInfo.alphaInfoMask.rawValue) | alpha.rawValue
    }

    static func alignedRow(_ bytes: Int) -> Int { MacRaster.transportAlignedRow(bytes) }

    public static func validSurface(_ surface: ImageDecodeSurface) -> Bool {
        validSurface(width: surface.width, height: surface.height, pixelFormat: surface.pixelFormat,
                     bytesPerElement: surface.bytesPerElement, planeCount: surface.planeCount,
                     rowBytes: surface.bytesPerRow, allocationSize: surface.allocationSize)
    }

    public static func image(surface: ImageDecodeSurface, colorSpace: ImageDecodeNativeColorSpace = ImageDecodeLimits.colorSpace, opaque: Bool = false) -> ImageDecodeImage? {
        guard validSurface(surface), let pixels = BMSurfaceCreateReadOnlyBytes(surface, surface.bytesPerRow * surface.height) else { return nil }
        guard let provider = CGDataProvider(data: pixels) else { return nil }
        return MacRaster.transportImage(width: surface.width, height: surface.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: surface.bytesPerRow, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: imageBitmapInfo(opaque: opaque)), provider: provider)
    }
}
#endif
