import Foundation
import DocumentRecords

public enum DocumentImageWire {
    public static let previewHeaderBytes = 36
    private static let inputMagic = Data([68, 79, 67, 73, 78, 80, 0, 1])
    private static let previewMagic = Data([68, 79, 67, 73, 77, 71, 0, 1])

    public static func encode(_ value: DocumentFaviconInput) -> Data? {
        guard value.isValid else { return nil }
        var writer = DocumentWireWriter(data: Data(capacity: value.data.count + 40))
        writer.data.append(inputMagic)
        writer.number(Double(value.size.width))
        writer.number(Double(value.size.height))
        writer.number(Double(value.scale))
        writer.integer(value.allowSVG ? 1 : 0)
        writer.content(value.data)
        return writer.data
    }

    public static func decodeInput(_ data: Data) -> DocumentFaviconInput? {
        guard data.count <= DocumentLimits.maximumInputBytes, data.starts(with: inputMagic) else { return nil }
        do {
            var reader = DocumentWireReader(data: data)
            let size = try CGSize(width: reader.number(), height: reader.number())
            let scale = try reader.number()
            let flag = try reader.integer()
            let content = try reader.content(limit: DocumentLimits.maximumInputBytes - 40)
            let value = DocumentFaviconInput(data: content, size: size, scale: scale, allowSVG: flag == 1)
            guard flag <= 1, reader.offset == data.count, value.isValid else { throw DocumentWireError.invalid }
            return value
        } catch { return nil }
    }

    public static func encode(_ value: DocumentImagePreview) -> Data? {
        guard value.isValid else { return nil }
        var writer = DocumentWireWriter(data: Data(capacity: value.data.count + previewHeaderBytes))
        writer.data.append(previewMagic)
        writer.integer(value.width)
        writer.integer(value.height)
        writer.number(Double(value.size.width))
        writer.number(Double(value.size.height))
        writer.content(value.data)
        return writer.data
    }

    public static func decodePreview(_ data: Data) -> DocumentImagePreview? {
        guard data.count <= DocumentTextAttachment.maximumBytes + previewHeaderBytes, data.starts(with: previewMagic) else { return nil }
        do {
            var reader = DocumentWireReader(data: data)
            let width = try reader.integer()
            let height = try reader.integer()
            let size = try CGSize(width: reader.number(), height: reader.number())
            let content = try reader.content(limit: DocumentTextAttachment.maximumBytes)
            let value = DocumentImagePreview(data: content, width: width, height: height, size: size)
            guard reader.offset == data.count, value.isValid else { throw DocumentWireError.invalid }
            return value
        } catch { return nil }
    }
}
