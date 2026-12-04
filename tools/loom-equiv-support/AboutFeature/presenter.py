import re


extra_paths = ["packages/LoomNative/Sources/LoomNative/Graphics/TGColor.swift"]


def fixture_sources(repo, source, files, destination):
    library, configuration = [(source / name).read_text() for name in files]
    modal_start = library.index("    public static func makeModal(")
    modal_end = min(library.index(marker, modal_start) for marker in (
        "\n    private static func ",
        "\n}\n\nprivate final class AboutFeatureImages",
    ) if marker in library[modal_start:])
    library = library[:modal_start] + library[modal_end:]
    library = re.sub(r"(?m)^import (AppAnalytics|InputDataUI|TelegramContext|TelegramTheme|TGUIKit)\n", "", library)
    configuration = configuration[configuration.index("public struct AboutFeatureConfiguration"):
                                  configuration.index("public func AboutFeatureModalController")]
    configuration = configuration.replace(" = theme.colors.accent", "")
    colors = (repo / extra_paths[0]).read_text()
    lightness = re.search(r"(?ms)^    var lightness: CGFloat \{\n.*?^    \}", colors)[0]
    destination.mkdir(parents=True, exist_ok=True)
    output = destination / "AboutFeaturePresenter.swift"
    output.write_text(library + "\n" + configuration + "\nextension NSColor {\n" + lightness + "\n}\n")
    return [output]
