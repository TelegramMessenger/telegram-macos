import re

peer_display = "packages/TelegramUtils/Sources/TelegramUtils/PeerDisplay.swift"
peer_strings = "packages/TelegramUtils/Sources/TelegramUtils/Strings+TelegramUtils.swift"
extra_paths = [peer_display, peer_strings]


def fixture_sources(repo, source, files, destination):
    library, controller = [(source / name).read_text() for name in files]
    state = re.search(r"state: (\[.*\]),\n", controller)[1].replace("source == .read", "readTime")
    swift = re.sub(r"^import (TGUIKit|TelegramContext|TelegramCore)\n", "", library, flags=re.M)
    swift += "\nfunc peerState(_ peer: EnginePeer, readTime: Bool) -> [String: Value] {\n    return " + state + "\n}\n"
    if "compactDisplayTitle" in state:
        display = (repo / peer_display).read_text()
        properties = ["displayTitle", "compactDisplayTitle"]
        swift += "\nextension Peer {\n"
        for name in properties:
            swift += re.search(r"    public var " + name + r": String \{\n.*?\n    \}", display, re.S)[0].replace("L.", "PeerStrings.") + "\n"
        swift += "}\n"
        strings = (repo / peer_strings).read_text()
        swift += "enum PeerStrings {\n"
        for namespace, key in [("chatList", "authorHidden"), ("peer", "deletedUser")]:
            declaration = re.search(r"        static var " + key + r": String .*", strings)[0]
            swift += "    enum " + namespace + " {\n" + declaration + "\n    }\n"
        swift += "}\n"
        swift = "import Localization\n" + swift
    destination.mkdir(parents=True, exist_ok=True)
    path = destination / "PrivacyPresenter.swift"
    path.write_text(swift)
    return [path]
