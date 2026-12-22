import Foundation

enum MTElementContent {
    case text(String)
    case display(MTDisplay)
    case `operator`(String, type: MTMathAtomType)
    case space(CGFloat)
    case script(MTDisplay, isSuper: Bool)
}

struct MTFormulaElement {
    let content: MTElementContent
    let width: CGFloat
    let originalAtom: MTMathAtom
    var groupId: UUID?
}
