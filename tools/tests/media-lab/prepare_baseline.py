import hashlib
import json
import re
from pathlib import Path
import shutil
import subprocess
import sys


BETA = "8c4109ea0"
THUMBNAIL_BETA = "2e2f1ee125122923c72ff9916c646e0ddf0daff6"
PLAYER_FILES = (
    "SoftwareVideoSource.swift", "FFMpegMediaVideoFrameDecoder.swift", "FFMpegAudioFrameDecoder.swift",
    "MediaTrackFrame.swift", "MediaTrackDecodableFrame.swift", "MediaTrackFrameDecoder.swift",
    "FFMpegMediaFrameSourceContextHelpers.swift", "FFMpegMediaPassthroughVideoFrameDecoder.swift",
)


def git_bytes(repo, revision, source):
    return subprocess.check_output(["git", "-C", str(repo), "show", f"{revision}:{source}"])


def prepare(repo, output):
    media = repo / "submodules/telegram-ios"
    entry = subprocess.check_output(["git", "-C", str(repo), "ls-tree", BETA, "submodules/telegram-ios"], text=True)
    revision = entry.split()[2]
    sources = {f"Sources/MediaLabBeta/{name}": f"submodules/MediaPlayer/Sources/{name}" for name in PLAYER_FILES}
    for name in ("MediaBoxFileCipher.swift", "MediaBoxContent.swift"):
        sources[f"Sources/Postbox/{name}"] = f"submodules/Postbox/Sources/{name}"
    for module in ("FFMpegBinding", "YuvConversion"):
        paths = subprocess.check_output(["git", "-C", str(media), "ls-tree", "-r", "--name-only", revision, f"submodules/{module}"], text=True).splitlines()
        for source in paths:
            relative = Path(source).relative_to(f"submodules/{module}")
            if relative.parts[0] in ("Sources", "Public", "PublicHeaders") and relative.suffix in (".m", ".h", ".c"):
                sources[f"Sources/{module}/{relative}"] = source
    hashes = {}
    for destination, source in sources.items():
        data = git_bytes(media, revision, source)
        target = output / destination
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        hashes[destination] = hashlib.sha256(data).hexdigest()
    support = Path(__file__).with_name("baseline-support")
    for path in support.glob("*.swift"):
        target = output / "Sources" / path.stem / "Support.swift"
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(path, target)
    asset = git_bytes(repo, THUMBNAIL_BETA, 'packages/TelegramMedia/Sources/MediaBoxAsset.swift')
    (output / 'Sources/MediaLabBeta/MediaBoxAsset.swift').write_bytes(asset)
    system = git_bytes(repo, THUMBNAIL_BETA, 'packages/TGUIKit/Sources/System.swift').decode()
    link = 'public func link(' + system.split('public func link(', 1)[1].split('public func copyToTemp(', 1)[0]
    (output / 'Sources/TGUIKit/Link.swift').write_text('import Foundation\npublic extension String { var nsstring: NSString { self as NSString }; var length: Int { utf16.count } }\n' + link)
    thumbnails = git_bytes(repo, THUMBNAIL_BETA, 'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift').decode()
    decode = thumbnails.split('private func fetchCachedVideoFirstFrameRepresentation(account: Account, resource: MediaResource, resourceData:', 1)[1]
    decode = '            let asset =' + decode.split('            let asset =', 1)[1].split('            var randomId:', 1)[0]
    (output / 'Sources/MediaLabBeta/Thumbnail.swift').write_text('import Foundation\nimport AVFoundation\npublic func mediaLabBetaThumbnail(path: String) throws -> CGImage {\nlet resourceData = (storagePath: path, unused: 0)\n' + decode + 'return fullSizeImage\n}\n')
    export = git_bytes(repo, BETA, 'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditVideoExport.swift')
    (output / 'baseline-EditVideoExport.swift').write_bytes(export)
    prefix = export.decode().split('    public static func export(_ spec: EditVideoRenderSpec, to url: URL)', 1)[0] + '}\n'
    prefix = prefix.replace('import SwiftSignalKit\n', '').replace('import Localization\n', '').replace('import TelegramMediaUtils\n', '')
    (output / 'Sources/MediaLabBetaExport/Original.swift').write_text(prefix)
    names = sorted(set(re.findall(r'strings\(\)\.(\w+)', prefix)))
    localization = 'struct MediaLabExportStrings {\n' + ''.join(f'let {name} = "{name}"\n' for name in names) + '}\nfunc strings() -> MediaLabExportStrings { MediaLabExportStrings() }\n'
    (output / 'Sources/MediaLabBetaExport/Localization.swift').write_text(localization)
    include = str(repo / "core-xprojects/FFmpeg/build/ffmpeg/include")
    manifest = '''// swift-tools-version:5.5
import PackageDescription
let package = Package(name: "MediaLabBeta", platforms: [.macOS(.v10_13)], products: [.library(name: "MediaLabBeta", targets: ["MediaLabBeta"]), .library(name: "MediaLabBetaExport", targets: ["MediaLabBetaExport"]), .library(name: "MediaLabPostbox", targets: ["Postbox"])], targets: [
    .target(name: "MediaLabBetaExport"),
    .target(name: "SwiftSignalKit"),
    .target(name: "TGUIKit"),
    .target(name: "Postbox"),
    .target(name: "FFMpegBinding", path: "Sources/FFMpegBinding", publicHeadersPath: "Public", cSettings: [.headerSearchPath("Public"), .unsafeFlags(["-I" + INCLUDE])]),
    .target(name: "YuvConversion", path: "Sources/YuvConversion", publicHeadersPath: "PublicHeaders", cSettings: [.headerSearchPath("PublicHeaders")]),
    .target(name: "MediaLabBeta", dependencies: ["FFMpegBinding", "YuvConversion", "Postbox", "SwiftSignalKit", "TGUIKit"], linkerSettings: [.linkedFramework("Accelerate"), .linkedFramework("AppKit"), .linkedFramework("CoreMedia"), .linkedFramework("CoreVideo")])
])
'''.replace("INCLUDE", json.dumps(include))
    (output / "Package.swift").write_text(manifest)
    result = {"thumbnail_beta_revision": THUMBNAIL_BETA, "thumbnail_decode_sha256": hashlib.sha256(decode.encode()).hexdigest(), "thumbnail_asset_sha256": hashlib.sha256(asset).hexdigest(), "beta_revision": BETA, "media_revision": revision, "source_sha256": hashes, "sources": sources, "export_source_sha256": hashlib.sha256(export).hexdigest(), "export_prefix_sha256": hashlib.sha256(prefix.encode()).hexdigest()}
    (output / "baseline-provenance.json").write_text(json.dumps(result, indent=2) + "\n")
    return result


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("Usage: prepare_baseline.py REPO OUTPUT")
    prepare(*map(Path, sys.argv[1:]))
