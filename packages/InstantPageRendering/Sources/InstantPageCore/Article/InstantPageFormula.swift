import Postbox

package protocol InstantPageFormula {
    var latex: String { get }
}

public func instantPageFormulaLatex(in media: Media?) -> String? {
    (media as? InstantPageFormula)?.latex
}
