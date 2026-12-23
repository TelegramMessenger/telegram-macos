import Colors; import Foundation; import LoomCore; import LoomUI; import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
extension DocumentCanvasSession {
    static let maxFormulaLength = 1024

    func insertFormula(latex: String) {
        let trimmed = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !boxes.isEmpty, (trimmed as NSString).length <= DocumentCanvasSession.maxFormulaLength else { return }
        if caretIsInCodeRegion() { return }
        editing {
            if let (lo, hi) = formulaTargetRange() { anchor = lo; head = hi }
            if selFrom != selTo { applySelectionReplace(globalFrom: selFrom, globalTo: selTo, text: "") }
            guard !trimmed.isEmpty else { return }
            guard let (region, local) = prepareInlineInsertion() else { return }
            if Self.regionIsCode(region.ref) { return }
            let attributes = formulaAttributes(latex: trimmed, basedOn: typingAttributeDict(region: region, atLocal: local))
            replaceInlineAtom(in: region, from: local, to: local, attributes: attributes)
        }
    }

    func currentFormula() -> String? {
        if selFrom != selTo {
            return (selTo - selFrom == 1) ? formulaLatex(atGlobal: selFrom) : nil
        }
        return formulaLatex(atGlobal: head - 1) ?? formulaLatex(atGlobal: head)
    }

    func formulaAtomRange(atCanvasPoint p: NSPoint) -> (Int, Int)? {
        let pos = closestGlobalPosition(to: p)
        for atomStart in [pos, pos - 1] where atomStart >= 0 {
            guard formulaLatex(atGlobal: atomStart) != nil else { continue }
            let a = caretRect(forGlobal: atomStart)
            let b = caretRect(forGlobal: atomStart + 1)
            let loX = min(a.minX, b.minX) - 2, hiX = max(a.minX, b.minX) + 2
            if p.x >= loX, p.x <= hiX, p.y >= a.minY - 2, p.y <= a.maxY + 2 { return (atomStart, atomStart + 1) }
        }
        return nil
    }

    func formulaLatex(atGlobal pos: Int) -> String? {
        guard pos >= 0, let (region, local) = leafRegion(containingGlobal: pos) else { return nil }
        let ns = region.layout.attributedString
        guard local < ns.length else { return nil }
        return ns.attribute(.rtFormula, at: local, effectiveRange: nil) as? String
    }

    private func formulaTargetRange() -> (Int, Int)? {
        if selFrom != selTo {
            return (selTo - selFrom == 1 && formulaLatex(atGlobal: selFrom) != nil) ? (selFrom, selTo) : nil
        }
        if formulaLatex(atGlobal: head - 1) != nil { return (head - 1, head) }
        if formulaLatex(atGlobal: head) != nil { return (head, head + 1) }
        return nil
    }

    private func formulaAttributes(latex: String, basedOn attrs: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        let font = LoomFont.attribute(attrs[.font]) ?? mapper.styleSheet.font(for: .body, attributes: .plain)
        let color = PlatformColor.attribute(attrs[.foregroundColor]) ?? editorAppearance.defaultForeground
        var fragAttrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color.ink, .rtFormula: latex]
        if let att = FormulaTextAttachment(latex: latex, fontSize: font.pointSize, color: color) { fragAttrs[.attachment] = att.attribute }
        if let ps = attrs[.paragraphStyle] { fragAttrs[.paragraphStyle] = ps }
        return fragAttrs
    }
}
