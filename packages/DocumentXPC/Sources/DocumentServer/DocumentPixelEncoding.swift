import BoundedMemory
import DocumentMessages
import DocumentRecords
import DocumentXPC
import Foundation
import MacPixels
import PlatformRasterMac
import PlatformServices

enum DocumentPixelBytes {
    static func appendRows(of image: CGImage, rowBytes row: Int, to data: inout Data) -> Bool {
        let stride = image.bytesPerRow, height = image.height
        guard row > 0, height > 0, stride >= row, let source = image.dataProvider?.data, stride <= CFDataGetLength(source) / height,
              let rows = HeapBytes.rows(of: source, sourceRow: stride, rowBytes: row, rows: height, prefix: data) else { return false }
        data = rows
        return true
    }
}

extension DocumentNaturalWire {
    static func encode(metadata: DocumentPDFMetadata, image: CGImage) -> Data? {
        guard let prefix = DocumentNaturalFrame.encode(metadata), image.width == Int(metadata.renderedSize.width), image.height == Int(metadata.renderedSize.height) else { return nil }
        if image.colorSpace == pixelSpace, image.bitmapInfo.rawValue == MacRasterLayout.bgra.info, image.bitsPerComponent == 8, image.bitsPerPixel == 32 {
            var data = prefix
            if DocumentPixelBytes.appendRows(of: image, rowBytes: image.width * 4, to: &data) { return data }
        }
        guard DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: image.width * 4) else { return nil }
        return image.bytes(in: pixelSpace, .bgra, prefix: prefix, limit: maximumReplyBytes)
    }

    private static let pixelSpace = CGColorSpace(name: CGColorSpace.sRGB)!
}

extension DocumentReceivedPDFWire {
    static func encodeSurface(metadata: DocumentPDFMetadata, image: CGImage, rejected: () -> Void = {}) -> (metadata: Data, surface: DocumentSurface)? {
        guard let header = encodeMetadata(metadata: metadata, image: image),
              let source = image.dataProvider?.data, image.bytesPerRow <= CFDataGetLength(source) / image.height else { rejected(); return nil }
        return encodeSurface(metadata: header, width: image.width, height: image.height, pixelBits: image.bitsPerPixel, info: image.bitmapInfo.rawValue, sourceRow: image.bytesPerRow, pixels: source as NSData)
    }

    private static func encodeMetadata(metadata: DocumentPDFMetadata, image: CGImage) -> Data? {
        guard metadata.renderedSize == CGSize(width: image.width, height: image.height), image.decode == nil, !image.isMask,
              image.bytesPerRow >= image.width * image.bitsPerPixel / 8,
              DocumentRasterFrame.validFormat(bits: image.bitsPerComponent, pixelBits: image.bitsPerPixel, info: image.bitmapInfo.rawValue),
              let space = image.colorSpace else { return nil }
        let color: Int
        let fingerprint: Data
        if let index = PlatformColorSpace(space).flatMap(colorSpaces.firstIndex(of:)) {
            color = index
            fingerprint = Data()
        } else if let display = MacDisplayProfile.current(matching: space), display.native == space {
            color = DocumentRasterFrame.displayColor
            fingerprint = display.fingerprint
        } else {
            return nil
        }
        return DocumentRasterFrame.encode(metadata: metadata, bits: image.bitsPerComponent, pixelBits: image.bitsPerPixel, info: image.bitmapInfo.rawValue, color: color, profile: fingerprint)
    }
}
