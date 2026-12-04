import re

extra_paths = [
    "packages/PrivateCallScreen/Sources/PeerCallLogic.swift",
    "packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift",
    "packages/PrivateCallScreen/Sources/PeerCallVideoLoomLibrary.swift",
]


def fixture_sources(repo, source, files, destination):
    path = source / files[0]
    swift = path.read_text()
    logic, appkit, video = [(repo / name).read_text() for name in extra_paths]

    def methods(text, pattern):
        return "\n".join(re.findall(r"^    " + pattern + r"\(.*?^    }$", text, re.M | re.S))

    record = methods(swift, r"(?:private |fileprivate )?static func (?:actionId|actionImageKey|record|participantsRecord|textSize|secretKeyInfo)")
    record = record.replace("private static func record(", "static func record(").replace("CFAbsoluteTimeGetCurrent()", "10000.0")
    tooltip_cases = logic[logic.index("enum PeerCallMicroTooltip:"):logic.index("struct PeerCallActionSpec:")]
    tooltips = re.search(r"^func peerCallMicroTooltips\(.*?^}$", logic, re.M | re.S).group()
    formatting = re.findall(r'^        libraries\.implement\("peerCallChrome\.(?:duration|secretKeyInfo)"\).*?^        }$', swift, re.M | re.S)
    destination.mkdir(exist_ok=True)
    result = destination / path.name
    result.write_text("import AppKit\nimport LoomCore\nimport LoomUI\nimport LoomTelegram\nimport Strings\n"
                      + tooltip_cases + tooltips + "\nextension NSAttributedString {\n" + methods(appkit, "func detectBold") + "\n}\n"
                      + "extension NSMutableAttributedString {\n" + methods(appkit, "(?:private )?func (?:detectBoldColorInString|removeBoldMarkers)") + "\n}\n"
                      + "enum PeerCallChromeLoomLibrary {\n" + record
                      + "\n    static func installFormatting(_ libraries: LoomLibraries) {\n"
                      + "\n".join(formatting) + "\n    }\n}\n")
    video = re.sub(r"^    (?:static )?func (?:control|transition)\(.*?^    }\n", "",
                   video[video.index("final class PeerCallVideoLoomLibrary {"):], flags=re.M | re.S)
    sizing = "\n".join(re.findall(r"^func peerCallSmallVideoSize\(.*?^}$", logic, re.M | re.S))
    video_result = destination / "PeerCallVideoLoomLibrary.swift"
    video_result.write_text("import AppKit\nimport LoomCore\nimport SwiftSignalKit\n"
                            + sizing + "\nextension CGSize {\n" + methods(appkit, "func aspectFitted") + "\n}\n"
                            + video)
    return [result, video_result, source / "Strings+PrivateCallScreen.swift"]
