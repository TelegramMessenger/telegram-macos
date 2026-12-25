import DocumentRecords
import DocumentXPC
import Foundation
import PlatformServices
import SwiftMath

struct PortableFormulaPicture {
    let formula: MTMathRenderedFormula

    var byteCount: Int { Int(ceil(formula.size.width * DocumentFormulaRaster.renderScale)) * Int(ceil(formula.size.height * DocumentFormulaRaster.renderScale)) * 4 }

    func draw() -> DocumentFormulaRaster? {
        guard let picture = formula.drawing.raster(scale: DocumentFormulaRaster.renderScale, color: PlatformColor(red: 0, green: 0, blue: 0)),
              let image = DocumentImagePreview(image: picture, size: formula.size) else { return nil }
        return DocumentFormulaRaster(image: image, fontSize: DocumentFormulaRaster.defaultFontSize, ascent: Double(formula.ascent), descent: Double(formula.descent))
    }
}

enum PortableFormulas {
    private static let fonts = Platform.headless().formulaFonts
    private static let isFontLoaded: Bool = {
        let folder = Bundle.main.bundleURL
        let hasResources = ["bundle", "resources"].contains { FileManager.default.fileExists(atPath: folder.appendingPathComponent("SwiftMath_SwiftMath." + $0).path) }
        return hasResources && formula("x", isBlock: false) != nil
    }()

    static func prepare() { _ = isFontLoaded }

    static func picture(_ latex: String, isBlock: Bool) -> PortableFormulaPicture? {
        guard isFontLoaded, let formula = formula(latex, isBlock: isBlock), DocumentFormulaRaster.fits(formula.size),
              hasEveryLetter(formula.drawing) else { return nil }
        return PortableFormulaPicture(formula: formula)
    }

    private static func formula(_ latex: String, isBlock: Bool) -> MTMathRenderedFormula? {
        MTMathRenderer.render(latex: latex, fontSize: CGFloat(DocumentFormulaRaster.defaultFontSize), mode: isBlock ? .display : .text, fonts: fonts)
    }

    private static func hasEveryLetter(_ drawing: PlatformFormulaDrawing) -> Bool {
        drawing.marks.allSatisfy { mark in
            guard case let .text(text, _, _, _) = mark else { return true }
            return text.allSatisfy { $0.isWhitespace || drawing.font.glyph(for: $0) != 0 }
        }
    }
}
