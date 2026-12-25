import DocumentMessages
import DocumentRecords
import DocumentXPC
import Foundation
import MacPixels
import PlatformServices

extension DocumentNaturalWire {
    static func encode(metadata: DocumentPDFMetadata, image: PlatformImage) -> Data? {
        guard let prefix = DocumentNaturalFrame.encode(metadata), image.width == Int(metadata.renderedSize.width), image.height == Int(metadata.renderedSize.height),
              DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: image.width * 4) else { return nil }
        return image.standardBGRA(prefix: prefix, limit: maximumReplyBytes)
    }
}

extension DocumentReceivedPDFWire {
    static func encodeSurface(metadata: DocumentPDFMetadata, image: PlatformImage, rejected: () -> Void = {}) -> (metadata: Data, surface: DocumentSurface)? {
        guard metadata.renderedSize == CGSize(width: image.width, height: image.height), let raster = image.raster(spaces: colorSpaces),
              DocumentRasterFrame.validFormat(bits: raster.bits, pixelBits: raster.pixelBits, info: raster.info),
              let header = DocumentRasterFrame.encode(metadata: metadata, bits: raster.bits, pixelBits: raster.pixelBits, info: raster.info, color: raster.space ?? DocumentRasterFrame.displayColor, profile: raster.profile),
              let pixels = raster.pixels() else { rejected(); return nil }
        return encodeSurface(metadata: header, width: image.width, height: image.height, pixelBits: raster.pixelBits, info: raster.info, sourceRow: raster.bytesPerRow, pixels: pixels)
    }
}
