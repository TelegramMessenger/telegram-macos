extra_paths = [
    "packages/PremiumStatusUI/Sources/PremiumStatusUI/PremiumStatusControl.swift",
    "packages/PremiumStatusUI/Sources/PremiumStatusUI/Strings+PremiumStatusUI.swift",
    "packages/ShortPeerRow/Sources/ShortPeerRow/LoomPeerAvatars.swift",
    "packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift",
    "packages/SelectPeersUI/Sources/SelectPeersUI/SelectPeersController.swift",
]


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    controls, strings, avatars_file, native_file, controller_file = [repo / path for path in extra_paths]
    avatars = avatars_file.read_text()
    native = native_file.read_text()
    controller = controller_file.read_text()
    legacy_marks = "    private struct PeerMarks" in library

    def section(text, start, *ends):
        begin = text.index(start)
        return text[begin:min(text.index(end, begin) for end in ends if end in text[begin:])]

    def member(text, name, indent="    "):
        start = text.index(name)
        end = text.index("\n" + indent + "}", start) + len(indent) + 2
        return text[start:end].replace("public static func", "static func") + "\n"

    code = "import AppKit\nimport LoomCore\nimport LoomTelegram\n"
    code += section(native, "public extension Formatter {\n    static let withSeparator", "public extension String {")
    code += "extension CGImage {\n"
    for name in ["var backingSize:NSSize", "var systemSize:NSSize", "var scale:CGFloat"]:
        code += member(native, name)
    code += "}\n"
    code += "enum LoomPeerAvatars {\n"
    for prefix in ["prefix", "lookPrefix"]:
        code += next(line for line in avatars.splitlines() if "static let " + prefix + " =" in line) + "\n"
    for name in ["name(", "savedLookName("]:
        code += member(avatars, "public static func " + name)
    code += "}\n"
    if legacy_marks:
        code += "enum PremiumStatusControl {\n"
        for name in ["hasControl(", "controlSize(", "accessibilityTrustLabel("]:
            code += member(controls.read_text(), "public static func " + name).replace("L.voiceOver.", "PremiumStrings.voiceOver.")
        code += "}\n"
    code += "extension SelectPeerEntry {\n"
    code += member(controller, "public var index:Int32").replace("public var", "var")
    code += member(controller, "public static func <(lhs:SelectPeerEntry")
    code += "}\nextension Int {\n" + member(native.split("public extension Int {", 1)[-1], "    var separatedNumber: String") + "}\n"
    code += "extension SelectPeerValue {\n"
    for name in ["public func status(_ account:", "func presenceStatus(_ account:"]:
        if name in controller:
            code += member(controller, name).replace("public func", "func")
    code += "}\nenum SelectPeersLoomLibrary {\n"
    if legacy_marks:
        code += section(library, "    private struct PeerMarks", "    private static func attributedSpans", "    private static func hexColor")
    for name in ["    private static func attributedSpans", "    private static func hexColor"]:
        code += member(library, name)
    code += """
    static func flippedVertically(_ image: CGImage) -> CGImage { image }
    final class Session: FixtureSession {
"""
    code += section(library, "        func initialRecord(", "        func confirm(", "        func showContextMenu(")
    code += "    }\n    static func formatters() -> LoomLibraries {\n        let libraries = LoomLibraries([LoomTelegramLibraries.selectPeers])\n"
    code += section(library, '        libraries.implement("selectPeers.', "        return (libraries, avatars)") if '        libraries.implement("selectPeers.' in library else ""
    code += "        return libraries\n    }\n}\n"
    destination.mkdir(exist_ok=True)
    path = destination / files[0]
    path.write_text(code)
    sources = [path, source / "Strings+SelectPeersUI.swift"]
    if legacy_marks:
        premium_strings = destination / strings.name
        premium_strings.write_text(strings.read_text().replace("enum L {", "enum PremiumStrings {"))
        sources.append(premium_strings)
    return sources
