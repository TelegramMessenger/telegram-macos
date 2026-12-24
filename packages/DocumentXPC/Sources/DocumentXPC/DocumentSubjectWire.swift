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
    static let deviceSpace = MacRaster.deviceRGBColorSpace
    static func transport(of image: DocumentPixelImage) -> (space: DocumentColorSpace, data: Data)? { transport(image.colorSpace) }

    public static func transport(_ space: DocumentColorSpace?) -> (space: DocumentColorSpace, data: Data)? {
        if let space, drawable(space), let data = encode(space) {
            return (space, data)
        }
        let srgb = MacRaster.sRGBColorSpace
        guard let data = encode(srgb) else { return nil }
        return (srgb, data)
    }

    static func encode(_ space: DocumentColorSpace) -> Data? {
        if CFEqual(space, MacRaster.deviceRGBColorSpace) {
            return Data([device])
        }
        if let name = space.name as String?, let resolved = MacRaster.colorSpace(named: name), CFEqual(resolved, space) {
            return Data([named]) + Data(name.utf8)
        }
        if let profile = space.copyICCData() as Data?, !profile.isEmpty, profile.count < maximumColorSpaceBytes {
            return Data([icc]) + profile
        }
        return nil
    }

    public static func decode(_ data: Data) -> DocumentColorSpace? {
        guard let tag = data.first, data.count <= maximumColorSpaceBytes else { return nil }
        let payload = data.dropFirst()
        let space: DocumentColorSpace?
        switch tag {
        case device:
            space = payload.isEmpty ? MacRaster.deviceRGBColorSpace : nil
        case named:
            space = String(data: payload, encoding: .utf8).flatMap { MacRaster.colorSpace(named: $0) }
        case icc:
            space = payload.isEmpty ? nil : MacRaster.colorSpace(iccData: Data(payload))
        default:
            space = nil
        }
        guard let space, drawable(space) else { return nil }
        return space
    }

    static func drawable(_ space: DocumentColorSpace) -> Bool {
        MacRaster.isDrawableRGB(space)
    }

    static func lifted(_ data: Data, surface: DocumentSurface) -> DocumentLiftedSubject? {
        guard let metadata = accepts(data, surface: surface), let image = DocumentLimits.image(surface, colorSpace: MacRaster.sRGBColorSpace) else { return nil }
        return DocumentLiftedSubject(image: image, rect: metadata.rect)
    }
}
#endif
