from pathlib import Path


source_path = Path("packages/AvatarEditorUI/Sources/AvatarEditorUI")
extra_paths = [source_path / name for name in (
    "EditedAvatarVideoExport.swift", "EditedAvatarVideoPlayback.swift", "VideoEditorScrubbler.swift",
)]


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    playback = (repo / extra_paths[1]).read_text()
    start = library.index("    static func state(")
    end = min(offset for marker in ("\n    fileprivate struct Crop", "\n}\n")
              if (offset := library.find(marker, start)) >= 0)
    if "func initialAvatarVideoScrubberValues(" in playback:
        export = (repo / extra_paths[0]).read_text()
        playback = playback[playback.index("func initialAvatarVideoScrubberValues("):]
        models = (repo / extra_paths[2]).read_text().removeprefix("import Cocoa\n")
        models += export[export.index("struct EditedAvatarVideoRange"):export.index("private final class EditedAvatarVideoFiles")]
        state = [
            '    guard let initial = initialAvatarVideoScrubberValues(duration: duration) else { preconditionFailure("Invalid fixture duration") }',
            "    return VideoAvatarLoomLibrary.state(size: size, scale: scale, caption: caption, videoSize: videoSize, initial: initial)",
        ]
    else:
        playback = ""
        models = ""
        state = ["    VideoAvatarLoomLibrary.state(size: size, scale: scale, caption: caption, videoSize: videoSize, duration: duration)"]
    destination.mkdir(exist_ok=True)
    result = destination / files[0]
    result.write_text("\n".join([
        "import AVFoundation", "import LoomCore", models, playback,
        "struct VideoAvatarLoomLibrary {", library[start:end], "}",
        "func videoAvatarInitialState(size: CGSize, scale: CGFloat, caption: String, videoSize: CGSize, duration: Double) -> [String: Value] {",
        *state, "}",
    ]))
    return [result]
