import Foundation
import DocumentRecords

public enum DocumentPDFWire {
    private static let magic = Data([68, 79, 67, 80, 68, 70, 0, 2])

    public static func encode(_ value: DocumentPDFMetadata) -> Data? {
        guard value.isValid else { return nil }
        var writer = DocumentWireWriter(magic: magic, capacity: 64 + value.text.utf8.count)
        writer.integer(value.pageCount)
        writer.size(value.pageSize)
        writer.size(value.renderedSize)
        writer.size(value.imageSize)
        writer.string(value.text)
        return writer.data
    }

    public static func decode(_ data: Data) -> DocumentPDFMetadata? {
        DocumentWireReader.decode(data, magic: magic, limit: DocumentLimits.maximumTextUnits * 4 + 64) { reader in
            let pageCount = try reader.integer(), pageSize = try reader.size(), renderedSize = try reader.size(), imageSize = try reader.size()
            let value = DocumentPDFMetadata(text: try reader.string(limit: DocumentLimits.maximumTextUnits * 4), pageCount: pageCount, pageSize: pageSize, renderedSize: renderedSize, imageSize: imageSize)
            return value.isValid ? value : nil
        }
    }
}
