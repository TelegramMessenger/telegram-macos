import Foundation
import PluralizationRules

public typealias NumberPluralizationForm = PluralizationRules.NumberPluralizationForm

public func numberPluralizationForm(_ lc: UInt32, _ value: Int32) -> NumberPluralizationForm {
    PluralizationRules.numberPluralizationForm(lc, value)
}

public func languageCodehash(_ code: String?) -> UInt32 {
    guard let code = code else { return 0 }
    let rawSuffix = code.hasSuffix("-raw") ? code.firstIndex(of: "-") : nil
    let end = code.firstIndex(of: "_") ?? rawSuffix ?? code.endIndex
    return pluralizationLanguageHash(String(code[..<end]).lowercased(with: nil))
}
