import RichTextEditorCore

@available(macOS 12, *)
extension DocumentEditor {
    private var maxListLevel: Int { 8 }

    public func indent() { changeIndent(by: 1) }
    public func outdent() { changeIndent(by: -1) }

    private func changeIndent(by delta: Int) {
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
                if let level = p.listMembership?.level {
                    p.listMembership?.level = max(0, min(level + delta, maxListLevel))
                } else {
                    let indent = max(0, p.paragraphAttributes.headIndent + Double(delta) * Double(StyleSheet.listIndentStep))
                    p.paragraphAttributes.headIndent = indent
                    p.paragraphAttributes.firstLineIndent = indent
                }
                restyle(p)
            }
            recomputeSpans()
        }
    }
}
