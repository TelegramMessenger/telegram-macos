extra_paths = ["packages/ShortPeerRow/Sources/ShortPeerRow/LoomPeerAvatars.swift"]


def fixture_sources(repo, source, files, destination):
    path = source / files[0]
    source = path.read_text()
    avatars = (path.parents[4] / extra_paths[0]).read_text()

    def between(text, start, end):
        return text[text.index(start):text.index(end, text.index(start))]

    code = "import AppKit\nimport LoomCore\n"
    code += "enum LoomPeerAvatars {\n"
    code += next(line for line in avatars.splitlines() if "static let prefix =" in line) + "\n"
    code += between(avatars, "    public static func name(", "    public static func stackName(") + "}\n"
    code += between(source, "public enum CommunityViewLoomLibrary {", "    private final class Store")
    helpers = source[source.index("    private static func peerId("):]
    code += between(helpers, "    static func ", "    public static func snapshot(")
    code += between(source, "    static func value(", "public func showCommunityView(")
    destination.mkdir(exist_ok=True)
    result = destination / path.name
    result.write_text(code.replace("public ", ""))
    return [result]
