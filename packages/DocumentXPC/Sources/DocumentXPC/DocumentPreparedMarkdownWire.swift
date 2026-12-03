import Foundation

@available(macOS 12.0, *)
enum DocumentPreparedMarkdownWire {
    private static let magic = Data("DOCMDPR2".utf8)

    static func encode(_ value: DocumentPreparedMarkdown) -> Data? {
        guard value.isValid, let markdown = DocumentMarkdownWire.encode(value.markdown) else { return nil }
        var writer = DocumentWireWriter(data: magic)
        writer.content(markdown)
        writer.integer(value.formulas.count)
        for formula in value.formulas {
            writer.string(formula.placeholder)
            writer.string(formula.latex)
            writer.integer(formula.block ? 1 : 0)
            if let image = formula.image {
                guard let bytes = DocumentImageWire.encode(image) else { return nil }
                writer.content(bytes)
                writer.number(formula.raster!.fontSize)
                writer.number(formula.raster!.ascent)
                writer.number(formula.raster!.descent)
            } else { writer.content(Data()) }
        }
        return writer.data.count <= DocumentLimits.maximumReplyBytes ? writer.data : nil
    }

    static func decode(_ data: Data) -> DocumentPreparedMarkdown? {
        guard data.count <= DocumentLimits.maximumReplyBytes, data.starts(with: magic) else { return nil }
        return data.withUnsafeBytes { bytes in
            var reader = DocumentWireReader(data: data, bytes: bytes)
            do {
                guard let markdown = DocumentMarkdownWire.decode(try reader.content(limit: DocumentLimits.maximumReplyBytes)) else { return nil }
                let count = try reader.integer()
                guard count <= 200 else { return nil }
                var formulas: [DocumentPreparedMarkdown.Formula] = []
                for _ in 0..<count {
                    let placeholder = try reader.string(limit: 32), latex = try reader.string(limit: 16384), block = try reader.integer()
                    guard block <= 1 else { return nil }
                    let data = try reader.content(limit: 16 * 1024 * 1024 + 128)
                    let image = data.isEmpty ? nil : DocumentImageWire.decodePreview(data)
                    guard data.isEmpty || image != nil else { return nil }
                    let raster: DocumentFormulaRaster?
                    if let image {
                        raster = try DocumentFormulaRaster(image: image, fontSize: reader.number(), ascent: reader.number(), descent: reader.number())
                    } else { raster = nil }
                    formulas.append(.init(placeholder: placeholder, latex: latex, block: block == 1, raster: raster))
                }
                let value = DocumentPreparedMarkdown(markdown: markdown, formulas: formulas)
                return reader.offset == bytes.count && value.isValid ? value : nil
            } catch { return nil }
        }
    }
}
