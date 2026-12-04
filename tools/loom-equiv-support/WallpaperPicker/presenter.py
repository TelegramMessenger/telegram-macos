from pathlib import Path

extra_paths = ["packages/Colors/Sources/Colors/Colors.swift", "packages/ColorPalette/Sources/ColorPalette/PeerNamesColor.swift"]


def presenter_sources(repo, presenter, destination):
    destination.mkdir(exist_ok=True)
    source = presenter.read_text()
    item = source[source.index("    struct Item:"):source.index("    private let context:")]
    colors = (repo / "packages/Colors/Sources/Colors/Colors.swift").read_text()
    rgb = colors[colors.index("    convenience init(rgb: UInt32)"):colors.index("    convenience init(rgb: UInt32,")]
    palette = (repo / "packages/ColorPalette/Sources/ColorPalette/PeerNamesColor.swift").read_text()
    hue = palette[palette.index("    var accessibilityHueKey:"):].split("\n}", 1)[0]
    path = destination / presenter.name
    path.write_text("import AppKit\nimport LoomCore\nimport Localization\n\n"
                    + "enum WallpaperPickerLoomLibrary {\n" + item + "}\n"
                    + "extension NSColor {\n" + rgb + hue + "\n}\n")
    return [path]


def fixture_sources(repo, source, files, destination):
    shared = Path(__file__).resolve().parent.parent / "Wallpaper/Models.swift"
    return [*presenter_sources(repo, source / files[0], destination), source / f"Strings+{source.name}.swift", shared]
