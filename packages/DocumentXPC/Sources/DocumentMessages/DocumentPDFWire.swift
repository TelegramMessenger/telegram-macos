import Foundation
import DocumentRecords

public enum DocumentPDFWire {
    private static let magic = Data([68, 79, 67, 80, 68, 70, 0, 2])

    public static func encode(_ value: DocumentPDFMetadata) -> Data? {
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

    public static func decode(_ data: Data) -> DocumentPDFMetadata? {
        guard data.count <= DocumentLimits.maximumTextUnits * 4 + 64, data.starts(with: magic) else { return nil }
        do {
            var reader = DocumentWireReader(data: data)
            let pageCount = try reader.integer()
            let pageSize = try CGSize(width: reader.number(), height: reader.number())
            let renderedSize = try CGSize(width: reader.number(), height: reader.number())
            let imageSize = try CGSize(width: reader.number(), height: reader.number())
            let text = try reader.string(limit: DocumentLimits.maximumTextUnits * 4)
            let value = DocumentPDFMetadata(text: text, pageCount: pageCount, pageSize: pageSize, renderedSize: renderedSize, imageSize: imageSize)
            guard reader.offset == data.count, value.isValid else { throw DocumentWireError.invalid }
            return value
        } catch { return nil }
    }
}
