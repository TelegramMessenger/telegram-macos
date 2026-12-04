extra_paths = ["packages/ColorPalette/Sources/ColorPalette/PeerNamesColor.swift"]


def section(text, start, end):
    begin = text.index(start)
    return text[begin:text.index(end, begin)]


def fixture_sources(repo, directory, files, destination):
    source = (directory / "EditImageCanvasLoomLibrary.swift").read_text()
    model = (directory / "EditImageCanvasModel.swift").read_text()
    controls = (directory / "EditImageCanvasControls.swift").read_text()
    palette = (repo / extra_paths[0]).read_text()
    destination.mkdir(exist_ok=True)
    output = destination / "ImageCanvasPresenter.swift"
    output.write_text("\n".join([
        "import AppKit", "import Localization", "import LoomCore",
        section(model, "public struct EditImageCanvasColor:", "public enum EditImageCanvasTool:"),
        "enum EditImageCanvasToolSettings {",
        section(model, "    private static let presetValues:", "    static func defaults("), "}",
        section(palette, "public extension NSColor {\n    var accessibilityHueKey:", "\n}") + "\n}",
        "func localizedString(_ key: String) -> String { _NSLocalizedString(key) }",
        section(controls, "func editImageCanvasColorName(", "func applyGlass("),
        "func canvasColorRecord(_ currentColor: EditImageCanvasColor) -> Value {",
        section(source, "        let isPreset =", "        let selectedTextValue:"),
        '    return .record(["mode": "drawing", "tools": .list([]),',
        section(source, '            "currentColor":', '            "hasSizeSlider":'),
        "    ])", "}",
    ]))
    return [output, directory / "Strings+ImageCanvasUI.swift"]
