import Foundation
import DocumentMessages
import DocumentRecords

@available(macOS 12.0, *)
enum DocumentPreparedMarkdownWire {
    private static let magic = Data("DOCMDPR2".utf8)

    static func encode(_ value: DocumentPreparedMarkdown) -> Data? {
        guard value.isValid, let markdown = DocumentMarkdownWire.encode(value.markdown) else { return nil }
        var writer = DocumentWireWriter(magic: magic)
        writer.content(markdown)
        writer.integer(value.formulas.count)
        for formula in value.formulas {
            writer.string(formula.placeholder)
            writer.string(formula.latex)
            writer.bool(formula.block)
            guard writer.optionalContent(formula.image, encode: DocumentImageWire.encode) else { return nil }
            if let raster = formula.raster {
                writer.number(raster.fontSize)
                writer.number(raster.ascent)
                writer.number(raster.descent)
            }
        }
        return writer.finish(limit: DocumentLimits.maximumReplyBytes)
    }

    static func decode(_ data: Data) -> DocumentPreparedMarkdown? {
        DocumentWireReader.decode(data, magic: magic, limit: DocumentLimits.maximumReplyBytes) { reader in
            guard let markdown = DocumentMarkdownWire.decode(try reader.content(limit: DocumentLimits.maximumReplyBytes)) else { return nil }
            let count = try reader.integer()
            guard count <= 200 else { return nil }
            var formulas: [DocumentPreparedMarkdown.Formula] = []
            for _ in 0 ..< count {
                let placeholder = try reader.string(limit: 32), latex = try reader.string(limit: 16384), block = try reader.bool()
                let image = try reader.optionalContent(limit: 16 * 1024 * 1024 + 128, decode: DocumentImageWire.decodePreview)
                let raster = try image.map { try DocumentFormulaRaster(image: $0, fontSize: reader.number(), ascent: reader.number(), descent: reader.number()) }
                formulas.append(.init(placeholder: placeholder, latex: latex, block: block, raster: raster))
            }
            let value = DocumentPreparedMarkdown(markdown: markdown, formulas: formulas)
            return value.isValid ? value : nil
        }
    }
}
