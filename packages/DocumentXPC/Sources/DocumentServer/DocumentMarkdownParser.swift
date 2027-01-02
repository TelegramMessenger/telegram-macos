import DocumentTextCore
import DocumentXPC
import Foundation
import MacPixels
import PlatformFormulaMac
import PlatformServices
import SwiftMath

extension DocumentParser {
    @available(macOS 12.0, *)
    static func importPreparedMarkdown(data: Data) -> DocumentPreparedMarkdown? {
        guard let source = DocumentMarkdownReader.read(data) else { return nil }
        return DocumentPreparedMarkdown.build(markdown: source.markdown, formulas: source.formulas) { latex, block, _ in
            .some(renderMarkdownFormula(latex, block: block))
        }
    }

    private static func renderMarkdownFormula(_ latex: String, block: Bool) -> DocumentFormulaRaster? {
        guard let formula = MTMathRenderer.render(latex: latex, fontSize: CGFloat(DocumentFormulaRaster.defaultFontSize), mode: block ? .display : .text, fonts: MacFormulaFonts.shared),
              DocumentFormulaRaster.fits(formula.size),
              let image = formula.drawing.bitmap(scale: DocumentFormulaRaster.renderScale, color: .black).flatMap({ DocumentImagePreview(image: PlatformImage($0), size: formula.size) }) else { return nil }
        return DocumentFormulaRaster(image: image, fontSize: DocumentFormulaRaster.defaultFontSize, ascent: Double(formula.ascent), descent: Double(formula.descent))
    }
}
