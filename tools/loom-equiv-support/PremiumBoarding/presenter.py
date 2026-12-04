import json
import re


premium_value = "packages/InAppSettings/Sources/InAppSettings/PremiumValue.swift"
native = "packages/LoomNative/Sources/LoomNative"
appkit_extensions = native + "/Support/AppKitExtensions.swift"
accessibility = native + "/Support/NativeAccessibility.swift"
markdown = native + "/Presentation/Markdown.swift"
utils = "packages/TelegramUtils/Sources/TelegramUtils"
time_format = utils + "/TimeFormatting.swift"
timer_strings = utils + "/Strings+TelegramUtils.swift"
currency = "packages/CurrencyFormat/Sources/CurrencyFormat/CurrencyFormat.swift"
currency_catalog = "Resources/data/currencies.json"
extra_paths = [currency_catalog, premium_value, appkit_extensions, accessibility, markdown, time_format, timer_strings, currency]


def section(text, start, *ends):
    begin = text.index(start)
    return text[begin:min(text.index(end, begin) for end in ends if end in text[begin:])]


def swift_body(text):
    return re.sub(r"^import \w+\n", "", text, flags=re.M).replace("public ", "")


def fixture_sources(repo, source, files, destination):
    library, values, period = [(source / file).read_text() for file in files]
    extensions = (repo / appkit_extensions).read_text()
    presenter = "import AppKit\nimport Localization\nimport LoomCore\nimport LoomTelegram\nimport Strings\n"
    presenter += section(values, "extension PremiumValue {", "    public func gradient(") + "}\n"
    presenter += "extension String {\n" + section(extensions, "    static func prettySized(with size:Int,", "    var trimmed:") + "}\n"
    presenter += section(extensions, "public extension Sequence where Iterator.Element: Hashable", "public extension Sequence where Iterator.Element: Equatable")
    presenter += swift_body((repo / markdown).read_text())
    presenter += "enum TGUIKitAccessibility {\n" + section((repo / accessibility).read_text(), "    public static let spokenTextAttribute", "    public static func isVisuallyHidden(") + "}\n"
    presenter += section((repo / time_format).read_text(), "public enum TimeIntervalUnit:", "public func timerText(").replace("L.timer.", "TimerStrings.")
    timers = (repo / timer_strings).read_text()
    presenter += section(timers, "    enum timer {", "\n    }").replace("enum timer", "enum TimerStrings") + "\n    }\n"
    if "import IdentifiedEquatable" in period:
        presenter += "import IdentifiedEquatable\n"
    presenter += swift_body(period)
    properties = library.split("    private var isPremium:", 1)[0].split("    private let presented: AnalyticsPresentation?\n", 1)[1]
    initialize = section(library, "        self.newPerks = FastSettings.premiumPerks", "\n    }").split("\n", 1)[1]
    presenter += "final class BoardingModel: BoardingInputs {\n" + properties
    presenter += "    init(context: BoardingContext, source: Source) {\n"
    presenter += initialize + "\n        super.init(context: context)\n    }\n"
    members = {"periods", "push", "sourceKind", "slug", "activateForFree", "giftRecord", "record", "pageRecord",
               "linkedPeerTitle", "header", "spans", "weight", "hex", "openFeature", "stackBack", "copyLink"}
    session = library.split("final class PremiumBoardingSession {", 1)[1].split("\n}", 1)[0]
    for match in re.finditer(r"^    (?:(?:private|static) )*(?:func|var) (\w+)\b[^\n]*\{\n.*?^    \}", session, re.M | re.S):
        if match[1] in members:
            presenter += match[0] + "\n"
    presenter += "    func start(_ update: @escaping (Value) -> Void) { publish = update; push() }\n"
    presenter += "    func library() -> LoomLibraries {\n        let session = self\n"
    presenter += section(library, "        let libraries = LoomLibraries(", '        libraries.implementAction("premiumBoarding.appeared")')
    presenter += section(library, '        libraries.implementAction("premiumBoarding.openFeature")', '        libraries.implementAction("premiumBoarding.accept")')
    presenter += section(library, '        libraries.implementAction("premiumBoarding.copyLink")', '        libraries.implementAction("premiumBoarding.link")')
    presenter += "        return libraries\n    }\n}\n"
    destination.mkdir(exist_ok=True)
    path = destination / "BoardingPresenter.swift"
    path.write_text(presenter)
    formatter = destination / "CurrencyFormat.swift"
    formatter.write_text((repo / currency).read_text().replace(
        'Bundle.main.path(forResource: "currencies", ofType: "json")',
        f"Optional({json.dumps(str(repo / currency_catalog))})",
    ))
    return [path, repo / premium_value, formatter, source / "Strings+PremiumUI.swift"]
