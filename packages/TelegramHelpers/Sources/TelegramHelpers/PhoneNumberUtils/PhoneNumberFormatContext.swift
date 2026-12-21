import SwiftSignalKit
import TelegramContext

public extension AppAction where Input == Void, Output == Atomic<CountriesConfiguration> {
    static var phoneNumberCurrentCountriesConfiguration: Self { .init("phoneNumberUtils.currentCountriesConfiguration") }
}

public func formatPhoneNumber(context: any AccountContextProtocol, number: String) -> String {
    let configuration = (AppActions.perform(.phoneNumberCurrentCountriesConfiguration, context) ?? Atomic(value: CountriesConfiguration(countries: []))).with { $0 }
    return formatPhoneNumber(countries: configuration, number: number)
}

func formatPhoneNumber(countries configuration: CountriesConfiguration, number: String) -> String {
    if let pattern = lookupPatternByNumber(number, configuration: configuration) {
        return "+\(formatPhoneNumberToMask(number, mask: pattern))"
    } else {
        return formatPhoneNumber(number)
    }
}
