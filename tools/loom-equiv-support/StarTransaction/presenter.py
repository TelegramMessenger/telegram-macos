native = "packages/LoomNative/Sources/LoomNative/"
stars = "packages/StarsUI/Sources/StarsUI/"
extra_paths = [native + "Presentation/Markdown.swift", native + "Support/AppKitExtensions.swift",
               native + "Support/NativeAccessibility.swift", stars + "StarTransactionTypes.swift",
               stars + "StarTransactionRightParagraph.swift", stars + "StarGiftNftHelpers.swift"]


def fixture_sources(repo, source, files, destination):
    def section(text, start, *ends):
        begin = text.index(start)
        stops = [text.index(end, begin + len(start)) for end in ends if end in text[begin + len(start):]]
        return text[begin:min(stops)] if stops else text[begin:]

    def write(name, text):
        path = destination / name
        path.write_text(text)
        return path

    destination.mkdir(exist_ok=True)
    code = (source / files[0]).read_text()
    row = section(code, "    private struct TableRowModel", "    private final class Session")
    snapshot = section(code, "        func snapshotValue()", "    private final class StarTransactionImages")
    snapshot = snapshot[:snapshot.rindex("    }")]
    quote = section(code, "        func convertQuote()", "        func openLink(", "        func previewMedia(")
    deletion = ""
    initialize = ""
    if "private static func canDeleteGift(" in code:
        deletion = section(code, "        private static func canDeleteGift(", "        func snapshotValue()", "        private static func peerValue(")
        initialize = "state.canDeleteGift = Self.canDeleteGift(context: context, transaction: state.transaction, purpose: state.purpose, reference: reference)"
    bindings = section(code, '        libraries.implementSource("starTransaction.details")', '        libraries.implementAction("starTransaction.copy")',
                       '        libraries.implementAction("starTransaction.openLink")')
    fixture = """
    func fixtureLibraries() -> LoomLibraries {
        INITIALIZE
        let session = self
        let libraries = LoomTelegramLibraries.registry()
BINDINGS
        return libraries
    }
    func start(update: (Value) -> Void) -> () -> Void {
        update(snapshotValue())
        return {}
    }
""".replace("        INITIALIZE", "        " + initialize if initialize else "").replace("BINDINGS", bindings)
    extensions = (repo / extra_paths[1]).read_text()
    formatters = section(extensions, "public extension Int32 {\n    var decemial", "public extension Int64 {", "public extension BinaryInteger {")
    formatters += section(extensions, "public extension Formatter {\n    static let withSeparator", "public extension String {", "public extension Double {")
    bold = section(extensions, "public extension NSMutableAttributedString {\n\n    func detectBoldColorInString",
                   "    func removeWhitespaceFromQuoteAttribute", "\n}\n") + "\n}\n"
    rarity = section((repo / extra_paths[5]).read_text(), "extension StarGift.UniqueGift.Attribute.Rarity {", "\n}\n") + "\n}\n"
    accessibility = section((repo / extra_paths[2]).read_text(), "    public static let spokenTextAttribute",
                            "    public static func isVisuallyHidden", "    public static func parent(")
    paragraph = (repo / extra_paths[4]).read_text()
    shape = section(paragraph, "struct StarTransactionRightParagraph", "    private static func drawBlock(")
    shape += "    private static func drawBlock(_ frame: CGRect, data: TextViewBlockQuoteData, in context: CGContext) {}\n}\n"
    shape += section(paragraph, "final class StarTransactionRightTextStore")
    imports = "import AppKit\nimport LoomCore\nimport LoomTelegram\nimport LoomUI\nimport Strings\n"
    return [
        write(files[0], imports + row + "\nextension Session {\n" + fixture + deletion + quote + snapshot + "\n}\n"),
        write("NativeText.swift", (repo / extra_paths[0]).read_text().replace("import ColorPalette", "import Strings") +
              "\n" + bold + formatters + "\nenum TGUIKitAccessibility {\n" + accessibility + "\n}\n"),
        write("Purpose.swift", (repo / extra_paths[3]).read_text().replace("import TelegramCore", "").replace("import TelegramContext", "").replace("public ", "")),
        write("RightParagraph.swift", imports + shape + "\n" + rarity),
        source / "Strings+StarsUI.swift",
    ]
