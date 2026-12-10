import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedMediaInput.swift').read_text()
source = source[source.index('public func isolatedMediaPreparedImage'):source.index('public func isolatedMediaThumbnail')]
with tempfile.TemporaryDirectory(prefix='media-images-') as directory:
    directory = Path(directory)
    (directory / 'Sources').mkdir()
    (directory / 'Tests').mkdir()
    package = root / 'packages/MediaDecodeXPC'
    (directory / 'Package.swift').write_text(f'// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "MediaImages", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "{package}")], targets: [.target(name: "MediaImages", dependencies: [.product(name: "MediaDecodeXPC", package: "MediaDecodeXPC")], path: "Sources"), .testTarget(name: "Tests", dependencies: ["MediaImages"], path: "Tests")])\n')
    (directory / 'Sources/Images.swift').write_text('import Foundation\nimport CoreMedia\nimport CoreVideo\nimport CoreImage\nimport MediaDecodeXPC\n' + source)
    (directory / 'Tests/ImagesTests.swift').write_text((Path(__file__).with_name('ImagesTests.swift')).read_text())
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-swift-cache')
    raise SystemExit(subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4'], env=env).returncode)
