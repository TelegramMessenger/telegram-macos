import DocumentMessages
import DocumentRecords
import DocumentXPC
import Foundation
import MacPixels
import PlatformServices

enum DocumentPixelBytes {
    static func appendRows(of image: PlatformImage, rowBytes row: Int, to data: inout Data) -> Bool {
        image.appendRows(rowBytes: row, to: &data)
    }
}

extension DocumentNaturalWire {
    static func encode(metadata: DocumentPDFMetadata, image: PlatformImage) -> Data? {
        guard let prefix = DocumentNaturalFrame.encode(metadata),
              image.width == Int(metadata.renderedSize.width), image.height == Int(metadata.renderedSize.height),
              DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: image.width * 4) else { return nil }
        return image.srgbBGRABytes(prefix: prefix, limit: maximumReplyBytes)
    }
}

extension DocumentReceivedPDFWire {
    static func encodeSurface(metadata: DocumentPDFMetadata, image: PlatformImage, rejected: () -> Void = {}) -> (metadata: Data, surface: DocumentSurface)? {
        guard metadata.renderedSize == CGSize(width: image.width, height: image.height),
              let raw = image.rawSurfaceSource(colorSpaces: colorSpaces),
              DocumentRasterFrame.validFormat(bits: raw.bits, pixelBits: raw.pixelBits, info: raw.info),
              let header = DocumentRasterFrame.encode(metadata: metadata, bits: raw.bits, pixelBits: raw.pixelBits, info: raw.info, color: raw.colorIndex ?? DocumentRasterFrame.displayColor, profile: raw.profileFingerprint) else {
            rejected()
            return nil
        }
        return encodeSurface(metadata: header, width: image.width, height: image.height, pixelBits: raw.pixelBits, info: raw.info, sourceRow: raw.bytesPerRow, pixels: raw.pixels)
    }
}
