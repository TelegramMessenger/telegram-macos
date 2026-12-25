import SwiftSignalKit
import TelegramContext
import TelegramCore

public let currentCountries = Atomic(value: CountriesConfiguration(countries: []))

public func updateCountries(engine: TelegramEngine, accountManager: AccountManager<TelegramAccountManagerTypes>) -> Disposable {
    engine.localization.getCountriesList(accountManager: accountManager, langCode: nil).start(next: { _ = currentCountries.swap(CountriesConfiguration(countries: $0)) })
}

public func formatPhoneNumber(context _: any AccountContextProtocol, number: String) -> String {
    formatPhoneNumber(countries: currentCountries.with { $0 }, number: number)
}

func formatPhoneNumber(countries configuration: CountriesConfiguration, number: String) -> String {
    if let pattern = lookupPatternByNumber(number, configuration: configuration) {
        return "+\(formatPhoneNumberToMask(number, mask: pattern))"
    } else {
        return formatPhoneNumber(number)
    }
}
