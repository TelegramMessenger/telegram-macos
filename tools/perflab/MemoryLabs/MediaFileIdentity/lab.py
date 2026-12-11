import argparse
import hashlib
import subprocess
import tempfile
from pathlib import Path


lab = Path(__file__).resolve().parent
repo = lab.parents[3]
client = repo / "packages/MediaDecodeXPC/Sources/MediaDecodeXPC"
postbox = repo / "submodules/telegram-ios/submodules/Postbox/Sources"


def build(binary):
    with tempfile.TemporaryDirectory() as temp:
        directory = Path(temp)
        input_source = (repo / "packages/LottiePlayer/Sources/LottiePlayer/IsolatedMediaInput.swift").read_text()
        start = input_source.index("public final class IsolatedMediaFileInput")
        end = input_source.index("final class IsolatedMediaThumbnailInput")
        (directory / "Input.swift").write_text("import Foundation\nimport Darwin\nimport CommonCrypto\n" + input_source[start:end])
        protocol = (client / "MediaDecodeProtocol.swift").read_text()
        start = protocol.index("@objc public protocol MediaDecodeInputXPC")
        end = protocol.index("public protocol MediaDecodeInputLifecycle")
        (directory / "Protocol.swift").write_text("import Foundation\n" + protocol[start:end])
        content = (postbox / "MediaBoxContent.swift").read_text()
        end = content.index("    public static func read(path:")
        (directory / "Content.swift").write_text(content[:end] + "}\n")
        subprocess.run([
            "swiftc", "-O", "-whole-module-optimization", lab / "main.swift", *sorted(directory.glob("*.swift")),
            client / "MediaDecodeOpenCancellation.swift", postbox / "MediaBoxFileCipher.swift",
            postbox / "FileSize.swift", postbox / "PostboxLogging.swift", "-o", binary
        ], check=True)


def prepare(binary, directory):
    directory.mkdir()
    def write(suite, inputs, copies):
        plain = directory / "plain" / suite
        plain.mkdir(parents=True)
        index = 0
        for data in inputs:
            digest = hashlib.sha256(data).hexdigest()
            for _ in range(copies):
                (plain / f"{index:04d}-{len(data)}-{digest}").write_bytes(data)
                index += 1
        encrypted = directory / "encrypted" / suite
        encrypted.mkdir(parents=True)
        subprocess.run([binary, "encrypt", plain, encrypted], check=True)

    clips = sorted((repo / "Resources/notifies").glob("*.m4a"))
    clips += sorted((repo / "tools/tests/video-playback/fixtures").glob("*.mp4"))
    if not clips:
        raise ValueError("no small media fixtures found")
    write("small", (clip.read_bytes() for clip in clips), 24)
    limit = 512 * 1024
    payload = bytes(range(251)) * (2 * limit // 251 + 2)
    write("boundary", (payload[:size] for size in [0, 1, limit - 1, limit, limit + 1, 2 * limit + 1]), 1)
    write("large", [payload], 72)


parser = argparse.ArgumentParser()
actions = parser.add_subparsers(dest="action", required=True)
actions.add_parser("build").add_argument("binary", type=Path)
fixtures = actions.add_parser("prepare")
fixtures.add_argument("binary", type=Path)
fixtures.add_argument("directory", type=Path)
args = parser.parse_args()
if args.action == "build":
    build(args.binary.resolve())
else:
    prepare(args.binary.resolve(), args.directory.resolve())
