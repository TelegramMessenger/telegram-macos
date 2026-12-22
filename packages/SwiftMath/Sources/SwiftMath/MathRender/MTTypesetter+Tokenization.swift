import Foundation

extension MTTypesetter {

    static func createLineForMathList(_ mathList: MTMathList?, font: MTFont?, style: MTLineStyle) -> MTMathListDisplay? {
        createLineForMathList(mathList?.finalized, font: font, style: style, cramped: false)
    }

    static func createLineForMathList(_ mathList: MTMathList?, font: MTFont?, style: MTLineStyle, cramped: Bool) -> MTMathListDisplay? {
        guard let mathList = mathList else { return nil }
        guard let font = font else { return nil }
        guard let firstAtom = mathList.atoms.first, let lastAtom = mathList.atoms.last else {
            // Return empty display instead of nil (matches KaTeX behavior)
            return MTMathListDisplay(withDisplays: [], range: NSMakeRange(0, 0))
        }

        // This is critical for accents and other structures where multi-character
        // text like "xyzw" should stay together as a single atom
        let preprocessedAtoms = MTTypesetter.preprocessMathList(mathList)

        let elements = MTAtomTokenizer(font: font, style: style, cramped: cramped).tokenize(preprocessedAtoms)
        guard !elements.isEmpty else { return nil }

        let displays = MTDisplayGenerator(font: font, style: style).generateDisplays(from: elements)
        let start = firstAtom.indexRange.location
        return MTMathListDisplay(withDisplays: displays, range: NSMakeRange(start, NSMaxRange(lastAtom.indexRange) - start))
    }
}
