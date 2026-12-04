def section(text, start, *ends):
    begin = text.index(start)
    return text[begin:min(text.index(end, begin) for end in ends if end in text[begin:])]


extra_paths = ["packages/ImageCanvasUI/Sources/ImageCanvasUI/EditVideoController.swift"]


def fixture_sources(repo, source, files, destination):
    library = (source / "EditVideoEditorLoomLibrary.swift").read_text()
    export = (source / "EditVideoExport.swift").read_text()
    controller = (source / "EditVideoController.swift").read_text()
    destination.mkdir(exist_ok=True)
    output = destination / "VideoEditorPresenter.swift"
    fields = section(library, "    private func publish()", "    private func spec(")
    output.write_text("\n".join([
        "import Foundation", "import LoomCore",
        section(export, "public enum EditVideoTool:", "public struct EditVideoRenderSpec"),
        "enum EditVideoExport {", section(export, "    static let epsilon:", "\n"), "}",
        section(controller, "public struct EditedVideoData:", "final class EditVideoPlayerView"),
        "extension VideoEditorSample {",
        section(library, "    private var isGif:", "    var hasChanges:", "    private var isPlaying:"),
        section(library, "    var hasChanges:", "    private var isPlaying:") if "    var hasChanges:" in library else "",
        section(library, "    private var effectiveQuality:", "    private func publish(") if "    private var effectiveQuality:" in library else "",
        fields.replace("private func publish()", "func publish(_ update: (Value) -> Void)").replace("state.set(", "update("),
        "}",
    ]))
    return [output, source / "Strings+ImageCanvasUI.swift"]
