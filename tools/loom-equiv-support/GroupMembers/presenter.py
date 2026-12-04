extra_paths = [
    "packages/PeerInfoUI/Sources/PeerInfoUI/GroupInfoEntries.swift",
    "packages/TelegramTheme/Sources/TelegramTheme/PeerInfoUtils.swift",
    "packages/TelegramUtils/Sources/TelegramUtils/ChatRightsExtensions.swift",
    "packages/PremiumStatusUI/Sources/PremiumStatusUI/PremiumStatusControl.swift",
]


def section(text, start, *ends):
    begin = text.index(start)
    return text[begin:min(text.index(end, begin) for end in ends if end in text[begin:])]


def fixture_sources(repo, source, files, destination):
    destination = destination / "GroupMembers"
    destination.mkdir(parents=True, exist_ok=True)
    swift = (source / files[0]).read_text()
    group = (repo / extra_paths[1]).read_text()
    channel = (repo / extra_paths[2]).read_text()
    marks = (repo / extra_paths[3]).read_text()
    parts = [
        "import Foundation\nimport LoomCore",
        "enum PremiumStatusControl {",
        section(marks, "    public static func accessibilityTrustLabel(", "    public static func accessibilityLabel(", "    public static func hasControl(")
        if "PremiumStatusControl.accessibilityTrustLabel(" in swift else "",
        section(marks, "    public static func hasControl(", "\n}\n"),
        "}",
        section((repo / extra_paths[0]).read_text(), "enum GroupInfoMemberStatus", "enum GroupInfoEntry") if "GroupInfoMemberStatus" in swift else "",
        section(group, "extension TelegramGroup {\n    public func canRemoveParticipant", "public func <(lhs:GroupParticipant"),
        section(group, "public func <(lhs:GroupParticipant", "\n}\n") + "\n}",
        section(channel, "public func <(lhs:RenderedChannelParticipant", "\n}\n") + "\n}",
        section(swift, "enum PeerMediaGroupMembersLoomLibrary", "    private final class Session"),
        "    final class Session {\n        let context = Account()\n        let images = Avatars()",
        section(swift, "        var members:", "        var storyControls:", "        var refreshing:").replace("var members:", "private var members:"),
        section(swift, "        func record(", "        func perform(", "        func loadMore(", "        func refreshVisible(")
            .replace("            storyControls = storyControls.filter { $0.value.control != nil }", ""),
        "    }",
        section(swift, "    private static func color(", "    static func make<"),
        "}",
    ]
    target = destination / files[0]
    target.write_text("\n".join(parts).replace("public func ", "func "))
    return [target, source / "Strings+PeerInfoUI.swift"]
