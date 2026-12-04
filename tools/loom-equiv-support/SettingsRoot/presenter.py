import json
import re


extra_paths = [
    "packages/CurrencyFormat/Sources/CurrencyFormat/TonAmountFormat.swift",
    "packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift",
    "packages/CurrencyFormat/Sources/CurrencyFormat/CurrencyFormat.swift",
    "packages/TelegramUtils/Sources/TelegramUtils/CurrencyFormatting.swift",
    "packages/TelegramUtils/Sources/TelegramUtils/CurrencyConstants.swift",
    "packages/AddTonBalanceUI/Sources/AddTonBalanceUI/AddTonBalanceLoomLibrary.swift",
    "Resources/data/currencies.json",
]


def declaration(text, signature):
    match = re.search(r"^( *)(?:private |public |static )*" + re.escape(signature), text, re.M)
    if not match:
        return ""
    end = text.index("\n" + match[1] + "}", match.end()) + len(match[1]) + 2
    return text[match.start():end] + "\n"


def fixture_sources(repo, source, files, destination):
    directory = destination / "SettingsRoot"
    directory.mkdir(parents=True, exist_ok=True)
    library, data = [(source / file).read_text() for file in files]
    currency, numbers, formatter, strings, constants, funding = [(repo / path).read_text() for path in extra_paths[:-1]]
    code = "import AppKit\nimport Foundation\nimport Localization\nimport LoomCore\n"
    code += declaration(data, "struct SettingsRootSource {")
    proxy_type = re.search(r"    var proxyStatus: (.+)", data)[1]
    proxy_inputs = "(_ proxySettings: (ProxySettings, ConnectionStatus)) -> " + proxy_type
    source_body = data[data.index("private func settingsRootSource<"):]
    if "    var proxyStatus:" in source_body:
        start = source_body.index("    var proxyStatus:")
        end = re.search(r"^    (?:var updateText:|let showsPremium |return SettingsRootSource\()", source_body[start:], re.M).start()
        code += "func fixtureProxyStatus" + proxy_inputs + " {\n" + source_body[start:start + end] + "    return proxyStatus\n}\n"
    else:
        code += declaration(data, "func settingsRootProxyStatus(").replace("private func settingsRootProxyStatus", "func fixtureProxyStatus")
    code += "\nextension Int {\n"
    code += declaration(numbers, "func prettyFormatter(_ n: Int,")
    code += declaration(numbers.partition("func prettyFormatter(_ n: Int,")[2], "var prettyNumber:String")
    code += "}\n"
    for signature in ["var walletDecimalSeparator:", "var walletGroupingSeparator:", "func walletFormattedNumber(", "func formatTonAmountText("]:
        code += declaration(currency, signature)
    code += declaration(library, "func settingsRootWalletBalanceText(")
    catalog = json.dumps(str(repo / extra_paths[-1]))
    loader = declaration(formatter, "func loadCurrencyFormatterEntries(")
    code += declaration(formatter, "final class CurrencyFormatterEntry")
    code += loader.replace('Bundle.main.path(forResource: "currencies", ofType: "json")', f'Optional({catalog})')
    code += "private let currencyFormatterEntries = loadCurrencyFormatterEntries()\n"
    code += declaration(formatter, "func formatCurrencyAmount(")
    code += "\nextension String {\n" + declaration(strings, "var prettyCurrencyNumberUsd:") + "}\n"
    code += "extension StarsAmount {\n" + declaration(strings, "func string(_ currency:") + "}\n"
    code += next(line for line in constants.splitlines() if line.startswith("public let TON:")) + "\n"
    code += declaration(funding, "enum AddTonBalanceLoomLibrary")
    code += "extension FixturePresenter {\n"
    for name in ["select(_ ", "select(openedController ", "sectionId(forScreen ", "makeRecord(", "headerRecord(", "storyRecord(", "statusName("]:
        code += declaration(library, "func " + name).replace("private func makeRecord", "func makeRecord")
    code += "}\n"
    path = directory / "SettingsRootPresenter.swift"
    path.write_text(code)
    return [path, source / "Strings+SettingsUI.swift"]
