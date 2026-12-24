import DocumentRecords
import Foundation
#if canImport(CoreGraphics)
import BoundedMemory
import PlatformRasterMac
#endif

public struct DocumentLiftedSubject {
    public let image: DocumentPixelImage
    public let rect: CGRect
}

public enum DocumentSubjectWire {
    public static let maximumSide = DocumentLimits.maximumSubjectSide
    public static let maximumColorSpaceBytes = DocumentLimits.maximumColorSpaceBytes
    static let device: UInt8 = 0
    static let named: UInt8 = 1
    static let icc: UInt8 = 2

    public static func validInput(width: Int, height: Int) -> Bool {
        DocumentLimits.validDimensions(width: width, height: height, maximumSide: maximumSide)
    }

    static func validPoint(_ point: CGPoint) -> CGPoint? { (0 ... 1).contains(point.x) && (0 ... 1).contains(point.y) ? point : nil }

    static func accepts(_ data: Data, surface: DocumentSurface) -> DocumentSubject? {
        guard let metadata = DocumentWire.decode(DocumentSubject.self, data: data), metadata.isValid, DocumentLimits.validSurface(surface), surface.pixelFormat == 0x52474241, surface.width == metadata.width, surface.height == metadata.height, surface.bytesPerRow <= DocumentLimits.alignedRow(width: surface.width) else { return nil }
        return metadata
    }
}

#if canImport(CoreGraphics)
extension DocumentSubjectWire {
    static let deviceSpace = CGColorSpaceCreateDeviceRGB()
    static func transport(of image: CGImage) -> (space: CGColorSpace, data: Data)? { transport(image.colorSpace) }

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
        return HeapBytes.render(width: 1, height: 1, bytesPerRow: 4, space: space, bitmapInfo: MacRasterLayout.rgba.info, limit: 4) { _ in true } != nil
    }

    static func lifted(_ data: Data, surface: DocumentSurface) -> DocumentLiftedSubject? {
        guard let metadata = accepts(data, surface: surface), let image = CGColorSpace(name: CGColorSpace.sRGB).flatMap({ DocumentLimits.image(surface, colorSpace: $0) }) else { return nil }
        return DocumentLiftedSubject(image: image, rect: metadata.rect)
    }
}
#endif
