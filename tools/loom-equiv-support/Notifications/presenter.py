from pathlib import Path


def between(source, start, end):
    return source[source.index(start):source.index(end, source.index(start))]


def fixture_sources(repo, presenter, destination):
    settings = repo / "packages/SettingsUI/Sources/SettingsUI"
    media = repo / "packages/TelegramMediaUtils/Sources/TelegramMediaUtils"
    avatar = repo / "packages/ShortPeerRow/Sources/ShortPeerRow/LoomPeerAvatars.swift"
    destination.mkdir(exist_ok=True)
    context = (settings / "NotificationExceptionsContext.swift").read_text()
    native_sounds = (media / "NotificationSoundNames.swift").read_text()
    source = (settings / (presenter + ".swift")).read_text()
    prefix = "import Foundation\nimport LoomCore\n"
    helpers = between(context, "func effectiveCategorySound(", "func removeNotificationExceptions(")
    helpers += "enum NotificationSettingsCategory: String {\n"
    helpers += between(context, "    case privateChats", "    public var title:")
    helpers += between(context, "    func messageSettings(", "    func updateMessageSettings(") + "}\n"
    sound_ids = (settings / "NotificationSoundLoomLibrary.swift").read_text()
    helpers += "enum NotificationSoundLoomLibrary {\n"
    helpers += between(sound_ids, "    public static func id(", "    static func sound(") + "}\n"
    avatar_source = avatar.read_text()
    helpers += "enum LoomPeerAvatars {\n"
    helpers += next(line for line in avatar_source.splitlines() if "static let prefix =" in line) + "\n"
    helpers += between(avatar_source, "    public static func name(", "    public static func stackName(") + "}\n"
    helpers += between(native_sounds, "private var modernSoundsNamePaths:", "public func fileNameForNotificationSound(")
    core = repo / "submodules/telegram-ios/submodules/TelegramCore/Sources/SyncCore/SyncCore_TelegramPeerNotificationSettings.swift"
    helpers += between(core.read_text(), "private let cloudSoundMapping:", "public enum CloudSoundBuiltinCategory")
    shared = settings / "NotificationLoomModel.swift"
    if shared.exists():
        helpers += "\n".join(line for line in shared.read_text().splitlines() if not line.startswith("import "))
    functions = source.split("        return libraries\n    }\n", 1)[1]
    functions = functions.replace("private static func record(", "static func record(")
    compiled = prefix + helpers.replace("public ", "") + "\nenum " + presenter + " {\n    typealias Date = FixtureDate\n" + functions
    result = destination / (presenter + ".swift")
    result.write_text(compiled)
    return [result, media / "Strings+TelegramMediaUtils.swift", Path(__file__).with_name("Models.swift")]
