from pathlib import Path
import json
import os
import subprocess
import tempfile
import sys

root = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(root / 'tools/tests'))
from document_phase_one_sources import deferred_repository
root = deferred_repository(root)
def read(path):
    return subprocess.check_output(['git', 'show', 'HEAD:' + path], cwd=root, text=True) if '--baseline' in sys.argv else (root / path).read_text()
source = read('packages/TelegramMediaUtils/Sources/TelegramMediaUtils/WallpaperCache.swift')
if 'func wallpaperImage(' in source:
    helper = source[source.index('func wallpaperImage('):source.index('public func moveWallpaperToCache(')]
else:
    helper = 'func wallpaperImage(_ data: Data) -> Signal<NSImage?, NoError> { .single(NSImage(data: data)) }\n'
implementation = source[source.index('public func imageWithEightBitChannels('):].replace('public func ', 'func ')
fetch = read('packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift')
pattern = fetch[fetch.index('private func fetchCachedPatternWallpaperMaskRepresentation('):fetch.index('private func accountRecordIdPathName(')]
blur = fetch[fetch.index('private func fetchCachedBlurredWallpaperRepresentation('):fetch.index('private func fetchCachedSlotRepresentation(')]
preview = read('packages/WallpaperUI/Sources/WallpaperUI/WallpaperPreviewController.swift')
if 'private func wallpaperCropSource(' in preview:
    crop = preview[preview.index('private func wallpaperCropSource('):preview.index('private func cropWallpaperIfNeeded(')]
else:
    crop = 'func wallpaperCropSource(_ wallpaper: Wallpaper, account: Account) -> Signal<NSImage?, NoError> { .single(MediaBoxContent.read(path: account.postbox.path).flatMap { NSImage(data: $0) }) }'
fixture = Path(__file__).with_name('WallpaperTests.swift').read_text().replace('__IMPLEMENTATION__', helper.replace('public func ', 'func ') + implementation + pattern + blur + crop)
with tempfile.TemporaryDirectory(prefix='docs-wallpaper-') as directory:
    directory = Path(directory)
    document = json.dumps(str(root / 'packages/DocumentXPC'))
    signal = json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit'))
    (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "WallpaperImport", platforms: [.macOS(.v10_13)], dependencies: [.package(path: ' + signal + '), .package(path: ' + document + ')], targets: [.testTarget(name: "WallpaperTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit"), .product(name: "DocumentXPC", package: "DocumentXPC")], path: "Tests")])\n')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/WallpaperTests.swift').write_text(fixture)
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/private/tmp/docs-d3-clang')
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4', '--scratch-path', '/private/tmp/docs-d3-wallpaper-build'], env=env).returncode)
