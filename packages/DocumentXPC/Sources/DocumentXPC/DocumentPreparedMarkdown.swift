import Foundation
import DocumentRecords

@available(macOS 12.0, *)
public struct DocumentPreparedMarkdown: Codable {
    public struct Formula: Codable {
        public let placeholder: String
        public let latex: String
        public let block: Bool
        public let raster: DocumentFormulaRaster?
        public var image: DocumentImagePreview? { raster?.image }

        public init(placeholder: String, latex: String, block: Bool, image: DocumentImagePreview? = nil, raster: DocumentFormulaRaster? = nil) {
            self.placeholder = placeholder
            self.latex = latex
            self.block = block
            self.raster = raster ?? image.map { DocumentFormulaRaster(image: $0, fontSize: 20, ascent: Double($0.size.height), descent: 0) }
        }
    }

    public static let maximumImageBytes = 16 * 1024 * 1024

    public let markdown: DocumentMarkdownText
    public let formulas: [Formula]

    public init(markdown: DocumentMarkdownText, formulas: [Formula]) {
        self.markdown = markdown
        self.formulas = formulas
    }

    public static func build(markdown: DocumentMarkdownText, formulas: [(placeholder: String, latex: String, block: Bool)],
                             render: (String, Bool, Int) -> DocumentFormulaRaster??) -> Self? {
        var built: [Formula] = [], remainingBytes = maximumImageBytes
        for formula in formulas {
            guard let raster = render(formula.latex, formula.block, remainingBytes) else { return nil }
            let bytes = raster?.image.data.count ?? 0
            guard bytes <= remainingBytes else { return nil }
            remainingBytes -= bytes
            built.append(.init(placeholder: formula.placeholder, latex: formula.latex, block: formula.block, raster: raster))
        }
        let value = Self(markdown: markdown, formulas: built)
        return value.isValid ? value : nil
    }

    public var isValid: Bool {
        guard markdown.isSanitized, formulas.count <= 200 else { return false }
        var seen = Set<String>()
        var units = 0
        var imageBytes = 0
        for formula in formulas {
            let count = formula.latex.utf16.count
            guard count > 0, count <= (formula.block ? 4096 : 256),
                  formula.placeholder.utf8.count <= 32, formula.placeholder.hasPrefix("TGMDMATH"), formula.placeholder.hasSuffix("TGMD"),
                  seen.insert(formula.placeholder).inserted else { return false }
            let digits = formula.placeholder.dropFirst(8).dropLast(4)
            guard !digits.isEmpty, digits.utf8.allSatisfy({ (48...57).contains($0) }) else { return false }
            units += count
            guard units <= 20_000 else { return false }
            if let image = formula.image {
                guard formula.raster?.isValid == true, image.data.count <= Self.maximumImageBytes - imageBytes else { return false }
                imageBytes += image.data.count
            }
        }
        return true
    }
}
