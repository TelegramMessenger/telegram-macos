def section(text, start, end):
    begin = text.index(start)
    return text[begin:text.index(end, begin)]


def fixture_sources(repo, directory, files, destination):
    source = (directory / "EditVideoToolsLoomLibrary.swift").read_text()
    model = (directory / "EditVideoExport.swift").read_text()
    destination.mkdir(exist_ok=True)
    output = destination / "VideoToolsPresenter.swift"
    output.write_text("\n".join([
        "import Foundation", "import LoomCore", "import LoomTelegram",
        section(model, "public enum EditVideoTool:", "public enum EditVideoQuality:"),
        "enum VideoToolsPresenter {",
        section(source, "    static func hex(", "    static func make("),
        "    static func libraries() -> LoomLibraries {",
        section(source, "        let libraries = LoomLibraries", '        libraries.implementAction("videoTools.render")'),
        "        return libraries", "    }", "}",
    ]))
    return [output, directory / "Strings+ImageCanvasUI.swift"]
