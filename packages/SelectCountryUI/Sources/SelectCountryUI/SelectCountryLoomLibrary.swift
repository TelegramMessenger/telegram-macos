import Cocoa
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import PhoneNumberUtils
import InputDataUI
import LoomCore

public enum SelectCountryLoomLibrary {
    public static func install(_ libraries: LoomLibraries) {
        libraries.implementSource("countryPicker.countries") { _, call, update in
            guard let view = call.origin as? NSView,
                  let context = LoomScreenController.owner(of: view)?.account as? any AccountContextProtocol else { return {} }
            let countries = appearanceSignal |> mapToSignal { appearance in
                context.engine.localization.getCountriesList(accountManager: context.sharedContext.accountManager, langCode: appearance.language.baseLanguageCode)
            }
            let disposable = (countries |> deliverOnMainQueue).start(next: { countries in
                update(.list(countries.map(record)))
            })
            return { disposable.dispose() }
        }
    }

    private static let countryShape = LoomShape.builder(["countryCodes", "flag", "hidden", "id", "localizedName", "name"])
    private static let codeShape = LoomShape.builder(["code", "patterns", "prefixes"])

    static func record(_ country: Country) -> Value {
        countryShape.make(
            .list(country.countryCodes.map { code in
                codeShape.make(.string(code.code), .list(code.patterns.map(Value.string)), .list(code.prefixes.map(Value.string)))
            }),
            .string(country.hidden ? "" : emojiFlagForISOCountryCode(country.id)),
            .bool(country.hidden),
            .string(country.id),
            country.localizedName.map(Value.string) ?? .null,
            .string(country.name)
        )
    }
}
