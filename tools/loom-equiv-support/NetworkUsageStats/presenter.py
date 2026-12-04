SIZE_FORMATTER = "packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift"
extra_paths = [SIZE_FORMATTER]


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    swift = (source / files[0]).read_text()
    categories = swift[swift.index("enum NetworkUsageCategory:"):swift.index("    func directions(in stats:")]
    start = swift.index("    static func resetDate(")
    record = swift[start:swift.index("\n}\n", start)]
    formatter = (repo / SIZE_FORMATTER).read_text()
    start = formatter.index("    static func prettySized(")
    formatter = formatter[start:formatter.index("    var trimmed:", start)]
    fixture = destination / files[0]
    fixture.write_text("\n".join([
        "import Foundation", "import LoomCore", "extension String {", formatter, "}", categories, "}",
        "enum NetworkUsageStatsLoomLibrary {", record, "}",
    ]))
    return [fixture]
