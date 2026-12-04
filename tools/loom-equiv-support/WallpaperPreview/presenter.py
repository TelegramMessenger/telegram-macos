from pathlib import Path

extra_paths = ["packages/Colors/Sources/Colors/Colors.swift", "packages/ColorPalette/Sources/ColorPalette/PeerNamesColor.swift"]


def presenter_sources(repo, presenter, destination):
    destination.mkdir(exist_ok=True)
    source = presenter.read_text()

    def section(start, end):
        return source[source.index(start):source.index(end, source.index(start))]

    state = section("    private struct PreviewState:", "    private final class Session")
    record = section("        private func record(", "        static func updatingColors(")
    colors = section("        static func rgbHex(", "        static func shareWallpaper(")
    path = destination / presenter.name
    path.write_text("import AppKit\nimport LoomCore\n\n" + state.replace("private struct", "struct")
                    + "extension PreviewFixture {\n" + record.replace("private func record", "func record") + colors + "}\n")
    return [path, repo / "packages/Colors/Sources/Colors/Colors.swift"]


def fixture_sources(repo, source, files, destination):
    shared = Path(__file__).resolve().parent.parent / "Wallpaper/Models.swift"
    return [*presenter_sources(repo, source / files[0], destination), source / f"Strings+{source.name}.swift", shared]
