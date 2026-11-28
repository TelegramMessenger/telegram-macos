from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/TelegramMedia/Sources/ChunkMediaPlayerV2.swift').read_text()
if 'IsolatedChunkMediaDataReader' not in source:
    from beta_scope import verify_beta
    verify_beta('packages/TelegramMedia/Sources/ChunkMediaPlayerV2.swift')
    raise SystemExit(0)

def block(marker):
    start = source.index(marker)
    end = source.index('{', start) + 1
    depth = 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end].replace('private ', '')

methods = '\n'.join(block(marker) for marker in ['private static func sampleBufferForImmediateDisplay(', 'private static func fillRendererBuffer(', 'private static func normalizeAudioSampleBuffer('])
data = block('private final class LoadedPartsMediaData')
fail = block('private func failPlayback(') if 'private func failPlayback(' in source else 'func failPlayback(seekId: Int) {}'
program = Path(__file__).with_name('ChunkFailureTests.swift').read_text().replace('__METHODS__', methods).replace('__DATA__', data).replace('__TIMING__', block('private struct AudioBufferTimingState')).replace('__FAIL__', fail)
with tempfile.TemporaryDirectory(prefix='media-chunk-failure-') as directory:
    directory = Path(directory)
    (directory / 'Tests').mkdir()
    (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "ChunkFailure", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "' + str(root / 'submodules/telegram-ios/submodules/SSignalKit') + '")], targets: [.testTarget(name: "Tests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])')
    (directory / 'Tests/Tests.swift').write_text(program)
    environment = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-h2-clang', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-h2-clang')
    raise SystemExit(subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4'], env=environment).returncode)
