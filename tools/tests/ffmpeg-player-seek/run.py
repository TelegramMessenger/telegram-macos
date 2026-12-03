import argparse
import json
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--source', type=Path, default=root / 'packages/TelegramMedia/Sources/MediaPlayer.swift')
args = parser.parse_args()
source = args.source.read_text()

def block(marker):
    start = source.index(marker)
    end = source.index('{', start) + 1
    depth = 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end].replace('fileprivate ', '').replace('private ', '').replace('public ', '')

types = '\n\n'.join(block(marker) for marker in [
    'private enum MediaPlayerPlaybackAction',
    'private final class MediaPlayerLoadedState',
    'private struct MediaPlayerSeekState',
    'private enum MediaPlayerState',
    'public enum MediaPlayerPlaybackStatus',
    'public struct MediaPlayerStatus',
])
methods = '\n\n'.join('    ' + block(marker) for marker in [
    'fileprivate func seek(timestamp: Double) {',
    'fileprivate func seek(timestamp: Double, action: MediaPlayerPlaybackAction)',
    'fileprivate func toggleSoundEnabled()',
    'fileprivate func continuePlayingWithoutSound()',
])
fixture = Path(__file__).with_name('SeekTests.swift').read_text().replace('__TYPES__', types).replace('__METHODS__', methods)
with tempfile.TemporaryDirectory(prefix='ffmpeg-player-seek-') as directory:
    directory = Path(directory)
    dependency = json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit'))
    (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "FFmpegPlayerSeek", platforms: [.macOS(.v10_15)], dependencies: [.package(path: '+dependency+')], targets: [.testTarget(name: "SeekTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])\n')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/SeekTests.swift').write_text(fixture)
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4']).returncode)
