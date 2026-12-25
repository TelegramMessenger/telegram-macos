import Foundation
import DocumentRecords

public enum DocumentWallpaperWire {
    private static let inputMagic = Data([68, 79, 67, 87, 65, 76, 73, 2])
    private static let resultMagic = Data([68, 79, 67, 87, 65, 76, 79, 1])

    public static func encode(_ input: DocumentWallpaperInput) -> Data? {
        guard input.isValid else { return nil }
        var writer = DocumentWireWriter(magic: inputMagic, capacity: input.data.count + (input.pattern?.data.count ?? 0) + 72)
        writer.size(input.size)
        writer.number(Double(input.scale))
        writer.bool(input.render)
        writer.content(input.data)
        return writer.optionalContent(input.pattern, encode: DocumentImageWire.encode) ? writer.data : nil
    }

    public static func decodeInput(_ data: Data) -> DocumentWallpaperInput? {
        DocumentWireReader.decode(data, magic: inputMagic, limit: DocumentLimits.maximumInputBytes) { reader in
            let size = try reader.size(), scale = try reader.number(), render = try reader.bool()
            let xml = try reader.content(limit: DocumentWallpaperInput.maximumDataBytes)
            let pattern = try reader.optionalContent(limit: DocumentTextAttachment.maximumBytes + 128, decode: DocumentImageWire.decodePreview)
            let input = DocumentWallpaperInput(data: xml, size: size, pattern: pattern, render: render, scale: CGFloat(scale))
            return input.isValid ? input : nil
        }
    }

    public static func encode(_ result: DocumentWallpaperResult) -> Data? {
        guard result.isValid else { return nil }
        var writer = DocumentWireWriter(magic: resultMagic, capacity: (result.image?.data.count ?? 0) + 64)
        guard writer.optionalContent(result.image, encode: DocumentImageWire.encode),
              writer.optionalContent(result.metadata, encode: { $0.jsonData().flatMap { $0.count <= DocumentWallpaperMetadata.maximumJSONBytes ? $0 : nil } }) else { return nil }
        return writer.data
    }

    public static func decodeResult(_ data: Data) -> DocumentWallpaperResult? {
        DocumentWireReader.decode(data, magic: resultMagic, limit: DocumentLimits.maximumReplyBytes) { reader in
            let image = try reader.optionalContent(limit: DocumentTextAttachment.maximumBytes + 128, decode: DocumentImageWire.decodePreview)
            let metadata = try reader.optionalContent(limit: DocumentWallpaperMetadata.maximumJSONBytes) {
                try? JSONDecoder().decode(DocumentWallpaperMetadata.self, from: $0)
            }
            let result = DocumentWallpaperResult(image: image, metadata: metadata)
            return result.isValid ? result : nil
        }
    }
}
