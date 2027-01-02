import Colors; import Foundation; import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
extension DocumentEditor {
    static let maxFormulaLength = 1024

    public func insertFormula(latex: String) {
        let trimmed = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf16.count <= Self.maxFormulaLength else { return }
        insertInlineAtom(replacing: currentFormulaPosition()?.start, deleting: trimmed.isEmpty) {
            formulaAttributes(latex: trimmed, basedOn: $0)
        }
    }

    public func currentFormula() -> String? { currentFormulaPosition()?.latex }

    func selectFormula(atCanvasPoint p: NSPoint, near pos: Int) -> Bool {
        for atomStart in [pos, pos - 1] where atomStart >= 0 {
            guard formulaLatex(atGlobal: atomStart) != nil else { continue }
            let a = caretRect(forGlobal: atomStart)
            let b = caretRect(forGlobal: atomStart + 1)
            let loX = min(a.minX, b.minX) - 2, hiX = max(a.minX, b.minX) + 2
            if p.x >= loX, p.x <= hiX, p.y >= a.minY - 2, p.y <= a.maxY + 2 {
                applySelection(from: atomStart, to: atomStart + 1)
                return true
            }
        }
        return false
    }

    func formulaLatex(atGlobal pos: Int) -> String? {
        guard pos >= 0, let (region, local) = leafRegion(containingGlobal: pos) else { return nil }
        let ns = region.layout.attributedString
        guard local < ns.length else { return nil }
        return ns.attribute(.rtFormula, at: local, effectiveRange: nil) as? String
    }

    private func currentFormulaPosition() -> (start: Int, latex: String)? {
        guard selTo - selFrom <= 1 else { return nil }
        if selFrom == selTo, let latex = formulaLatex(atGlobal: head - 1) { return (head - 1, latex) }
        return formulaLatex(atGlobal: selFrom).map { (selFrom, $0) }
    }

    private func formulaAttributes(latex: String, basedOn attrs: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        let font = editorFont(attrs[.font]) ?? mapper.styleSheet.font(for: .body, attributes: .plain)
        let color = PlatformColor.attribute(attrs[.foregroundColor]) ?? editorAppearance.defaultForeground
        var fragAttrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color.ink, .rtFormula: latex]
        if let att = FormulaTextAttachment(latex: latex, fontSize: font.pointSize, color: color) { fragAttrs[.attachment] = att.attribute }
        if let ps = attrs[.paragraphStyle] { fragAttrs[.paragraphStyle] = ps }
        return fragAttrs
    }
}
