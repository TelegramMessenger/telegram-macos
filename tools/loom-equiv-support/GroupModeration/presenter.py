from pathlib import Path


def between(source, start, end):
    return source[source.index(start):source.index(end, source.index(start))]


def fixture_sources(repo, source, files, destination):
    def source(package, name):
        return (repo / f"packages/{package}/Sources/{package}" / (name + ".swift")).read_text()
    destination.mkdir(exist_ok=True)
    library = source("ChatUI", "DeleteGroupMessagesLoomLibrary")
    permissions = source("PeerModerationUI", "ChannelPermissionsController")
    groups = source("TelegramUtils", "GroupPermissions")
    flags = (repo / "submodules/telegram-ios/submodules/TelegramCore/Sources/SyncCore/SyncCore_TelegramChatBannedRights.swift").read_text()
    avatars = source("ShortPeerRow", "LoomPeerAvatars")
    text = "import Foundation\nimport Localization\nimport LoomCore\n"
    text += between(flags, "public struct TelegramChatBannedRightsFlags:", "public struct TelegramChatBannedRights:")
    text += between(groups, "public func allGroupPermissionList(", "public let publicGroupRestrictedPermissions")
    names_end = "func compactStringForGroupPermission(" if "func compactStringForGroupPermission(" in permissions else "public func groupPermissionDependencies("
    text += between(permissions, "public func stringForGroupPermission(", names_end)
    text += between(permissions, "public func groupPermissionDependencies(", "func completeRights(")
    text += "enum LoomPeerAvatars {\n" + next(line for line in avatars.splitlines() if "static let prefix =" in line) + "\n"
    text += between(avatars, "    public static func name(", "    public static func stackName(") + "}\n"
    text += "struct ChatPanelsHooks" + source("ChatUI", "ChatPanelsHooks").split("public struct ChatPanelsHooks", 1)[1]
    install = (repo / "Telegram-Mac/packages-integration/hooks/ChatPanelsHooksInstall.swift").read_text()
    text += "\nfunc installPermissionHooks() {\n    ChatPanelsHooks.install(" + install.split("    ChatPanelsHooks.install(", 1)[1]
    text += "func options(_ input: Input, _ peers: [Peer], update: (Value) -> Void) {\n"
    text += between(library, "            let rights = ", "            return {}") + "}\n"
    text += "func community(_ communityPeer: EnginePeer?, _ joinedChats: JoinedChats, _ counts: [PeerId: Int?], update: (Value) -> Void) {\n"
    text += between(library, "start(next: { communityPeer, joinedChats, counts in\n", "\n            })\n").split("counts in\n", 1)[1] + "}\n"
    result = destination / "GroupModeration.swift"
    result.write_text(text.replace("public ", ""))
    return [result, repo / "packages/PeerModerationUI/Sources/PeerModerationUI/Strings+PeerModerationUI.swift"]
