import re


url_helpers = "packages/TelegramLinks/Sources/TelegramLinks/URLHelpers.swift"
status_control = "packages/PremiumStatusUI/Sources/PremiumStatusUI/PremiumStatusControl.swift"
avatar_source = "packages/ShortPeerRow/Sources/ShortPeerRow/LoomPeerAvatars.swift"
title_layout = "packages/WebAppUI/Sources/WebAppUI/WebAppTitleLayout.swift"
extra_paths = [url_helpers, status_control, avatar_source, title_layout]


def member(source, declaration):
    start = re.search("^" + re.escape(declaration), source, re.MULTILINE).start()
    indent = re.match(r" *", declaration).group()
    end = source.index("\n" + indent + "}", start)
    return source[start:end + len(indent) + 2].replace("public ", "")


def fixture_sources(repo, source, files, destination):
    presenter = (source / "WebappBrowserLoomLibrary.swift").read_text()
    model = (source / "BrowserTabData.swift").read_text()
    control = (repo / status_control).read_text()
    avatars = (repo / avatar_source).read_text()
    start = presenter.index("    private func makeRecord(")
    ends = ["\n}\n\nfinal class WebappBrowserPageEntry", "\n}\n\nprivate final class", "\n}\n\nprivate func"]
    boundaries = [presenter.find(end, start) for end in ends]
    methods = presenter[start:min(index for index in boundaries if index >= 0)]
    prefix = re.search(r'    private static let prefix = "[^"]+"', avatars).group()
    parts = [
        "import AppKit\nimport LoomCore",
        "extension BrowserTabData.Data {", member(model, "        public var peer: EnginePeer?"), "}",
        "extension BrowserTabData {",
        *(member(model, declaration) for declaration in [
            "    public var titleText:", "    var contentTitle:", "    public var isLoading:",
        ] if declaration in model),
        member(model, "    public var peer: EnginePeer?"), "}",
        "enum PremiumStatusControl {", member(control, "    public static func hasControl("),
        member(control, "    public static func controlSize("), "}",
        "extension LoomPeerAvatars {", prefix, member(avatars, "    public static func name("), "}",
        member((repo / url_helpers).read_text(), "public func urlWithoutScheme("),
        "extension FixtureSession {", methods.replace("private func makeRecord(", "func makeRecord("), "}",
    ]
    destination.mkdir(exist_ok=True)
    path = destination / "BrowserPresenter.swift"
    path.write_text("\n".join(parts))
    return [path, repo / title_layout, source / "Strings+WebAppUI.swift"]
