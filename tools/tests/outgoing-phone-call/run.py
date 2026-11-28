import argparse
import json
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--revision')
args = parser.parse_args()
path = 'packages/CallsUI/Sources/CallsUI/PCallLaunch.swift'
source = subprocess.check_output(['git', 'show', f'{args.revision}:{path}'], cwd=root, text=True) if args.revision else (root / path).read_text()
start = source.index('        if microAccess {\n') + len('        if microAccess {\n')
end = source.index('\n        } else {\n            if let alertWindow', start)
fixture = Path(__file__).with_name('OutgoingCallTests.swift').read_text()
fixture = fixture.replace('__LAUNCH__', source[start:end])

with tempfile.TemporaryDirectory(prefix='outgoing-phone-call-') as temp:
    directory = Path(temp)
    dependency = json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit'))
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "OutgoingCall", platforms: [.macOS(.v12)], dependencies: [.package(path: DEPENDENCY)], targets: [.testTarget(name: "OutgoingCallTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])
'''.replace('DEPENDENCY', dependency))
    (directory / 'Tests').mkdir()
    (directory / 'Tests/OutgoingCallTests.swift').write_text(fixture)
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4']).returncode)
