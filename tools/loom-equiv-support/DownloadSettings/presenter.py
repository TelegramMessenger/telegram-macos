SIZE_FORMATTER = "packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift"
DOWNLOAD_MODEL = "packages/InAppSettings/Sources/InAppSettings/AutomaticMediaDownloadCategoryPeers.swift"
extra_paths = [SIZE_FORMATTER, DOWNLOAD_MODEL]


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    swift = (source / files[0]).read_text()
    start = swift.index("    static func record(")
    record = swift[start:swift.index("\n}\n", start)]
    model = (repo / DOWNLOAD_MODEL).read_text()
    model = model[model.index("public struct AutomaticMediaDownloadCategoryPeers:"):model.index("    public init(from decoder:")]
    formatter = (repo / SIZE_FORMATTER).read_text()
    start = formatter.index("    static func prettySized(")
    formatter = formatter[start:formatter.index("    var trimmed:", start)]
    fixture = destination / files[0]
    fixture.write_text("\n".join([
        "import Foundation", "import LoomCore", model, "}", "extension String {", formatter, "}",
        "enum DownloadSettingsLoomLibrary {",
        next(line for line in swift.splitlines() if line.startswith("    static let sizes:")),
        record, "}",
    ]))
    return [fixture]
