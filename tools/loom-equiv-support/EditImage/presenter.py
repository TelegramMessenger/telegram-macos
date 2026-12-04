import re


extra_paths = [
    "packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageControls.swift",
    "packages/ImageCanvasUI/Sources/ImageCanvasUI/EditControllerSettings.swift",
    "packages/LoomNative/Sources/LoomNative/Controls/SelectionRectView.swift",
    "packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift",
]


def fixture_sources(repo, source, files, destination):
    presenter = (source / files[0]).read_text()
    data, settings, dimensions, orientation = [(repo / path).read_text() for path in extra_paths]

    def enum_cases(text, name):
        return re.search(rf"public enum {name} \{{\n(?:    case [^\n]+\n)+", text)[0] + "}\n"

    def members(start, *ends):
        begin = presenter.index(start)
        end = min(offset for marker in ends if (offset := presenter.find(marker, begin)) >= 0)
        return presenter[begin:end]

    model_start = data.index("public struct EditedImageData")
    init_end = data.index("\n    }", data.index("    public init(originalUrl:", model_start))
    window_and_settings = members("    var effectiveWindow:", "    func attach(modal:", "    func attachLoomView(")
    settings_properties = window_and_settings.split("\n    }\n", 1)[1]
    fixture = (
        "import AppKit\nimport LoomCore\nimport SwiftSignalKit\n"
        + enum_cases(orientation, "ImageOrientation")
        + enum_cases(dimensions, "SelectionRectDimensions")
        + settings[settings.index("public enum EditControllerSettings"):]
        + data[model_start:init_end] + "\n    }\n}\n"
        + members("private func selectionDimensionKey(", "private func selectionDimensionValue(", "private final class EditImageOverlayItemView")
        + "extension EditImageFixtureSession {\n"
        + settings_properties
        + members("    func subscribeState(", "    private func updateValue(", "    private func setElementsHidden(")
        + "}\n"
    )
    destination.mkdir(exist_ok=True)
    result = destination / files[0]
    result.write_text(fixture)
    return [result]
