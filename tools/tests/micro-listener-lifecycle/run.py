import argparse
import json
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--source', type=Path, default=root / 'packages/CallsUI/Sources/CallsUI/MicroListenerController.swift')
args = parser.parse_args()
fixture_imports = {'import TelegramMedia', 'import TelegramMediaUtils', 'import SystemPermissions'}
source = '\n'.join(line for line in args.source.read_text().splitlines() if line.strip() not in fixture_imports)
fixture = Path(__file__).with_name('ListenerTests.swift').read_text()
with tempfile.TemporaryDirectory(prefix='micro-listener-lifecycle-') as directory:
    directory = Path(directory)
    dependency = json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit'))
    (directory / 'Package.swift').write_text(f'''// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "MicroListenerLifecycle",
    platforms: [.macOS(.v10_15)],
    dependencies: [.package(path: {dependency})],
    targets: [.testTarget(name: "ListenerTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")]
)
''')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/ListenerTests.swift').write_text(source + '\n\n' + fixture)
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4']).returncode)
