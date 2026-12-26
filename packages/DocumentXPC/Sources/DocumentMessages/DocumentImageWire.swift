import Foundation
import DocumentRecords

public enum DocumentImageWire {
    public static let previewHeaderBytes = 36
    private static let inputMagic = Data([68, 79, 67, 73, 78, 80, 0, 1])
    private static let previewMagic = Data([68, 79, 67, 73, 77, 71, 0, 1])

    public static func encode(_ value: DocumentFaviconInput) -> Data? {
        guard value.isValid else { return nil }
        var writer = DocumentWireWriter(magic: inputMagic, capacity: value.data.count + 40)
        writer.size(value.size)
        writer.number(Double(value.scale))
        writer.bool(value.allowSVG)
        writer.content(value.data)
        return writer.data
    }

    public static func decodeInput(_ data: Data) -> DocumentFaviconInput? {
        DocumentWireReader.decode(data, magic: inputMagic, limit: DocumentLimits.maximumInputBytes) { reader in
            let size = try reader.size(), scale = try reader.number(), allowSVG = try reader.bool()
            let value = DocumentFaviconInput(data: try reader.content(limit: DocumentLimits.maximumInputBytes - 40), size: size, scale: scale, allowSVG: allowSVG)
            return value.isValid ? value : nil
        }
    }

    public static func encode(_ value: DocumentImagePreview) -> Data? {
        guard value.isValid else { return nil }
        var writer = DocumentWireWriter(magic: previewMagic, capacity: value.data.count + previewHeaderBytes)
        writer.preview(value)
        return writer.data
    }

    public static func decodePreview(_ data: Data) -> DocumentImagePreview? {
        DocumentWireReader.decode(data, magic: previewMagic, limit: DocumentTextAttachment.maximumBytes + previewHeaderBytes) { reader in
            let value = try reader.preview(limit: DocumentTextAttachment.maximumBytes)
            return value.isValid ? value : nil
        }
    }
}
