import argparse
import json
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--source', type=Path, default=root / 'packages/MediaRecorderUI/Sources/MediaRecorderUI/VideoRecorderPipeline.swift')
args = parser.parse_args()
source = args.source.read_text()

def block(marker):
    if marker not in source:
        return ''
    start = source.index(marker)
    end = source.index('{', start) + 1
    depth = 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return '    ' + source[start:end].replace('private ', '').replace('public ', '')

methods = '\n\n'.join(block(marker) for marker in [
    'public func movieRecorderDidFinishPreparing',
    'public func movieRecorder(_ recorder: TGVideoCameraMovieRecorder!, didFailWithError',
    'public func movieRecorderDidFinishRecording',
    'private var currentSegmentDuration',
    'private func configureRecorderTracks',
    'private func finishSegment',
    'public func pause()',
    'public func resume()',
    'private func finishWithComposedResult',
    'private func removeUnlessSent',
    'private func clearComposedURL',
    'private func composedRecording',
    'public func stop()',
    'public func dispose()',
])
helper = (root / 'packages/MediaRecorderUI/Sources/MediaRecorderUI/RecordingVideoComposition.swift').read_text()
helpers = '\n'.join(line for line in helper.splitlines() if not line.startswith('import '))
fixture = Path(__file__).with_name('PauseStopTests.swift').read_text().replace('__HELPERS__', helpers).replace('__METHODS__', methods)
with tempfile.TemporaryDirectory(prefix='recording-pause-stop-') as directory:
    directory = Path(directory)
    dependency = json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit'))
    (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "RecordingPauseStop", platforms: [.macOS(.v10_15)], dependencies: [.package(path: '+dependency+')], targets: [.testTarget(name: "PauseStopTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])\n')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/PauseStopTests.swift').write_text(fixture)
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4']).returncode)
