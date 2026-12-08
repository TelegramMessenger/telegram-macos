extra_paths = ["packages/HiddenChats/Sources/HiddenChats/HiddenChatsVisibility.swift",
               "packages/StoriesUI/Sources/StoriesUI/StoryPosterState.swift"]


def section(text, start, *ends):
    begin = text.index(start)
    return text[begin:min(text.index(end, begin) for end in ends if end in text[begin:])]


def fixture_sources(repo, source, files, destination):
    destination = destination / "StoryPrivacy"
    destination.mkdir(parents=True, exist_ok=True)
    swift = (source / files[0]).read_text()
    model = (source / "StoryPosterState.swift").read_text()
    policy = (repo / extra_paths[0]).read_text()
    opening = section(swift, "        let state: [String: Value] = [", "        libraries.implementSource(", "        libraries.implementAction(", "        return Screen(")
    fields = [line for line in opening.splitlines() if '"mode":' in line or 'Captions":' in line]
    parts = [
        "import Foundation\nimport LoomCore",
        "struct StoryPosterResultPrivacy {",
        section(model, "    public var sendAsPeerId:", "    public init(from decoder:"),
        "}",
        "struct Visibility {",
        section(policy, "    public var hiddenPeerIds:", "    public init("),
        section(policy, "    public func allowsActivity(from peerId:", "    public func allowsActivity(from message:"),
        "}",
        "enum StoryPrivacyProjection {",
        section(swift, "    private static func peerKey(", "    private static func peerId(", "    private static func peerIds("),
        section(swift, "    private static func idList(", "    private static func decodePrivacy(", "    private static func selectedPrivacy("),
        "    struct Session {\n        let reason: Reason\n        let context = Account()",
        section(swift, "        var mode:", "        func window(", "        func run("),
        section(swift, "        func saved(", "        func watchAccount(", "        func chooseSender("),
        '        var senders: [Sender] { [Sender(peer: EnginePeer(id: context.peerId, title: "Me")), Sender(peer: EnginePeer(id: 81, title: "Channel"))] }',
        "        func account(friends: [EnginePeer], blocked: Blocked, visibility: Visibility) -> Value {",
        "            let limits = Limits()",
        swift.split("avatars.update(self.senders.map", 1)[1].split("\n", 1)[1].split("\n            })\n", 1)[0]
            .replace("update(.record([", "return .record([").rstrip().removesuffix(")"),
        "        }\n    }",
        "    static func opening(_ session: Session) -> [String: Value] {",
        "        [", *fields, "        ]",
        "    }\n}",
    ]
    target = destination / files[0]
    target.write_text("\n".join(parts))
    return [target]
