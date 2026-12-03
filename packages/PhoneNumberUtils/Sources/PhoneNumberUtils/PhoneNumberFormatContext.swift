import Cocoa
import SwiftSignalKit
import TelegramCore
import TelegramContext

public extension AppAction where Input == Void, Output == Atomic<CountriesConfiguration> {
    static var phoneNumberCurrentCountriesConfiguration: Self { .init("phoneNumberUtils.currentCountriesConfiguration") }
}

public func formatPhoneNumber(context: any AccountContextProtocol, number: String) -> String {
    let configuration = (AppActions.perform(.phoneNumberCurrentCountriesConfiguration, context) ?? Atomic(value: CountriesConfiguration(countries: []))).with { $0 }
    if let pattern = lookupPatternByNumber(number, configuration: configuration) {
        return "+\(formatPhoneNumberToMask(number, mask: pattern))"
    } else {
        return formatPhoneNumber(number)
    }
}
