import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[3]
source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedMediaInput.swift').read_text().split('public func isolatedMediaThumbnail', 1)[1]
routing = (ROOT / 'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift').read_text().split('private func requiresIsolatedVideoThumbnail', 1)[1].split('private func isolatedThumbnailRepresentation', 1)[0]
program = Path(__file__).with_name('ThumbnailLifecycleTests.swift').read_text().replace('THUMBNAIL_IMPLEMENTATION', 'public func isolatedMediaThumbnail' + source).replace('ROUTING_IMPLEMENTATION', 'private func requiresIsolatedVideoThumbnail' + routing)
with tempfile.TemporaryDirectory(prefix='media-thumbnail-') as directory:
    directory = Path(directory)
    (directory / 'Tests').mkdir()
    (directory / 'Tests/Tests.swift').write_text(program)
    (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "ThumbnailTests", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "' + str(ROOT / 'submodules/telegram-ios/submodules/SSignalKit') + '")], targets: [.testTarget(name: "Tests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])\n')
    environment = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-p2-clang', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-p2-clang')
    result = subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4'], env=environment)
    raise SystemExit(result.returncode)
