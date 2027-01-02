import Foundation

@available(macOS 12, *)
extension DocumentEditor {
    func selectWord(at pos: Int) {
        guard let (from, to) = tokenizer.wordRange(atGlobal: pos) else { return }
        applySelection(from: from, to: to)
    }

    func selectParagraph(at pos: Int) {
        guard let (from, to) = tokenizer.paragraphRange(atGlobal: pos) else { return }
        applySelection(from: from, to: to)
    }

    func selectAllText() {
        applySelection(from: boxes.first?.nodeStart ?? firstRenderableGlobal(), to: lastRenderableGlobal())
    }

    func applySelection(from: Int, to: Int) {
        anchor = clampGlobal(from); head = clampGlobal(to)
        needsDisplay = true; notifySelectionChanged()
    }
}
