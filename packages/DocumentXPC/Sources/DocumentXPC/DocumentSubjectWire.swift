import QuartzCore
import IOSurface
import DocumentRecords

public struct DocumentSubject: Codable {
    public let width: Int
    public let height: Int
    public let rect: CGRect

    public init(width: Int, height: Int, rect: CGRect) {
        self.width = width
        self.height = height
        self.rect = rect
    }

    public var isValid: Bool {
        let values = [rect.minX, rect.minY, rect.maxX, rect.maxY]
        return width > 0 && height > 0 && width <= DocumentSubjectWire.maximumSide && height <= DocumentSubjectWire.maximumSide && values.allSatisfy { $0.isFinite && $0 >= -0.01 && $0 <= 1.01 } && rect.width > 0 && rect.height > 0
    }
}

public struct DocumentLiftedSubject {
    public let image: CGImage
    public let rect: CGRect
}

public enum DocumentSubjectWire {
    public static let maximumSide = 4096
    public static let maximumColorSpaceBytes = 1024 * 1024
    private static let device: UInt8 = 0
    private static let named: UInt8 = 1
    private static let icc: UInt8 = 2

    public static func transport(_ space: CGColorSpace?) -> (space: CGColorSpace, data: Data)? {
        if let space, drawable(space), let data = encode(space) {
            return (space, data)
        }
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB), let data = encode(srgb) else { return nil }
        return (srgb, data)
    }

    static func encode(_ space: CGColorSpace) -> Data? {
        if CFEqual(space, CGColorSpaceCreateDeviceRGB()) {
            return Data([device])
        }
        if let name = space.name as String?, let resolved = CGColorSpace(name: name as CFString), CFEqual(resolved, space) {
            return Data([named]) + Data(name.utf8)
        }
        if let profile = space.copyICCData() as Data?, !profile.isEmpty, profile.count < maximumColorSpaceBytes {
            return Data([icc]) + profile
        }
        return nil
    }

    public static func decode(_ data: Data) -> CGColorSpace? {
        guard let tag = data.first, data.count <= maximumColorSpaceBytes else { return nil }
        let payload = data.dropFirst()
        let space: CGColorSpace?
        switch tag {
        case device:
            space = payload.isEmpty ? CGColorSpaceCreateDeviceRGB() : nil
        case named:
            space = String(data: payload, encoding: .utf8).flatMap { CGColorSpace(name: $0 as CFString) }
        case icc:
            space = payload.isEmpty ? nil : CGColorSpace(iccData: Data(payload) as CFData)
        default:
            space = nil
        }
        guard let space, drawable(space) else { return nil }
        return space
    }

    static func drawable(_ space: CGColorSpace) -> Bool {
        guard space.model == .rgb, space.numberOfComponents == 3, !CGColorSpaceUsesExtendedRange(space) else { return false }
        return CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) != nil
    }

    public static func validInput(width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && width <= maximumSide && height <= maximumSide
    }

    public static func image(metadata: DocumentSubject, surface: IOSurface) -> CGImage? {
        guard metadata.isValid, DocumentLimits.validSurface(surface), surface.pixelFormat == 0x52474241, surface.width == metadata.width, surface.height == metadata.height, surface.bytesPerRow <= IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, surface.width * 4), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return DocumentLimits.image(surface, colorSpace: space)
    }
}
