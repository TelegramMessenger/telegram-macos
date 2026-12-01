import Foundation

enum DocumentPDFWire {
    private static let magic = Data([68, 79, 67, 80, 68, 70, 0, 2])

    static func encode(_ value: DocumentPDFMetadata) -> Data? {
        guard value.isValid else { return nil }
        var writer = DocumentWireWriter(data: Data(capacity: 64 + value.text.utf8.count))
        writer.data.append(magic)
        writer.integer(value.pageCount)
        writer.number(Double(value.pageSize.width))
        writer.number(Double(value.pageSize.height))
        writer.number(Double(value.renderedSize.width))
        writer.number(Double(value.renderedSize.height))
        writer.number(Double(value.imageSize.width))
        writer.number(Double(value.imageSize.height))
        writer.string(value.text)
        return writer.data
    }

    static func decode(_ data: Data) -> DocumentPDFMetadata? {
        guard data.count <= DocumentLimits.maximumTextUnits * 4 + 64, data.starts(with: magic) else { return nil }
        return try? data.withUnsafeBytes { bytes in
            var reader = DocumentWireReader(data: data, bytes: bytes)
            let pageCount = try reader.integer()
            let pageSize = try CGSize(width: reader.number(), height: reader.number())
            let renderedSize = try CGSize(width: reader.number(), height: reader.number())
            let imageSize = try CGSize(width: reader.number(), height: reader.number())
            let text = try reader.string(limit: DocumentLimits.maximumTextUnits * 4)
            let value = DocumentPDFMetadata(text: text, pageCount: pageCount, pageSize: pageSize, renderedSize: renderedSize, imageSize: imageSize)
            guard reader.offset == data.count, value.isValid else { throw DocumentWireError.invalid }
            return value
        }
    }
}
