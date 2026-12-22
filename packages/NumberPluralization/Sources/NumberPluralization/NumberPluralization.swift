import Foundation
import PluralizationRules

public typealias NumberPluralizationForm = PluralizationRules.NumberPluralizationForm

public func numberPluralizationForm(_ lc: UInt32, _ value: Int32) -> NumberPluralizationForm {
    PluralizationRules.numberPluralizationForm(lc, value)
}

public func languageCodehash(_ code: String?) -> UInt32 {
    guard let code = code else { return 0 }
    let regionalPrefix = code.range(of: #"^[A-Za-z]{2,3}(?=-(?:[A-Za-z]{2}|[A-Za-z]{4}|[0-9]{3})(?:-|$))"#, options: .regularExpression)
    let end = code.firstIndex(of: "_") ?? (code.hasSuffix("-raw") ? code.firstIndex(of: "-") : regionalPrefix?.upperBound) ?? code.endIndex
    let language = String(code[..<end]).lowercased(with: nil)
    let usesEuropeanPortuguese = language == "pt" && ["AO", "CH", "CV", "FR", "GQ", "GW", "LU", "MO", "MZ", "PT", "ST", "TL"].contains(Locale(identifier: code).regionCode ?? "")
    return pluralizationLanguageHash(usesEuropeanPortuguese ? "pt-pt" : language)
}
