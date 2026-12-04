import json
import re


currency_format = "packages/CurrencyFormat/Sources/CurrencyFormat/CurrencyFormat.swift"
currency_constants = "packages/TelegramUtils/Sources/TelegramUtils/CurrencyConstants.swift"
currency_formatting = "packages/TelegramUtils/Sources/TelegramUtils/CurrencyFormatting.swift"
currency_catalog = "Resources/data/currencies.json"
extra_paths = [currency_format, currency_constants, currency_formatting, currency_catalog]


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    formatter = (repo / currency_format).read_text().removeprefix("import Foundation\n")
    constants = (repo / currency_constants).read_text()
    formatting = (repo / currency_formatting).read_text()
    legacy_catalog = 'guard let filePath = Bundle.main.path(forResource: "currencies", ofType: "json") else {\n        return [:]\n    }'
    if legacy_catalog not in formatter:
        raise ValueError("CurrencyFormat catalog lookup changed")
    formatter = formatter.replace(legacy_catalog, "let filePath = " + json.dumps(str(repo / currency_catalog), ensure_ascii=False))
    ton = re.search(r"^public let TON\b.*$", constants, re.MULTILINE)[0]
    trimming = re.search(r"^    var prettyCurrencyNumberUsd: String \{\n.*?^    \}", formatting, re.MULTILINE | re.DOTALL)[0]
    binding = re.sub(r"^import (CurrencyFormat|LoomCore|TelegramUtils)\n", "", library, flags=re.MULTILINE)
    install = 'AddTonBalanceLoomLibrary.install(libraries)' if '"tonFunding.amount"' in binding else ''
    destination.mkdir(exist_ok=True)
    path = destination / "AddTonBalancePresenter.swift"
    path.write_text(f'''import Foundation
import LoomCore
import LoomTelegram

{ton}

{formatter}

extension String {{
{trimming}
}}

{binding}

public func tonFundingFixture() -> LoomLibraries {{
    let libraries = LoomLibraries.standard.merged(with: LoomLibraries([LoomTelegramLibraries.tonFunding]))
    {install}
    return libraries
}}
''')
    return [path]
