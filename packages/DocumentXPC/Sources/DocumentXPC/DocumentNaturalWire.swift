#if canImport(CoreGraphics)
import BoundedMemory
import PlatformRasterMac
import DocumentMessages
import DocumentRecords

public enum DocumentNaturalWire {
    static let maximumReplyBytes = DocumentRasterFrame.maximumReplyBytes
    public static func encode(metadata: DocumentPDFMetadata, image: CGImage) -> Data? {
        guard let prefix = DocumentNaturalFrame.encode(metadata), image.width == Int(metadata.renderedSize.width), image.height == Int(metadata.renderedSize.height) else { return nil }
        if image.colorSpace == pixelSpace, image.bitmapInfo.rawValue == MacRasterLayout.bgra.info, image.bitsPerComponent == 8, image.bitsPerPixel == 32 {
            var data = prefix
            if DocumentPixelBytes.appendRows(of: image, rowBytes: image.width * 4, to: &data) { return data }
        }
        guard DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: image.width * 4) else { return nil }
        return image.bytes(in: pixelSpace, .bgra, prefix: prefix, limit: maximumReplyBytes)
    }

    private static let pixelSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    public static func decode(_ data: Data) -> DocumentPDFPage? {
        guard let frame = DocumentNaturalFrame.decode(data), let provider = HeapBytes.dataProvider(data, offset: frame.pixelOffset, count: frame.width * frame.height * 4) else { return nil }
        guard let image = CGImage(width: frame.width, height: frame.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: frame.width * 4, space: pixelSpace, bitmapInfo: CGBitmapInfo(rawValue: MacRasterLayout.bgra.info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return DocumentPDFPage(imageSize: frame.metadata.imageSize, image: image, pageCount: frame.metadata.pageCount)
    }
}
#endif
