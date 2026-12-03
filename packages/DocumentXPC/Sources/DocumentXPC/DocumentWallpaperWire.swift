import Foundation

enum DocumentWallpaperWire {
    private static let inputMagic = Data([68, 79, 67, 87, 65, 76, 73, 2])
    private static let resultMagic = Data([68, 79, 67, 87, 65, 76, 79, 1])

    static func encode(_ input: DocumentWallpaperInput) -> Data? {
        guard input.isValid else { return nil }
        let pattern: Data
        if let image = input.pattern {
            guard let encoded = DocumentImageWire.encode(image) else { return nil }
            pattern = encoded
        } else { pattern = Data() }
        var writer = DocumentWireWriter(data: Data(capacity: input.data.count + pattern.count + 36))
        writer.data.append(inputMagic)
        writer.number(Double(input.size.width))
        writer.number(Double(input.size.height))
        writer.number(Double(input.scale))
        writer.integer(input.render ? 1 : 0)
        writer.content(input.data)
        writer.content(pattern)
        return writer.data
    }

    static func decodeInput(_ data: Data) -> DocumentWallpaperInput? {
        guard data.count <= DocumentLimits.maximumInputBytes, data.starts(with: inputMagic) else { return nil }
        return data.withUnsafeBytes { bytes in
            var reader = DocumentWireReader(data: data, bytes: bytes)
            do {
                let width = try reader.number(), height = try reader.number(), scale = try reader.number(), render = try reader.integer()
                guard render <= 1 else { return nil }
                let xml = try reader.content(limit: 8 * 1024 * 1024)
                let pixels = try reader.content(limit: DocumentTextAttachment.maximumBytes + 128)
                let pattern = pixels.isEmpty ? nil : DocumentImageWire.decodePreview(pixels)
                guard reader.offset == bytes.count, pixels.isEmpty || pattern != nil else { return nil }
                let input = DocumentWallpaperInput(data: xml, size: CGSize(width: width, height: height), pattern: pattern, render: render == 1, scale: CGFloat(scale))
                return input.isValid ? input : nil
            } catch { return nil }
        }
    }

    static func encode(_ result: DocumentWallpaperResult) -> Data? {
        guard result.isValid else { return nil }
        let image: Data
        if let preview = result.image {
            guard let encoded = DocumentImageWire.encode(preview) else { return nil }
            image = encoded
        } else { image = Data() }
        let metadata: Data
        if let slots = result.metadata {
            guard let encoded = slots.jsonData(), encoded.count <= 2 * 1024 * 1024 else { return nil }
            metadata = encoded
        } else { metadata = Data() }
        var writer = DocumentWireWriter(data: Data(capacity: image.count + metadata.count + 16))
        writer.data.append(resultMagic)
        writer.content(image)
        writer.content(metadata)
        return writer.data
    }

    static func decodeResult(_ data: Data) -> DocumentWallpaperResult? {
        guard data.count <= DocumentLimits.maximumReplyBytes, data.starts(with: resultMagic) else { return nil }
        return data.withUnsafeBytes { bytes in
            var reader = DocumentWireReader(data: data, bytes: bytes)
            do {
                let pixels = try reader.content(limit: DocumentTextAttachment.maximumBytes + 128)
                let slots = try reader.content(limit: 2 * 1024 * 1024)
                let image = pixels.isEmpty ? nil : DocumentImageWire.decodePreview(pixels)
                let metadata = slots.isEmpty ? nil : try? JSONDecoder().decode(DocumentWallpaperMetadata.self, from: slots)
                guard reader.offset == bytes.count, pixels.isEmpty || image != nil, slots.isEmpty || metadata != nil else { return nil }
                let result = DocumentWallpaperResult(image: image, metadata: metadata)
                return result.isValid ? result : nil
            } catch { return nil }
        }
    }
}
