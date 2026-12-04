import re


extra_paths = ["packages/LoomNative/Sources/LoomNative/Presentation/Markdown.swift",
               "packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift",
               "packages/TelegramUtils/Sources/TelegramUtils/AppConstants.swift",
               "packages/TelegramUtils/Sources/TelegramUtils/TimeFormatting.swift",
               "packages/TelegramUtils/Sources/TelegramUtils/Strings+TelegramUtils.swift"]


def section(code, start, *ends):
    begin = code.index(start)
    return code[begin:min((code.index(end, begin) for end in ends if end in code[begin:]), default=len(code))]


def fixture_sources(repo, source, files, destination):
    code = (source / files[0]).read_text()
    extensions = (repo / extra_paths[1]).read_text()
    bold = section(extensions, "public extension NSAttributedString {\n    func detectBold(with",
                   "    func removeWhitespaceFromQuoteAttribute").replace("string.nsstring", "(string as NSString)") + "}\n"
    pretty = section(extensions[extensions.index("var prettyNumber:String"):], "public extension Int {", "    var separatedNumber:") + "}\n"
    number = section(extensions, "public extension Formatter {\n    static let withSeparator", "public extension String {")
    clown = next(line for line in (repo / extra_paths[2]).read_text().splitlines() if line.startswith("public let clown:"))
    timer = section((repo / extra_paths[3]).read_text(), "public enum TimeIntervalUnit").replace("L.timer.", "IntervalLabels.")
    labels = section((repo / extra_paths[4]).read_text(), "    enum timer {", "\n    }") + "\n}\n"
    formatting_starts = ("    private static let upgradeMarker", "    private static func makeUpgradeInfoSpans(",
                         "    private static func makeAuctionDroppedSpans(", "    private static func makeBalanceSpans(",
                         "    private static func spans(", "    fileprivate static func hex(")
    formatting_start = min((marker for marker in formatting_starts if marker in code), key=code.index)
    formatting = section(code, formatting_start, "    fileprivate static func parseHex(", "\n}\n")
    builder = section(code, "    private static func buildStateRecord(", "    static func filterMessage(",
                      "    static func appendEmoji(", "    private static func inputAttributes(")
    builder = builder.replace("Int(Date().timeIntervalSince1970)", "100").replace("NSWorkspace.shared", "FixtureWorkspace.shared")
    pure_functions = ("filterMessage", "appendEmoji", "isEmojiFileId", "upgradeInfoSpans", "auctionDroppedSpans",
                      "balanceSpans", "formatTimer", "captions")
    bindings = "".join(re.findall(r'^        libraries\.implement\("giftPreview\.(?:' + "|".join(pure_functions)
                                  + r')"\).*?^        }\n', code, re.MULTILINE | re.DOTALL))
    inputs = "".join(re.findall(r"^    static func (?:filterMessage|appendEmoji)\(.*?^    }\n",
                                code, re.MULTILINE | re.DOTALL))
    call = section(code, "                update(buildStateRecord(", "\n            }")
    captions = section(code, "private final class GiftPreviewText").replace("LoomHostText(", "FixtureTextRegistry(")
    fixture = "import AppKit\nimport Localization\nimport LoomCore\nimport LoomTelegram\nimport LoomUI\n"
    fixture += pretty + number + bold + clown + "\n" + timer + labels.replace("enum timer", "enum IntervalLabels")
    initial = re.search(r"^            initialState: (\[.*\]),$", code, re.MULTILINE).group(1)
    fixture += """
enum GiftPreview {
    static func initialState(_ context: PreviewInput) -> [String: Value] {
        let peer = context.peer
        return INITIAL_STATE
    }

    static func fixture(_ input: PreviewInput) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        theme.appearance.isDark = input.dark
        System.liquidGlass = input.glass
        FixtureWorkspace.shared.accessibilityDisplayShouldReduceMotion = input.reducedMotion
        let context = input
        let option = input.option
        let peer = input.peer
        let myPeer = input.myPeer
        let disallowedGifts = input.disallowed
        let starsState = input.balance.map { StarsContext.State(balance: $0) }
        let sendMessagePaid = input.fee
        let authorPeer = input.author
        let auctionState = input.auction.map { GiftAuctionContext.State(auctionState: $0) }
        let rev = input.revision
        let session = FixtureSession()
        libraries.implementSource("giftPreview.state") { _, _, update in
""" + call + """
            return {}
        }
""" + bindings + "        return libraries\n    }\n" + builder + inputs + formatting + "}\n"
    destination.mkdir(exist_ok=True)
    result = destination / files[0]
    result.write_text(fixture.replace("INITIAL_STATE", initial) + captions.replace("private final class GiftPreviewText", "final class GiftPreviewText"))
    markdown = destination / "PreviewMarkdown.swift"
    markdown.write_text((repo / extra_paths[0]).read_text().replace("import ColorPalette", ""))
    return [result, markdown, source / "Strings+StarsUI.swift"]
