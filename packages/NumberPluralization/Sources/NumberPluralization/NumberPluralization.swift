import Foundation
import PluralizationRules

public typealias NumberPluralizationForm = PluralizationRules.NumberPluralizationForm

public func numberPluralizationForm(_ lc: UInt32, _ value: Int32) -> NumberPluralizationForm {
    PluralizationRules.numberPluralizationForm(lc, value)
}

public func languageCodehash(_ code: String?) -> UInt32 {
    guard let code = code else { return 0 }
    let tag = code.prefix { $0 != "@" }
    let regionalPrefix = tag.range(of: #"^[A-Za-z]{2,3}(?=-(?:[A-Za-z]{2}|[A-Za-z]{4}|[0-9]{3})(?:-|$))"#, options: .regularExpression)
    let end = tag.firstIndex(of: "_") ?? (tag.hasSuffix("-raw") ? tag.firstIndex(of: "-") : regionalPrefix?.upperBound) ?? tag.endIndex
    let language = String(tag[..<end]).lowercased(with: nil)
    let usesEuropeanPortuguese = language == "pt" && ["AO", "CH", "CV", "FR", "GQ", "GW", "LU", "MO", "MZ", "PT", "ST", "TL"].contains(Locale(identifier: String(tag)).regionCode ?? "")
    return pluralizationLanguageHash(usesEuropeanPortuguese ? "pt-pt" : language)
}
