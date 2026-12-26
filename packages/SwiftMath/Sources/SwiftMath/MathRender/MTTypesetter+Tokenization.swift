import Foundation

extension MTTypesetter {

    static func createLineForMathList(
        _ mathList: MTMathList?,
        font: MTFont?,
        style: MTLineStyle,
        cramped: Bool
    ) -> MTMathListDisplay? {
        assert(font != nil)
        guard let mathList = mathList else { return nil }
        guard let font = font else { return nil }
        guard !mathList.atoms.isEmpty else {
            // Return empty display instead of nil (matches KaTeX behavior)
            return MTMathListDisplay(withDisplays: [], range: NSMakeRange(0, 0))
        }

        let preprocessedAtoms = MTTypesetter.preprocessMathList(mathList)

        let tokenizer = MTAtomTokenizer(font: font, style: style, cramped: cramped)
        let elements = tokenizer.tokenize(preprocessedAtoms)

        guard !elements.isEmpty else { return nil }

        let generator = MTDisplayGenerator(font: font, style: style)
        let displays = generator.generateDisplays(from: elements)

        // Determine range from atoms
        let range: NSRange
        if let firstAtom = mathList.atoms.first, let lastAtom = mathList.atoms.last {
            let start = firstAtom.indexRange.location
            let end = NSMaxRange(lastAtom.indexRange)
            range = NSMakeRange(start, end - start)
        } else {
            range = NSMakeRange(0, 0)
        }

        return MTMathListDisplay(withDisplays: displays, range: range)
    }
}
