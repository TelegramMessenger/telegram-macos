import TelegramCore

package protocol InstantPageFormula {
    var latex: String { get }
}

public func instantPageFormulaLatex(in media: EngineMedia?) -> String? {
    guard case let .custom(custom)? = media else { return nil }
    return (custom as? InstantPageFormula)?.latex
}
