import RichTextEditorCore

@available(macOS 12, *)
extension DocumentEditor {
    private var maxListLevel: Int { 8 }
    private var paragraphIndentStep: Double { 24 }

    public func indent() { changeIndent(by: 1) }
    public func outdent() { changeIndent(by: -1) }

    private func changeIndent(by delta: Int) {
        guard !boxes.isEmpty else { return }
        var targets: [BlockBox] = []
        let _: Void? = root.firstResultInTree(includingCollapsedQuotes: false) { _, _, box in
            if let paragraph = box as? BlockBox,
               selectionTouchesRange(lo: paragraph.textStart, hi: paragraph.textStart + paragraph.textLength) {
                targets.append(paragraph)
            }
            return nil
        }
        guard !targets.isEmpty else { return }
        editing {
            for p in targets {
                if let m = p.listMembership {
                    let newLevel = max(0, min(m.level + delta, maxListLevel))
                    p.listMembership = ListMembership(marker: m.marker, level: newLevel, checked: m.checked)
                } else {
                    var pa = p.paragraphAttributes
                    let newIndent = max(0, pa.headIndent + Double(delta) * paragraphIndentStep)
                    pa.headIndent = newIndent
                    pa.firstLineIndent = newIndent
                    p.paragraphAttributes = pa
                }
                restyle(p)
            }
            recomputeSpans()
        }
    }
}
