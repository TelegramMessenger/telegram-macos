extra_paths = [
    "packages/HiddenChats/Sources/HiddenChats/HiddenChatsVisibility.swift",
    "packages/ShortPeerRow/Sources/ShortPeerRow/LoomPeerAvatars.swift",
    "packages/TelegramUtils/Sources/TelegramUtils/PeerDisplay.swift",
]


def fixture_sources(repo, source, files, destination):
    path = source / files[0]
    library = path.read_text()
    visibility, avatars, display = [(repo / path).read_text() for path in extra_paths]

    def section(text, start, *ends):
        start = text.index(start)
        end = min((position for marker in ends if (position := text.find(marker, start + 1)) >= 0), default=len(text))
        return text[start:end]

    state = section(library, "enum GroupsInCommonLoomLibrary", "    static func make(context:")
    helpers = section(library, "    static func configure(")
    helpers = section(helpers, "    private static func ", "\n}") if "    private static func " in helpers else ""
    pagination = "dataState: page" if "let dataState:" in state else "canLoadMore: page == .ready(canLoadMore: true)"
    code = [
        "import Cocoa\nimport LoomCore\nimport LoomTelegram\nimport SwiftSignalKit\n",
        section(library, "public struct GroupsInCommonColors", "    static func make(context:"),
        section(library, "    static func make(context: any AccountContextProtocol, state:", "    static func configure("),
        helpers + "}\n",
        "func fixtureState(peers: [RenderedPeer], theme: GroupsInCommonColors?, visibility: HiddenChatsVisibility, page: PageState) -> GroupsInCommonLoomLibrary.State {\n"
        f"    .init(peers: peers, theme: theme, visibility: visibility, {pagination})\n"
        "}\n",
        "extension HiddenChatsVisibility {\n",
        section(visibility, "    public func isVisible(_ peerId:", "    public func isVisible(_ message:"),
        "}\n",
    ]
    if "LoomPeerAvatars.name(" in library:
        code += [
            "extension LoomPeerAvatars {\n",
            section(avatars, "    private static let prefix =", "    private static let paidPrefix ="),
            section(avatars, "    public static func name(", "    public static func stackName("),
            "}\n",
        ]
    if "peer.displayTitle" in library:
        code += [
            "extension Peer {\n",
            section(display, "    public var displayTitle: String {", "    public var rawDisplayTitle:", "    public var compactDisplayTitle:"),
            "}\n",
        ]
    destination.mkdir(exist_ok=True)
    result = destination / path.name
    result.write_text("".join(code))
    return [result]
