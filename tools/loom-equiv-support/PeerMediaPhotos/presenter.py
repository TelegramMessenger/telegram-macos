extra_paths = [
    "packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift",
    "packages/TelegramMediaUtils/Sources/TelegramMediaUtils/LoomMediaImages.swift",
    "packages/GalleryUI/Sources/GalleryUI/SVideoView.swift",
]


def section(text, start, *ends):
    begin = text.index(start)
    return text[begin:min(text.index(end, begin) for end in ends if end in text[begin:])]


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    numbers, images, gallery = [(repo / path).read_text() for path in extra_paths]
    parts = [
        "import Foundation\nimport LoomCore\nimport Strings",
        "extension String {", section(numbers, "    static func prettySized(", "    var trimmed:"), "}",
        section(gallery, "public func roundToStandardQuality(size:", "\n}").strip() + "\n}",
        "enum LoomMediaImages {", next(line for line in images.splitlines() if "static let prefix =" in line),
        section(images, "    public static func name(", "    public static func key(", "    public var activeLoads:"), "}",
        "enum PeerMediaPhotosLoomLibrary {",
    ]
    if "    static func qualities(" in library:
        parts.append(section(library, "    static func qualities(", "    private static func save(", "    static func hex("))
    parts += [
        "}",
        "extension PeerMediaPhotosHistory {",
        section(library, "    private struct Cached", "    private let context:").replace("private struct", "struct"),
        "    func snapshot(_ entries: [MonthEntry]) -> Value {",
        "        let columns = 4",
        section(library, "        var rows: [Value]", "        images.remove"),
        section(library, "        let presentation = chatInteraction.presentation\n", "    private func record(", "    private static let dateFormatter").replace("        update(.record([", "        return .record([").replace("        ]))", "        ])"),
        section(library, "    private func record(", "    private static let thumbnailPlaceholder").replace("private static let dateFormatter", "static let dateFormatter"),
        "}",
    ]
    destination.mkdir(parents=True, exist_ok=True)
    path = destination / files[0]
    path.write_text("\n".join(parts))
    return [path]
