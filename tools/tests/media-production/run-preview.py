import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/GalleryUI/Sources/GalleryUI/IsolatedMediaFramePreviewSource.swift').read_text()
for module in ['Postbox', 'TelegramCore']:
    source = source.replace(f'import {module}\n', '')
start = source.index('    convenience init(')
end = source.index('    deinit {', start)
source = source[:start] + source[end:]
with tempfile.TemporaryDirectory(prefix='media-preview-') as temporary:
    path = Path(temporary)
    (path / 'Tests').mkdir()
    media = root / 'packages/MediaDecodeXPC'
    signal = root / 'submodules/telegram-ios/submodules/SSignalKit'
    (path / 'Package.swift').write_text(f'// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "Preview", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "{media}"), .package(path: "{signal}")], targets: [.testTarget(name: "Tests", dependencies: [.product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"), .product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])\n')
    (path / 'Tests/Source.swift').write_text(source)
    (path / 'Tests/PreviewTests.swift').write_text(Path(__file__).with_name('PreviewTests.swift').read_text())
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-swift-cache')
    raise SystemExit(subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(path), '--disable-sandbox', '--jobs', '4'], env=env).returncode)
