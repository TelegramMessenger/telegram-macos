SIZE_FORMATTER = "packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift"
SPEECH_MODELS = "packages/OnDeviceSpeech/Sources/OnDeviceSpeech/SpeechModels.swift"


def section(source, start, end):
    left = source.index(start)
    return source[left:source.index(end, left)]


def extra_inputs(files):
    paths = [SIZE_FORMATTER]
    if "SpeechSettingsLoomLibrary.swift" in files:
        paths.append(SPEECH_MODELS)
    return paths


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    sources = [source / "Strings+DataUsageUI.swift"]
    formatter = section((repo / SIZE_FORMATTER).read_text(), "    static func prettySized(", "    var trimmed:")
    parts = ["import Foundation", "import LoomCore", "extension String {", formatter, "}"]
    for name in files:
        swift = (source / name).read_text()
        if name == "SpeechSettingsLoomLibrary.swift":
            models = (repo / SPEECH_MODELS).read_text()
            parts.append(section(models, "public struct SpeechLanguageStatus", "private struct SpeechModelEntry"))
            parts += ["enum SpeechSettingsLoomLibrary {", swift[swift.index("    static func record("):]]
        elif name == "DataAndStorageLoomLibrary.swift":
            parts += [section(swift, "public func autodownloadDataSizeString", "    private final class AgeVerifyObserver"), "}"]
        elif name == "StorageUsageChatsLoomLibrary.swift":
            parts += ["enum StorageUsageChatsLoomLibrary {", swift[swift.index("    static func chatsRecord(rows:"):]]
        elif name == "StorageUsageMediaListLoomLibrary.swift":
            item = section(swift, "    private struct Item", "    static func make(")
            presenter = section(swift, "    private static func makeItems(", "        if let reference = layout.imageMedia")
            parts += ["enum StorageUsageMediaListLoomLibrary {", item.replace("private struct Item", "struct Item"),
                      presenter.replace("private static func ", "static func "), "        return nil", "    }", "}"]
        else:
            raise ValueError("Missing fixture presenter for " + name)
    result = destination / files[0]
    result.write_text("\n".join(parts))
    return [*sources, result]
