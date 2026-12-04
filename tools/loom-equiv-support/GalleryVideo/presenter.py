import re


avatars = "packages/ShortPeerRow/Sources/ShortPeerRow/LoomPeerAvatars.swift"
extra_paths = [avatars]


def section(text, start, *ends):
    first = text.index(start)
    return text[first:min(text.index(end, first) for end in ends if end in text[first:])]


def declaration(text, name):
    match = re.search(r"^    (?:(?:public|private|static) )*func " + name + r"\b", text, re.M)
    if not match:
        return ""
    end = text.index("\n    }", match.end()) + len("\n    }")
    return text[match.start():end] + "\n"


def fixture_sources(repo, source, files, destination):
    library, clock, player = (source / file for file in files)
    text = library.read_text()
    init = section(text, "        let clockLabels =", "        self.state =", "        bufferingIndicatorDisposable.set(")
    indicator_type = re.search(r"let bufferingIndicatorPromise = Promise<(\w+)>", text).group(1)
    subscription = section(text, "        bufferingIndicatorDisposable.set(", "\n    }")
    init = init.replace("theme.icons.videoPlayerVolume.backingSize.width", "22")
    scrub = text.split('libraries.implementAction("galleryVideo.scrub") { [self] args, _ in', 1)[1].split("\n        }\n", 1)[0]
    methods = "".join(declaration(text, name) for name in [
        "optionsPatch", "imageSize", "qualityIconSizes", "refreshOptions", "updatePreviewFrame", "hidePreview",
        "setStatus", "publishBufferingSample", "setIsStreamable", "setControlsHidden", "setAd", "currentControlsWidth", "currentAdWidth", "setViewportSize", "setPipMode",
        "measureAdHeight", "measureAdText", "spans", "adRuns",
    ])
    methods = methods.replace("Date().timeIntervalSince1970", "100.0").replace("NSImage(named:", "qualityAsset(named:")
    quality = ""
    if "roundToStandardQuality(" in methods:
        quality = section(player.read_text(), "public func roundToStandardQuality(", "\n}") + "\n}"
    avatar_name = ""
    if "LoomPeerAvatars.name(" in methods:
        avatar = (repo / avatars).read_text()
        prefix = section(avatar, "    private static let prefix =", "\n")
        avatar_name = "enum LoomPeerAvatars {\n" + prefix + "\n" + declaration(avatar, "name") + "}"

    generated = f"""import AppKit
import LoomCore
import SwiftSignalKit

typealias IndicatorSample = {indicator_type}

{quality}
{avatar_name}

extension VideoFixture {{
    func initialize() {{
{init}{subscription}
    }}
    func scrub(_ args: [Value]) {{
{scrub}
    }}
{methods}}}
"""
    destination.mkdir(exist_ok=True)
    path = destination / library.name
    path.write_text(generated)
    return [path, clock]
