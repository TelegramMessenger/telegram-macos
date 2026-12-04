import re


native = "packages/LoomNative/Sources/LoomNative/"
extra_paths = [native + path for path in (
    "Presentation/Markdown.swift", "Support/AppKitExtensions.swift", "Graphics/TGColor.swift",
)]


def section(text, start, *ends):
    begin = text.index(start)
    return text[begin:min(text.index(end, begin) for end in ends if end in text[begin:])]


def fixture_sources(repo, source, files, destination):
    library, data, ownership = [(source / file).read_text() for file in files]
    markdown, appkit, colors = [(repo / path).read_text() for path in extra_paths]
    model = section(data, "public struct ModalAlertData:", "public struct ModalAlertResult:", "private func makeModalAlertController(")
    avatar_source = section(ownership, "final class OwnershipTransferLoomLibrary:", "    func handles(", "    func loadImage(")
    session = section(library, "    final class Session", "        var onUpdate:", "        weak var loomView:", "        private var rowCache:")
    properties = section(library, "        var currentPresentation:", "        deinit {", "        func finish()")
    slots = section(library, "enum ModalAlertLoomLibrary", "    struct Screen", "    final class Session")
    field_ids = [line for line in library.splitlines() if line.startswith("    static let ")]
    rows = section(library, "        func rowKey(", "        func parseSlot(", "        func invalidateRow(")
    record = section(library, "        func makeRecord()", "    static func make(", "    static func deliverResult(")
    methods = re.finditer(r"^    (?:private )?static func (\w+)\(.*?^    }$", library, re.MULTILINE | re.DOTALL)
    helpers = [method.group() for method in methods if method[1] not in {"make", "deliverResult", "minimumSize"}]
    destination.mkdir(exist_ok=True)
    path = destination / files[0]
    path.write_text("".join([
        "import AppKit\nimport Localization\nimport LoomCore\nimport LoomUI\n",
        model, avatar_source.replace(": LoomImageSource {", " {"), "}\n",
        slots, "\n".join(field_ids), "\n",
        session.replace("lazy var supportsField: Bool = ModalAlertLoomLibrary.supportsField", "var supportsField = true"),
        properties.replace("            self.onDeinit = onDeinit\n", ""),
        rows, record, "\n".join(helpers), "\n}\n",
        markdown.replace("import ColorPalette", ""),
        "\nextension NSMutableAttributedString {\n",
        section(appkit, "    func detectBoldColorInString(", "    func removeWhitespaceFromQuoteAttribute(", "\n}\n"),
        "}\nextension NSAttributedString {\n",
        section(appkit, "    static func initialize(string:", "    convenience init(", "\n}\n"),
        "}\nextension NSColor {\n",
        section(colors, "    var argb: UInt32", "    var rgb:", "\n}\n"),
        "}\n",
    ]).replace("public ", ""))
    return [path, source / "Strings+AlertsUI.swift"]
