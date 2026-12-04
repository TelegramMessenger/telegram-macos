from pathlib import Path
from textwrap import dedent


extra_paths = [
    "packages/AffiliateUI/Sources/AffiliateUI/Affiliate_ProgramPreview.swift",
    "packages/ShortPeerRow/Sources/ShortPeerRow/LoomPeerAvatars.swift",
]

factories = {
    "affiliate.program": "affiliateProgramExamples",
    "affiliate.link": "affiliateLinkExamples",
    "affiliate.programs": "affiliateProgramsExamples",
}


def section(text, start, *ends):
    begin = text.index(start)
    return text[begin:min(text.index(end, begin) for end in ends if end in text[begin:])]


def fixture_sources(repo, source, files, destination):
    preview, link, programs = [(source / file).read_text() for file in files]
    model, avatars = [(repo / path).read_text() for path in extra_paths]
    ios = Path(__file__).resolve().parents[3] / "submodules/telegram-ios"
    stars = (ios / "submodules/TelegramCore/Sources/TelegramEngine/Payments/Stars.swift").read_text()
    preview_data = section(preview, "            let bot = ", "            })")
    preview_data = "\n".join(line for line in preview_data.splitlines() if "let disposable =" not in line)
    preview_data = preview_data.replace("                let peer = enginePeer?._asPeer()", "            let peer = enginePeer?._asPeer()")
    link_functions = section(link, '        libraries.implement("affiliateLink.displayLink")', '        return (libraries, avatars)')
    result = destination / "AffiliateSources.swift"
    destination.mkdir(parents=True, exist_ok=True)
    result.write_text("\n".join([
        "import Foundation\nimport LoomCore\nimport LoomTelegram",
        "public struct StarsAmount: Equatable {",
        section(stars, "    public static let zero", "    public init(flatBuffersObject:"),
        section(stars, "    public var stringValue: String", "    public var description: String"),
        "}",
        "struct LoomPeerAvatars {",
        next(line for line in avatars.splitlines() if "private static let prefix =" in line),
        section(avatars, "    public static func name(", "    public static func stackName("),
        "    func update(_ peers: [Peer]) {}",
        "}",
        section(model, "public struct AffiliateProgram", "extension AffiliateProgram"),
        "public func affiliatePreview(_ program: AffiliateProgram, target: EnginePeer?) -> LoomLibraries {",
        "    let libraries = LoomLibraries([LoomTelegramLibraries.affiliateProgram])",
        "    let avatars = LoomPeerAvatars()",
        '    libraries.implementSource("affiliateProgram.programPreview") { _, _, update in',
        "        let enginePeer = target",
        dedent(preview_data).rstrip(),
        "        return {}",
        "    }",
        "    return libraries",
        "}",
        "public enum AffiliateLinkFixture {",
        section(link, "    static func state(", "    static func make(").replace("    static", "    public static", 1),
        section(link, "    private static func identifier(", "\n}\n"),
        "    public static func library(initial: EnginePeer?, choices: [EnginePeer]) -> LoomLibraries {",
        "        let libraries = LoomLibraries([LoomTelegramLibraries.affiliateLink])",
        '        libraries.implementSource("affiliateLink.recipients") { _, _, update in',
        "            update(recipients(initial: initial, choices: choices))",
        "            return {}",
        "        }",
        link_functions,
        "        return libraries",
        "    }",
        "}",
        "public enum AffiliateProgramsFixture {",
        section(programs, "    private final class Programs", "    static func make("),
        section(programs, "    private static func record(", "    private static func avatarSource("),
        "    public static func library(connected: [AffiliateProgram], suggested: [String: [AffiliateProgram]], hidden: Set<PeerId>) -> LoomLibraries {",
        "        let programs = Programs()",
        "        programs.connected = connected",
        "        programs.suggested = suggested",
        "        let libraries = LoomLibraries([LoomTelegramLibraries.affiliate])",
        '        libraries.implementSource("affiliate.programs") { _, _, update in',
        "            programs.update(update, avatars: nil, visibility: HiddenChatsVisibility(hidden: hidden))",
        "            return {}",
        "        }",
        "        return libraries",
        "    }",
        "}",
    ]))
    return [result]
