#if !canImport(CoreGraphics)
import Foundation
import LoomCore
import PlatformServices

public typealias ImageDecodeImage = LoomPixelImage
public typealias ImageDecodeNativeColorSpace = LoomColorSpace

public struct ImageDecodeColorSpace: Hashable {
    public let colorSpace: LoomColorSpace
    public let profile: Data

    public init?(_ colorSpace: LoomColorSpace) {
        guard ImageDecodeNamedColorSpace.allCases.contains(where: { $0.colorSpace == colorSpace }) else { return nil }
        self.colorSpace = colorSpace
        profile = Data(colorSpace.name.utf8)
    }

    public init?(iccData: Data) {
        guard let space = ImageDecodeNamedColorSpace.allCases.first(where: { Data($0.colorSpace.name.utf8) == iccData }) else { return nil }
        colorSpace = space.colorSpace
        profile = iccData
    }

    public static let displayP3 = ImageDecodeColorSpace(ImageDecodeNamedColorSpace.displayP3.colorSpace)!
}

public enum ImageDecodeNamedColorSpace: Int, CaseIterable {
    case sRGB = 1
    case displayP3
    case adobeRGB1998
    case itur2020
    case extendedLinearSRGB

    public var colorSpace: LoomColorSpace {
        switch self {
        case .sRGB: return LoomColorSpace(name: LoomColorSpace.sRGB)!
        case .displayP3: return LoomColorSpace(name: "kCGColorSpaceDisplayP3")!
        case .adobeRGB1998: return LoomColorSpace(name: "kCGColorSpaceAdobeRGB1998")!
        case .itur2020: return LoomColorSpace(name: "kCGColorSpaceITUR_2020")!
        case .extendedLinearSRGB: return LoomColorSpace(name: "kCGColorSpaceExtendedLinearSRGB")!
        }
    }

    public var bitsPerComponent: Int { self == .sRGB ? 8 : 16 }
    public var bytesPerPixel: Int { self == .sRGB ? 4 : 8 }

    public static func preserving(_ space: LoomColorSpace?) -> ImageDecodeNamedColorSpace {
        guard let space else { return .sRGB }
        return allCases.first { $0.colorSpace == space } ?? .extendedLinearSRGB
    }
}

public extension ImageDecodeSVGSlot {
    init?(image: LoomPixelImage, pattern: Bool) {
        guard ImageDecodeLimits.validOutput(width: image.width, height: image.height), image.width * image.height * 4 <= Self.maximumBytes else { return nil }
        let row = image.width * 4
        let pixels = (0 ..< image.height).reduce(into: Data(capacity: row * image.height)) { pixels, line in
            pixels.append(contentsOf: image.pixels[line * image.bytesPerRow ..< line * image.bytesPerRow + row])
        }
        self.init(pixels: pixels, width: image.width, height: image.height, pattern: pattern)
    }
}

struct ImageDecodeAttachments {
    private var carried: IsolatedBulkMessage?

    static func read(_ message: IsolatedMessage) -> (Data, Self)? {
        guard let parts = IsolatedBulkMessage(message), ImageDecodeLimits.validReplyPayload(byteCount: parts.count, hasSurface: false) else { return nil }
        return (parts.head, Self(carried: parts.count > 0 ? parts : nil))
    }

    init(carried: IsolatedBulkMessage? = nil) { self.carried = carried }

    var count: Int? { carried?.count }
    func copyPixels() -> Data? { carried?.copyBytes() }
    func message(head: Data, pixels: Data?) -> IsolatedMessage { IsolatedMessage(head: head, bulk: pixels ?? Data()) }
}

extension ImageDecodeReply {
    var hasPixels: Bool { pixelCount != nil }
    var hasOneCarrier: Bool { true }

    func image(_ layout: ImageDecodeLayout, colorSpace: LoomColorSpace) -> LoomPixelImage? {
        guard layout.bytesPerPixel == 4, let pixels = copyPixels() else { return nil }
        return LoomPixelImage(width: pixelWidth, height: pixelHeight, bytesPerRow: rowBytes, pixels: [UInt8](pixels))
    }
}

extension ImageDecodeRequest {
    static func source(of parts: IsolatedBulkMessage) -> Data? { parts.copyBytes() }
    static func hasOnlyBytes(_ parts: IsolatedBulkMessage) -> Bool { true }
}

extension ImageDecodeLimits {
    public static let colorSpace = LoomColorSpace(name: LoomColorSpace.sRGB)!
    static func alignedRow(_ bytes: Int) -> Int { bytes }
}
#endif
