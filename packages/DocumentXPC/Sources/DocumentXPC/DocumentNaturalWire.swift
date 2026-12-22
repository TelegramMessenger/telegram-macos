import BoundedMemory
import DocumentMessages
import DocumentRecords

public enum DocumentNaturalWire {
    static let maximumReplyBytes = DocumentRasterFrame.maximumReplyBytes
    private static let failureMagic = Data([68, 79, 67, 70, 65, 73, 76, 0])

    public static func failure(_ stage: String) -> Data {
        failureMagic + Data(stage.utf8.prefix(128))
    }

    public static func diagnostic(_ data: Data) -> String? {
        guard data.count > failureMagic.count, data.count <= failureMagic.count + 128, data.starts(with: failureMagic) else { return nil }
        return String(data: data.dropFirst(failureMagic.count), encoding: .utf8)
    }

    public static func encode(metadata: DocumentPDFMetadata, image: CGImage) -> Data? {
        guard let prefix = DocumentNaturalFrame.encode(metadata), image.width == Int(metadata.renderedSize.width), image.height == Int(metadata.renderedSize.height) else { return nil }
        if image.colorSpace == pixelSpace, image.bitmapInfo.rawValue == pixelInfo, image.bitsPerComponent == 8, image.bitsPerPixel == 32 {
            var data = prefix
            if DocumentPixelBytes.appendRows(of: image, rowBytes: image.width * 4, to: &data) { return data }
        }
        return encode(metadata: metadata) { context in
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
    }

    public static func encode(metadata: DocumentPDFMetadata, draw: (CGContext) -> Bool) -> Data? {
        guard let prefix = DocumentNaturalFrame.encode(metadata) else { return nil }
        return DocumentPixelBytes.render(prefix: prefix, width: Int(metadata.renderedSize.width), height: Int(metadata.renderedSize.height), space: pixelSpace, bitmapInfo: pixelInfo, draw: draw)
    }

    private static let pixelSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let pixelInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    public static func decode(_ data: Data) -> DocumentPDFPage? {
        if DocumentRasterFrame.isReply(data) { return DocumentReceivedPDFWire.decode(data) }
        guard let frame = DocumentNaturalFrame.decode(data), let provider = HeapBytes.dataProvider(data, offset: frame.pixelOffset, count: frame.width * frame.height * 4) else { return nil }
        guard let image = CGImage(width: frame.width, height: frame.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: frame.width * 4, space: pixelSpace, bitmapInfo: CGBitmapInfo(rawValue: pixelInfo), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return DocumentPDFPage(imageSize: frame.metadata.imageSize, image: image, pageCount: frame.metadata.pageCount)
    }
}
