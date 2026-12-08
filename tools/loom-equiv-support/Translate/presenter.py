extra_paths = [
    "packages/Translate/Sources/Translate/Translate.swift",
    "packages/AlertsUI/Sources/AlertsUI/PeerHistoryAlerts.swift",
    "packages/AlertsUI/Sources/AlertsUI/Strings+AlertsUI.swift",
    "packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift",
]


def between(source, start, end):
    return source[source.index(start):source.index(end, source.index(start))]


def fixture_sources(repo, source, files, destination):
    directory = source
    destination.mkdir(exist_ok=True)
    source = (directory / "TranslateLoomLibrary.swift").read_text()
    languages = (repo / "packages/Translate/Sources/Translate/Translate.swift").read_text()
    alerts = repo / "packages/AlertsUI/Sources/AlertsUI"
    extensions = (repo / "packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift").read_text()
    parts = ["import AppKit", "import Localization", "import LoomCore", "import LoomUI"]
    parts.append(between(languages, "public struct Translate", "    public static var supportedTranslationLanguages") + "}")
    parts.append(between(source, "enum TranslateTabMode", "    func translatedAttr(") + "}")
    parts.append(between(source, "private let lastInputTranslateToLangKey", "private func makeTranslateStyleItem("))
    parts.append(between(source, "func translateConfigStyles(", "func translateBlocks("))
    parts.append("extension NSAttributedString {")
    parts.append(between(extensions, "    var trimNewLinesToSpace:", "    static let previewCharactersPerLine:") + "}")
    parts.append(between(source, "private final class TranslateStandaloneOriginalText", "enum TranslateLoomLibrary")
                 .removeprefix("private "))
    parts.append((alerts / "Strings+AlertsUI.swift").read_text().replace("enum L {", "enum AlertStrings {"))
    parts.append(between((alerts / "PeerHistoryAlerts.swift").read_text(), "public func protectedCopyText(", "public func showProtectedCopyAlert(")
                 .replace("public func", "func").replace("L.copyRestricted.", "AlertStrings.copyRestricted."))
    parts.append("enum TranslateLoomLibrary {")
    parts.append(between(source, "    static func languageMenu(", "    private static func richKey("))
    parts.append("    class Session: FixtureSession {")
    current = between(source, "        private func currentRecord()", "        private func fromFitsCollapsed(")
    parts.append(current.replace("private func", "func"))
    restriction = between(source, "                    if !isProtected {", "\n                }\n")
    parts.append("static func restriction(_ peer: Peer?, isProtected: Bool) -> String? {")
    parts.append(restriction.replace("transaction.getPeer(messageId.peerId)", "peer"))
    parts.append("}\n}\n}")
    output = destination / "TranslatePresenter.swift"
    output.write_text("\n".join(parts))
    return [output, directory / "Strings+TranslateUI.swift"]
