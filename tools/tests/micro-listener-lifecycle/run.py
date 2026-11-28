import argparse
import json
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--source', type=Path, default=root / 'packages/CallsUI/Sources/CallsUI/MicroListenerController.swift')
args = parser.parse_args()
source = args.source.read_text()
source = source[source.index('private final class MicroListenerContextObject'):source.index('public final class MicroListenerContext {')]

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
    'public init(queue: Queue',
    'deinit {',
    'public func pause()',
    'public func resume(',
    'public func stop()',
    'private func tearDownAudioUnit()',
])
fixture = Path(__file__).with_name('ListenerTests.swift').read_text().replace('__METHODS__', methods)
with tempfile.TemporaryDirectory(prefix='micro-listener-lifecycle-') as directory:
    directory = Path(directory)
    dependency = json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit'))
    (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "MicroListenerLifecycle", platforms: [.macOS(.v10_15)], dependencies: [.package(path: '+dependency+')], targets: [.testTarget(name: "ListenerTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])\n')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/ListenerTests.swift').write_text(fixture)
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4']).returncode)
