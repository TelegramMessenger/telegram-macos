import re


extra_paths = [
    "packages/WalletUI/Sources/WalletUI/WalletFormat.swift",
    "packages/CurrencyFormat/Sources/CurrencyFormat/TonAmountFormat.swift",
    "packages/CurrencyFormat/Sources/CurrencyFormat/Strings+CurrencyFormat.swift",
]


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    wallet_format, currency, strings = [repo / path for path in extra_paths]

    def functions(text, names):
        pattern = r"^(?:(?:public|private) )?((?:func|var) (?:%s)[(:].*?^})" % "|".join(names)
        return "\n".join(re.findall(pattern, text, re.M | re.S)) + "\n"

    formatters = functions(currency.read_text(), ["walletDecimalSeparator", "walletGroupingSeparator",
                          "walletFormattedNumber", "formatTonAmountText", "walletGramsUnitText", "formatGramsText"])
    helpers = functions(wallet_format.read_text(), ["walletUniquePreviousWallets", "walletAddressGroups",
                                                   "walletPreviousWalletAddressText"])
    records = functions(library, ["walletPreviousWalletRecord", "walletPreviousWalletRecords", "walletSettingsRecord"])
    records = records.replace("Calendar.current", "fixtureCalendar.calendar").replace("DateFormatter()", "fixtureDateFormatter()")
    records = records.replace("calendar.isDateInToday(date)", "calendar.isDate(date, inSameDayAs: fixtureCalendar.today)")
    records = records.replace("calendar.isDateInYesterday(date)", "calendar.isDate(date, inSameDayAs: fixtureCalendar.yesterday)")
    records = records.replace("Date()", "fixtureCalendar.today").replace("appAppearance.locale", "environment.loomLocale")
    assignment = re.search(r"self\.previousWallets = (.+)", library).group(1)

    fixture = """
public func walletSettingsFixture(_ phase: WalletContext.Phase, _ wallets: [WalletContext.PreviousWallet],
                                  environment: LoomEnvironment) -> LoomLibraries {
    let fixtureCalendar = FixtureCalendar(environment.loomTimeZone)
    func fixtureDateFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.timeZone = environment.loomTimeZone
        return formatter
    }
"""
    fixture += formatters.replace("Locale.current", "environment.loomLocale") + helpers + records
    fixture += """
    let previousWallets = ASSIGNMENT
    let libraries = LoomTelegramLibraries.registry()
    libraries.implementSource("wallet.settings") { _, _, update in
        update(walletSettingsRecord(.init(phase: phase), previousWallets: previousWallets))
        return {}
    }
    return libraries
}
""".replace("ASSIGNMENT", assignment)
    destination.mkdir(exist_ok=True)
    path = destination / files[0]
    path.write_text("import Foundation\nimport LoomCore\nimport LoomTelegram\n" + fixture)
    return [path, strings]
