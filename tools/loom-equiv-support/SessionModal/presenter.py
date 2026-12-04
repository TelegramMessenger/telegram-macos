extra_paths = ["packages/Colors/Sources/Colors/Colors.swift"]


def declaration(source, marker):
    start = source.index(marker)
    end = source.index("\n    }", start) + len("\n    }")
    return source[start:end]


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    colors = (repo / extra_paths[0]).read_text()
    details = declaration(library, "    static func details(_ fields:").replace("formatter.timeZone = .current", "formatter.timeZone = appAppearance.timeZone")
    destination.mkdir(exist_ok=True)
    output = destination / "SessionModalPresenter.swift"
    output.write_text("\n".join([
        "import AppKit",
        "import LoomCore",
        "private var appAppearance = (locale: Locale.current, timeZone: TimeZone.current)",
        "struct LocalAnimatedSticker { let rawValue: String }",
        "enum DateUtils { static func string(forLastSeen: Int32) -> String { \"Last seen recently\" } }",
        "extension NSColor {",
        declaration(colors, "    var rgb: UInt32"),
        "}",
        "enum SessionModalLoomLibrary {",
        details,
        "}",
        "public func sessionModalFixtureDetails(_ fields: [String: Value], sticker: String?, rgb: UInt32?, keyPaths: [String], locale: Locale, timeZone: TimeZone) -> Value {",
        "    appAppearance = (locale, timeZone)",
        "    let color = rgb.map { NSColor(deviceRed: CGFloat($0 >> 16) / 255, green: CGFloat(($0 >> 8) & 255) / 255, blue: CGFloat($0 & 255) / 255, alpha: 1) }",
        "    return .record(SessionModalLoomLibrary.details(fields, creationDate: 1_735_689_540, activityDate: 1_735_689_660,",
        "                                                    sticker: sticker.map(LocalAnimatedSticker.init(rawValue:)), color: color, keyPaths: keyPaths))",
        "}",
    ]))
    return [output]
