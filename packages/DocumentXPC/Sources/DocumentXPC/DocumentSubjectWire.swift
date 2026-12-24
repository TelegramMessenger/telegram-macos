import Foundation
import DocumentRecords
#if canImport(CoreGraphics)
import MacPixels
#endif
import PlatformServices

public struct DocumentLiftedSubject {
    public let image: PlatformImage
    public let rect: CGRect
}

public enum DocumentSubjectWire {
    public static let maximumSide = DocumentLimits.maximumSubjectSide
    public static let maximumColorSpaceBytes = DocumentLimits.maximumColorSpaceBytes
    private static let device: UInt8 = 0
    private static let named: UInt8 = 1
    private static let icc: UInt8 = 2

    public static func validInput(width: Int, height: Int) -> Bool {
        DocumentLimits.validDimensions(width: width, height: height, maximumSide: maximumSide)
    }

    static func validPoint(_ point: CGPoint) -> CGPoint? { (0 ... 1).contains(point.x) && (0 ... 1).contains(point.y) ? point : nil }

    static func accepts(_ data: Data, surface: DocumentSurface) -> DocumentSubject? {
        guard let metadata = DocumentWire.decode(DocumentSubject.self, data: data), metadata.isValid, DocumentLimits.validSurface(surface), surface.pixelFormat == 0x52474241, surface.width == metadata.width, surface.height == metadata.height, surface.bytesPerRow <= DocumentLimits.alignedRow(width: surface.width) else { return nil }
        return metadata
    }

    public static func transport(_ space: PlatformColorSpace?) -> (space: PlatformColorSpace, data: Data)? {
        if let space, space.isDrawable, let data = encode(space) { return (space, data) }
        return encode(.sRGB).map { (.sRGB, $0) }
    }

    static func encode(_ space: PlatformColorSpace) -> Data? {
        switch space {
        case .deviceRGB: return Data([device])
        case let .named(name): return Data([named]) + Data(name.utf8)
        case let .profile(profile): return !profile.isEmpty && profile.count < maximumColorSpaceBytes ? Data([icc]) + profile : nil
        }
    }

    public static func decode(_ data: Data) -> PlatformColorSpace? {
        guard let tag = data.first, data.count <= maximumColorSpaceBytes else { return nil }
        let payload = data.dropFirst()
        let space: PlatformColorSpace?
        switch tag {
        case device: space = payload.isEmpty ? .deviceRGB : nil
        case named: space = String(data: payload, encoding: .utf8).map(PlatformColorSpace.named)
        case icc: space = payload.isEmpty ? nil : .profile(Data(payload))
        default: space = nil
        }
        return space.flatMap { $0.isDrawable ? $0 : nil }
    }

    static func lifted(_ data: Data, surface: DocumentSurface) -> DocumentLiftedSubject? {
        accepts(data, surface: surface).flatMap { metadata in DocumentLimits.image(surface).map { DocumentLiftedSubject(image: $0, rect: metadata.rect) } }
    }
}
