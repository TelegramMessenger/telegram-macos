from pathlib import Path
import re
import runpy

wallet = runpy.run_path(str(Path(__file__).resolve().parents[1] / "WalletUI/wallet_fixture.py"))
folder = "packages/WalletUI/Sources/WalletUI/"
stars = "packages/StarsUI/Sources/StarsUI/"
extra_paths = wallet["CURRENCY_FILES"] + [stars + "StarGiftNftHelpers.swift", stars + "Strings+StarsUI.swift"] + [
    folder + name for name in ("WalletCollectibleActionLayout.swift", "WalletCollectibleRowItem.swift", "WalletGiftProfileVisibility.swift")
]


def declaration(source, marker):
    match = re.search(r"^( *)" + re.escape(marker), source, re.MULTILINE)
    if match is None:
        return ""
    closing = "\n" + match[1] + "}"
    end = source.index(closing, match.end()) + len(closing)
    return source[match.start():end]


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    library = (source / "WalletCollectibleDetailsLoomLibrary.swift").read_text()
    hero = (source / "WalletCollectibleHeroRowItem.swift").read_text()
    details = (source / "WalletDetailsLoomLibrary.swift").read_text()
    fmt = (source / "WalletFormat.swift").read_text()
    title = (source / "WalletCollectibleRowItem.swift").read_text()
    rarity = declaration((repo / stars / "StarGiftNftHelpers.swift").read_text(), "extension StarGift.UniqueGift.Attribute.Rarity {")
    rarity_strings = (repo / stars / "Strings+StarsUI.swift").read_text().splitlines()
    native_layout = "static func implementLayout(" in library
    members = ("    static func implementLayout(", "    private static func titleSpans(", "    private static func addressSpans(",
               "    private struct TableRowInput", "    private static func measuredTable(", "    static func record(")
    start = min(library.index(marker) for marker in members if marker in library)
    valuation = re.search(r"current\.giftValue = (.*formatCurrencyAmount\(amount, currency: currency\).*)", library)
    record_width = "contentWidth: width, " if "contentWidth:" in declaration(library, "static func record(").splitlines()[0] else ""
    hero = hero.replace(declaration(hero, "func walletCollectiblesPageToRequest("), "")
    output = destination / "WalletCollectiblePresenter.swift"
    swift = "\n".join([
        "import AppKit\nimport LoomCore\nimport LoomUI\nimport LoomTelegram", wallet["currency_source"](repo),
        "typealias LoomHostText = FixtureRegistry",
        "private enum RarityStrings {", *(line for line in rarity_strings if "static var uniqueRarity" in line), "}",
        rarity.replace("public var", "var").replace("L.gift.", "RarityStrings."),
        "func fixtureGiftValue(_ amount: String, currency: String = \"USD\") -> String {",
        valuation[1] if valuation else "amount", "}",
        declaration(library, "struct WalletCollectibleDetailsState:"),
        "extension FixtureSession {", declaration(library, "func refreshCardActions("), "}",
        declaration(library, "private func walletCollectibleHexColor("),
        "enum WalletDetailsLoomLibrary {", declaration(details, "static func measure("), declaration(details, "static func shape("), "}",
        declaration(fmt, "public func walletAddressGroups("), declaration(fmt, "public func walletAddressGrid("),
        declaration(title, "func walletCollectibleNameAttributedString("),
        "\n".join(line for line in hero.splitlines() if not line.startswith("import ")),
        (source / "WalletCollectibleActionLayout.swift").read_text().replace("import TGUIKit", ""),
        "enum WalletCollectibleDetailsLoomLibrary {", library[start:],
        "func collectibleFixtureRecord(_ state: WalletCollectibleDetailsState, artwork: WalletCollectibleArtwork, environment: WalletUIEnvironment, registry: FixtureRegistry, width: CGFloat, scale: CGFloat) -> Value {",
        "WalletCollectibleDetailsLoomLibrary.record(state, artwork: artwork, environment: environment, textRegistry: registry, " + record_width + "scale: scale)", "}",
        "func installCollectibleLayout(_ libraries: LoomLibraries, registry: FixtureRegistry) {",
        "WalletCollectibleDetailsLoomLibrary.implementLayout(libraries, textRegistry: registry)" if native_layout else "",
        "}",
    ])
    output.write_text(swift.replace("@available(macOS 10.15, *)", ""))
    return [output, source / "WalletDetailsTableRowItem.swift", source / "WalletGiftProfileVisibility.swift", source / "Strings+WalletUI.swift"]
