import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
with tempfile.TemporaryDirectory(prefix='media-prefetch-') as directory:
    directory = Path(directory)
    (directory / 'Sources').mkdir()
    (directory / 'Tests').mkdir()
    (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "MediaDecodeXPC", platforms: [.macOS(.v10_13)], targets: [.target(name: "MediaDecodeXPC", path: "Sources"), .testTarget(name: "Tests", dependencies: ["MediaDecodeXPC"], path: "Tests")])\n')
    (directory / 'Sources/Error.swift').write_text('public enum MediaDecodeError: Error { case unavailable, rejected, interrupted, poisoned, invalidReply, busy, closed }\n')
    source = root / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodePrefetch.swift'
    if source.exists():
        (directory / 'Sources/Prefetch.swift').write_text(source.read_text())
    (directory / 'Tests/PrefetchTests.swift').write_text((root / 'packages/MediaDecodeXPC/Tests/MediaDecodeXPCTests/MediaDecodePrefetchTests.swift').read_text())
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-swift-cache')
    raise SystemExit(subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4'], env=env).returncode)
