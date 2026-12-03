from pathlib import Path
import json
import os
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[3]
source_path = 'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift'
source = subprocess.check_output(['git', 'show', 'HEAD:' + source_path], cwd=ROOT, text=True) if '--baseline' in sys.argv else (ROOT / source_path).read_text()
start = source.index('private func cachedScaledPhotoImage(') if 'private func cachedScaledPhotoImage(' in source else source.index('private func fetchCachedScaledImageRepresentation(')
implementation = source[start:source.index('private func fetchCachedVideoFirstFrameRepresentation(', start)]
implementation = (ROOT / 'packages/DocumentXPC/Sources/DocumentXPC/DocumentReceivedMedia.swift').read_text().replace('import Foundation\n', '') + '\n' + implementation
consumer = (ROOT / 'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/PhotoImages.swift').read_text().split('private func chatMessagePhotoThumbnailDatas(', 1)[1]
selection = consumer[consumer.index('        let size = CGSize(width: 160.0, height: 160.0)'):consumer.index('        let signal = maybeFullSize')]
implementation += 'private func replyPhotoThumbnail(account: Account, largestRepresentation: PhotoRepresentation, synchronousLoad: Bool = false) -> Signal<MediaResourceData, NoError> {\n' + selection + '\nreturn maybeFullSize\n}\n'
secret = (ROOT / 'submodules/telegram-ios/submodules/TelegramCore/Sources/SyncCore/SyncCore_CloudFileMediaResource.swift').read_text()
assert 'public final class SecretFileMediaResource: TelegramMediaResource {' in secret
protocol = (ROOT / 'submodules/telegram-ios/submodules/TelegramCore/Sources/SyncCore/SyncCore_TelegramMediaResource.swift').read_text()
assert 'public protocol TelegramMediaResource: MediaResource, PostboxCoding {' in protocol
output = Path('/private/tmp/docs-scaled-photo-tests')
(output / 'Tests').mkdir(parents=True, exist_ok=True)
(output / 'Tests/ScaledPhotoTests.swift').write_text(Path(__file__).with_name('ScaledPhotoTests.swift').read_text().replace('__IMPLEMENTATION__', implementation))
signal = json.dumps(str(ROOT / 'submodules/telegram-ios/submodules/SSignalKit'))
(output / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "ScaledPhotoImport", platforms: [.macOS(.v10_13)], dependencies: [.package(path: ' + signal + ')], targets: [.testTarget(name: "ScaledPhotoTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])\n')
env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/private/tmp/docs-scaled-photo-clang', SWIFTPM_MODULECACHE_OVERRIDE='/private/tmp/docs-scaled-photo-clang')
raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(output), '--disable-sandbox', '--jobs', '4'], env=env).returncode)
