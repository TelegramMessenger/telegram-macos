from pathlib import Path
import re
import subprocess


extra_paths = [
    "packages/InAppSettings/Sources/InAppSettings/ChatListFilterPreferences.swift",
    "packages/SidebarUI/Sources/SidebarUI/ChatListFiltersLoomLibrary.swift",
    "packages/SidebarUI/Sources/SidebarUI/FolderCategory.swift",
    "packages/SidebarUI/Sources/SidebarUI/SidebarFolderModel.swift",
    "packages/ShortPeerRow/Sources/ShortPeerRow/LoomPeerAvatars.swift",
]


def declaration(text, start):
    match = re.search(r"^( *)" + re.escape(start), text, re.MULTILINE)
    if not match:
        raise ValueError(f"Missing Swift declaration {start!r}")
    end = text.index("\n" + match[1] + "}", match.end())
    return text[match.start():end + len(match[1]) + 2] + "\n"


def core_source(repo, filename):
    checkout = Path(__file__).resolve().parents[3]
    ios = "submodules/telegram-ios"
    path = f"submodules/TelegramCore/Sources/TelegramEngine/Peers/{filename}"
    if repo == checkout:
        return (repo / ios / path).read_text()
    revision = repo.name.removeprefix("base-")
    pin = subprocess.check_output(["git", "ls-tree", revision, "--", ios], cwd=checkout, text=True).split()[2]
    return subprocess.check_output(["git", "show", f"{pin}:{path}"], cwd=checkout / ios, text=True)


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    editor = declaration(library, "enum ChatListFilterLoomLibrary")
    editor = editor.replace(declaration(editor, "static func make("), "")
    preferences, folders, categories, model, avatars = [(repo / path).read_text() for path in extra_paths]
    code = "import Foundation\nimport LoomCore\n"
    code += declaration(core_source(repo, "ChatListFiltering.swift"), "public struct ChatListFilterPeerCategories")
    links = core_source(repo, "ChatFolders.swift")
    code += declaration(links, "public struct ExportedChatFolderLink").replace("EnginePeer.Id", "PeerId")
    if "link.slug" in editor:
        code += declaration(links, "public extension ExportedChatFolderLink")
    code += declaration(categories, "extension ChatListFilterPeerCategories")
    code += "extension ChatListFilter {\n"
    for field in ["data", "isAllChats", "customTitle"]:
        code += declaration(model, f"var {field}:")
    for field in ["isEmpty", "isFullfilled"]:
        if f"filter.{field}" in editor:
            code += declaration(preferences, f"var {field}:")
    code += "}\n"
    if "FolderSelection(" in editor:
        code += declaration(library, "private struct FolderSelection")
    if "ChatListFiltersLoomLibrary.spans(" in editor:
        code += "enum ChatListFiltersLoomLibrary {\n" + declaration(folders, "static func spans(") + "}\n"
    if "LoomPeerAvatars.name(" in editor:
        code += "extension LoomPeerAvatars {\n"
        code += next(line + "\n" for line in avatars.splitlines() if "static let prefix =" in line)
        code += declaration(avatars, "public static func name(") + "}\n"
    destination.mkdir(exist_ok=True)
    output = destination / files[0]
    output.write_text((code + editor).replace("public ", ""))
    return [output]
