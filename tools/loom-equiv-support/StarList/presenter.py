import json
import re


extra_paths = [
    "packages/StarsUI/Sources/StarsUI/Star_ListScreenTypes.swift",
    "packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift",
    "packages/StarsUI/Sources/StarsUI/StarTransactionRowPresentation.swift",
    "packages/TelegramUtils/Sources/TelegramUtils/CurrencyFormatting.swift",
    "packages/CurrencyFormat/Sources/CurrencyFormat/CurrencyFormat.swift",
    "packages/CurrencyFormat/Sources/CurrencyFormat/TonAmountFormat.swift",
    "packages/StarsUI/Sources/StarsUI/FragmentGiftPrice.swift",
    "Resources/data/currencies.json",
]


def fixture_sources(repo, source, files, destination):
    code = (source / files[0]).read_text()
    types, formatter, transaction, currency, amounts, ton, fragment = [
        (repo / name).read_text() for name in extra_paths[:-1]
    ]

    def section(text, start, *ends):
        begin = text.index(start)
        end = min(text.index(marker, begin) for marker in ends if marker in text[begin:])
        return text[begin:end]

    balance = section(code, "    private struct OverviewBalance:", "    private struct Option:", "    private struct State:")
    shapes = code.index("    private static let ", code.index("    private struct State:"))
    presenter = section(code[shapes:], "    private static let ", "    private final class Session", "    final class Session")
    presenter = re.sub(r"^.*(?:let account = context.account|let reference = StarsTransactionReference|var mediaToRegister:|_ = fetchedMediaResource).*\n", "", presenter, flags=re.M)
    presenter = re.sub(r" +mediaToRegister\[mediaKey\] = LoomMediaImages.Item\(\n.*?\n +\)\n", "", presenter, flags=re.S)
    presenter = re.sub(r" +if let image = media as\? TelegramMediaImage \{.*?\n                \}\n", "", presenter, flags=re.S)
    presenter = re.sub(r"        if !mediaToRegister.isEmpty \{.*?\n        \}\n", "", presenter, flags=re.S)
    presenter = presenter.replace("let media = transaction.native.media.first, let messageId = transaction.native.paidMessageId",
                                  "!transaction.native.media.isEmpty, transaction.native.paidMessageId != nil")
    catalog = json.dumps(str(repo / extra_paths[-1]), ensure_ascii=False)
    parts = ["import Foundation\nimport LoomCore\n"]
    if ".decemial" in presenter:
        parts.append(section(formatter, "public extension Int32 {\n    var decemial:", "public extension Int64 {", "public extension Formatter {"))
    if "native.outgoingTon" in presenter:
        status = section(transaction, "extension StarsContext.State.Transaction {", "public struct StarTransactionRowPresentation")
        parts.append(status.replace("extension StarsContext.State.Transaction", "extension NativeTransaction"))
    if "fragmentGiftDisplayPrice(" in presenter:
        parts.append(section(fragment, "public func fragmentGiftDisplayPrice", "func fragmentGiftShortPrice", "func fragmentGiftPriceNanotons"))
    parts += [
        section(formatter, "public extension Formatter {\n    static let withSeparator", "public extension String {"),
        amounts.replace('Bundle.main.path(forResource: "currencies", ofType: "json")', f"Optional({catalog})"),
        section(ton, "public var walletDecimalSeparator", "public func walletGramsUnitText", "public func formatGramsText"),
        section(currency, "public extension String {", "public extension CurrencyAmount.Currency {"),
        section(types, "public enum Star_TransactionType:", "public struct Star_Transaction:"),
        section(types, "public enum Star_ListScreenSource:", "    public var spendPurposePeerId") + "}\n",
        "enum StarListPresenter {\n", balance, presenter, "}\n",
    ]
    destination.mkdir(exist_ok=True)
    path = destination / files[0]
    path.write_text("".join(parts).replace("public ", "").replace("private struct OverviewBalance", "struct OverviewBalance")
                    .replace("private static func buildDataValue", "static func buildDataValue"))
    return [path, source / "Strings+StarsUI.swift"]
