palette = "packages/ColorPalette/Sources/ColorPalette"
native_colors = "packages/LoomNative/Sources/LoomNative/Graphics/TGColor.swift"
extra_paths = [f"{palette}/ColorPalette.swift", f"{palette}/ContentFilter.swift", f"{palette}/PeerNamesColor.swift", native_colors]


def section(text, start, *ends):
    begin = text.index(start)
    return text[begin:min(text.index(end, begin) for end in ends if end in text[begin:])]


def omit(text, start, *ends):
    if start not in text:
        return text
    return text.replace(section(text, start, *ends), "", 1)


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    library = (source / files[0]).read_text()
    colors = (repo / palette / "ColorPalette.swift").read_text()
    helpers = section(colors, "public enum TelegramBuiltinTheme", "    public var palette:") + "}\n"
    if "MonochromeThemeIntro." in library:
        helpers += section(colors, "public enum MonochromeThemeIntro", "\n}\n") + "\n}\n"
    helpers += section((repo / palette / "ContentFilter.swift").read_text(), "public enum ThemeFontFamily", "public extension PeerNameColors")
    helpers += "extension NSColor {\n" + (repo / palette / "PeerNamesColor.swift").read_text().split("public extension NSColor {", 1)[1]
    native = (repo / native_colors).read_text()
    helpers += "extension NSColor {\n" + section(native, "    static func ==(lhs: NSColor", "    static func colorFromRGB")
    helpers += section(native, "    var argb:", "    var rgb:") + "}\n"
    if "private extension TelegramApplicationIcons.Icon" in library:
        helpers += section(library, "private extension TelegramApplicationIcons.Icon", "public enum AppAppearanceLoomLibrary")

    body = section(library, "public enum AppAppearanceLoomLibrary", "    private final class Holder")
    holder_and_helpers = section(library, "    private final class Holder", "    public static func make(")
    body += holder_and_helpers.split("\n    }\n", 1)[1]
    body += """
    static func sample(_ snapshot: Snapshot, initial: Bool, context: FixtureContext, holder: Holder, active: TelegramPresentationTheme? = nil) -> Value {
        let theme = active ?? snapshot.appearance.presentation
        let thumbnails = LoomThemeThumbnails()
        let images = FixtureImages()
        func watchDock(id: String, icon: TelegramApplicationIcons.Icon) {}
"""
    records = section(library, "        func record(", '        libraries.implementSource("appearance.state")')
    records = omit(records, "            if holder.accents != accentList {", "            holder.accents =",
                   "            let current =", "            var accents:", "            let peerKey =")
    records = omit(records, "            let peerKey =", "            let nameColor =", "            var dock:")
    body += records + "        return initial ? initialRecord() : record(snapshot)\n    }\n}\n"
    output = destination / files[0]
    output.write_text("import AppKit\nimport Localization\nimport LoomCore\n" + helpers + body.replace("private struct Snapshot", "struct Snapshot"))
    return [output, source / "Strings+SettingsUI.swift"]
