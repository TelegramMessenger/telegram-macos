extra_paths = ["packages/TelegramContext/Sources/TelegramContext/AppConfigurationValues.swift"]


def section(source, start, *ends):
    begin = source.index(start)
    end = min((i for marker in ends if (i := source.find(marker, begin)) >= 0), default=len(source))
    return source[begin:end]


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    host = (source / files[1]).read_text()
    config = (repo / extra_paths[0]).read_text()
    parts = [
        "import LoomCore\nimport LoomTelegram\nimport SwiftSignalKit",
        section(config, "public extension AppConfiguration {", "    func getGeneralValue64", "    func getStringValue") + "}",
        section(library, "public struct StylePreviewInfo", "public enum AiStylePreviewLoomLibrary"),
        section(library, "public enum AiStylePreviewLoomLibrary", "    static func make(", "    private static func implement(")
            .replace("private struct Preview", "struct Preview"),
        section(library, "    private static func implement(").replace("private static func implement", "static func implement", 1),
        "func previewState(info: StylePreviewInfo, slug: String) -> [String: Value] {",
        section(host, "state: [", "        libraries:", "        modal:").removeprefix("state: ").strip().removesuffix(","),
        "}",
    ]
    destination.mkdir(exist_ok=True)
    output = destination / "AiStylePreviewPresenter.swift"
    output.write_text("\n".join(parts))
    return [output]
