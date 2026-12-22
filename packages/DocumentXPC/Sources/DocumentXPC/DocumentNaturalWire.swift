import BoundedMemory
import DocumentRecords

public enum DocumentNaturalWire {
    static let maximumReplyBytes = DocumentLimits.maximumPixelBytes + DocumentLimits.maximumTextUnits * 4 + 1024
    private static let failureMagic = Data([68, 79, 67, 70, 65, 73, 76, 0])

    public static func failure(_ stage: String) -> Data {
        failureMagic + Data(stage.utf8.prefix(128))
    }

    public static func diagnostic(_ data: Data) -> String? {
        guard data.count > failureMagic.count, data.count <= failureMagic.count + 128, data.starts(with: failureMagic) else { return nil }
        return String(data: data.dropFirst(failureMagic.count), encoding: .utf8)
    }

    public static func encode(metadata: DocumentPDFMetadata, image: CGImage) -> Data? {
        guard let (prefix, _) = header(metadata), image.width == Int(metadata.renderedSize.width), image.height == Int(metadata.renderedSize.height) else { return nil }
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
        guard let (prefix, _) = header(metadata) else { return nil }
        return DocumentPixelBytes.render(prefix: prefix, width: Int(metadata.renderedSize.width), height: Int(metadata.renderedSize.height), space: pixelSpace, bitmapInfo: pixelInfo, draw: draw)
    }

    private static let pixelSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let pixelInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    private static func header(_ metadata: DocumentPDFMetadata) -> (prefix: Data, count: Int)? {
        guard metadata.isValid, metadata.renderedSize.width.rounded() == metadata.renderedSize.width, metadata.renderedSize.height.rounded() == metadata.renderedSize.height,
              let header = DocumentPDFWire.encode(metadata) else { return nil }
        let count = Int(metadata.renderedSize.width) * Int(metadata.renderedSize.height) * 4
        guard count > 0, count <= DocumentLimits.maximumPixelBytes else { return nil }
        var writer = DocumentWireWriter(data: Data(capacity: 4 + header.count))
        writer.integer(header.count)
        writer.data.append(header)
        return (writer.data, count)
    }

    public static func decode(_ data: Data) -> DocumentPDFPage? {
        if data.starts(with: DocumentReceivedPDFWire.magic) { return DocumentReceivedPDFWire.decode(data) }
        guard data.count >= 4, data.count <= maximumReplyBytes else { return nil }
        var reader = DocumentWireReader(data: data, offset: 0)
        guard let length = try? reader.integer() else { return nil }
        guard length <= data.count - 4, let metadata = DocumentPDFWire.decode(data.subdata(in: data.startIndex + 4 ..< data.startIndex + 4 + length)), metadata.isValid,
              metadata.renderedSize.width.rounded() == metadata.renderedSize.width, metadata.renderedSize.height.rounded() == metadata.renderedSize.height else { return nil }
        let width = Int(metadata.renderedSize.width), height = Int(metadata.renderedSize.height)
        guard DocumentLimits.validPixels(width: width, height: height, bytesPerRow: width * 4), data.count - 4 - length == width * height * 4 else { return nil }
        guard let provider = HeapBytes.dataProvider(data, offset: 4 + length, count: width * height * 4) else { return nil }
        guard let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return DocumentPDFPage(imageSize: metadata.imageSize, image: image, pageCount: metadata.pageCount)
    }
}
