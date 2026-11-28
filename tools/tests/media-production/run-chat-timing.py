import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/ChatUI/Tests/ChatUITests/ChatHLSFragmentTimingTests.swift').read_text()
source = source.replace('import TelegramMediaPlayer', 'import MediaLabBeta')
source = source.replace('URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../submodules/', 'URL(fileURLWithPath: "' + str(root) + '").appendingPathComponent("submodules/')
with tempfile.TemporaryDirectory(prefix='media-chat-timing-') as temporary:
    path = Path(temporary)
    (path / 'Tests').mkdir()
    subprocess.run(['python3', str(root / 'tools/tests/media-lab/prepare_baseline.py'), str(root), str(path / 'baseline')], check=True)
    (path / 'Tests/TimingTests.swift').write_text(source)
    (path / 'Package.swift').write_text(f'''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "ChatTiming", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "{root / 'packages/MediaDecodeXPC'}"), .package(path: "{root / 'packages/HLSPlayback'}"), .package(name: "MediaLabBeta", path: "{path / 'baseline'}")], targets: [.testTarget(name: "Tests", dependencies: [.product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"), .product(name: "MediaDecodeServer", package: "MediaDecodeXPC"), .product(name: "HLSPlayback", package: "HLSPlayback"), .product(name: "MediaLabBeta", package: "MediaLabBeta")], path: "Tests")])
''')
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-swift-cache')
    env.pop('MEDIA_LAB_BASELINE_PACKAGE', None)
    raise SystemExit(subprocess.run(['swift', 'test', '-c', 'release', '--build-system', 'native', '--package-path', str(path), '--disable-sandbox', '--jobs', '4'], env=env).returncode)
