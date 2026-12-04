def section(source, start, end):
    return source[source.index(start):source.index(end, source.index(start))]


def fixture_sources(repo, source, files, destination):
    destination = destination / "StorySearch"
    destination.mkdir(parents=True, exist_ok=True)
    library = (source / "StoryFoundListLoomLibrary.swift").read_text()
    packages = source.parents[2]
    numbers = (packages / "LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift").read_text()
    avatar = (packages / "ShortPeerRow/Sources/ShortPeerRow/LoomPeerAvatars.swift").read_text()
    images = (packages / "TelegramMediaUtils/Sources/TelegramMediaUtils/LoomMediaImages.swift").read_text()
    stories = (packages.parent / "submodules/telegram-ios/submodules/TelegramCore/Sources/TelegramEngine/Messages/Stories.swift").read_text()
    names = [
        "struct EngineStoryPrivacy {",
        section(stories, "            public enum Base: Int32", "            public var base: Base"),
        "    var base: Base",
        "}",
        "enum LoomPeerAvatars {",
        next(line for line in avatar.splitlines() if "static let prefix =" in line),
        section(avatar, "    public static func name(", "    public static func stackName("),
        "}",
        "enum LoomMediaImages {",
        "    typealias Item = Bool",
        section(images, "    public static func key(", "    public var activeLoads:"),
        "}",
        "enum TileThumbnails {",
        next(line for line in library.splitlines() if "static let prefix =" in line),
        "}",
    ]
    pretty = section(numbers, "    func prettyFormatter(_ n: Int,", "    var separatedNumber:")
    projection = section(library, "                var keys:", "                thumbnails.remove")
    page = section(library, "                update(.record", "            })").strip().removeprefix("update(")[:-1]
    helpers = section(library, "    private static func spokenDuration", "\n}\n\nprivate final class")
    prefix = 'import Foundation\nimport LoomCore\nimport Strings\n'
    result = destination / "StoryRecords.swift"
    result.write_text(prefix + "\n".join(names) + "\nextension Int {\n" + pretty + "}\nenum StoryRecords {\n" + helpers + "\n" +
                      section(library, "    private static func key(", "    final class TileThumbnails") +
                      "\n    static func value(_ page: StoryPage, context: FixtureAccount) -> Value {\n" + projection +
                      "        return " + page + "\n    }\n}\n")
    return [result]
