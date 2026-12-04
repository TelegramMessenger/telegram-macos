import re


extra_paths = ["packages/StoriesUI/Sources/StoriesUI/" + name for name in
                 ("StoryCreationCamera.swift", "StoryCreationRendering.swift")]


def fixture_sources(repo, source, files, destination):
    path = source / files[0]
    source = path.read_text()
    camera = path.with_name("StoryCreationCamera.swift").read_text()
    rendering = path.with_name("StoryCreationRendering.swift").read_text()
    document = (path.parent / "Loom/stories.creation.loom").read_text()

    def section(start, end, within=source):
        begin = within.index(start)
        return within[begin:within.index(end, begin)]

    hint = section("enum StoryCaptureHoldHint", "struct StoryCaptureClock", camera)
    tool = section("    enum Tool:", "    enum Channel:", rendering)
    tint = section("    enum TintBand:", "    struct Tint:", rendering)
    defaults = section("state s = ", " from storyCreation.state()", document).removeprefix("state s = ")
    defaults = re.sub(r"\bnil\b", ".null", defaults)
    camera_type = section("enum StoryCreationCameraStatus", "#if DEBUG") if "enum StoryCreationCameraStatus" in source else ""
    camera_property = re.search(r"    private var camera(?:Message|Status)\b[^\n]+", source)[0]
    enhance_property = re.search(r"    private var enhance(?:Label|Percent)\b[^\n]+", source)[0]
    camera_actions = section("    func toggleCamera()", "        capture.onSwitchCompleted")
    opening, denied, _, missing = re.findall(r"^\s*(?:self\.)?(camera(?:Message|Status) = [^\n]+)", camera_actions, re.M)
    enhance = section("        hideEnhanceWork?.cancel()", "        publishState()", section("    private func showEnhanceBadge(", "    func changeDuration("))
    enhance = enhance.split("\n", 1)[1]
    colors = section("        let colorSettings = ", "        let blur = ", section("    private func buildState()", "    private func stateStatusFields("))
    captions = section("        let collageTooltip =", "        let linkURL =") if "        let collageTooltip =" in source else ""
    calls = section("        fields.merge(stateRecordingFields()", "        fields.merge(stateNoteFields(")
    methods = section("    private func stateRecordingFields(", "    private func stateNoteFields(")
    methods += section("    private func stateSoundtrackFields(", "    private func stateAdjustmentFields(")
    helpers = section("    private static func hexString", "    private func buildState()")

    swift = f"""
import Foundation
import LoomCore
{hint}
{camera_type}
struct StoryCreationColorSettings {{
{tool}
{tint}
    func tint(_ band: TintBand) -> (color: UInt32?, intensity: Double) {{ (nil, 0.5) }}
    func value(_ tool: Tool) -> Double {{ 0 }}
}}
final class CreationSample: CreationInputs {{
{camera_property}
{enhance_property}
{helpers}
{methods}
    func record() -> Value {{
        let hasMedia = mode == "editor" || showAdjustment
        let isVideo = hasMedia && videoMode
        let trimmingCollage = mode == "collageEdit"
        let editingVideoTile = false
        let editingAudibleTile = false
        let canChangeCamera = !busy && !recording && !capturePending
        let canSwitchCamera = cameraReady
        let canUseDualCamera = cameraReady && cameraCapabilities.alternateDeviceID != nil && collage == nil
        let canEdit = true
        let canPhotosPicker = true
        let draftRecords: [Value] = []
        let collageRowsKey = "2-2"
        let tileVolume = 1.0
{captions}
{colors}
        var fields: [String: Value] = {defaults}
        fields["mode"] = .string(mode)
        fields["isVideo"] = .bool(isVideo)
        fields["hasSource"] = .bool(hasMedia)
        fields["hasCollageTiles"] = .bool(!collageTiles.isEmpty)
        fields["adjustmentSection"] = .int(section)
        fields["adjustmentTools"] = .list(toolRecords)
        fields["tintSwatches"] = .list(swatchRecords)
{calls}
        fields.merge(stateSoundtrackFields(linkURL: linkURL)) {{ _, new in new }}
        return .record(LoomRecord(fields))
    }}
    func setCamera(_ scenario: String) {{
        switch scenario {{
        case "opening": {opening}
        case "denied": {denied}
        case "missing": {missing}
        default: break
        }}
    }}
    func enhance(_ value: CGFloat) {{
{enhance}
    }}
}}
"""
    destination.mkdir(exist_ok=True)
    output = destination / path.name
    output.write_text(swift)
    return [output, path.with_name("Strings+StoriesUI.swift")]
