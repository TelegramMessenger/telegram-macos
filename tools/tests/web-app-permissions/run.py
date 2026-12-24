import argparse
import json
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--source', type=Path, default=root / 'packages/WebAppUI/Sources/WebAppState/WebAppPermissionsState.swift')
parser.add_argument('--account', type=Path, default=root / 'packages/WebAppUI/Sources/WebAppUI/WebAppPermissionsState+Account.swift')
parser.add_argument('--profile', type=Path, default=root / 'Telegram-Mac/packages-integration/hooks/PeerInfoUIHooksInstall.swift')
args = parser.parse_args()
source = args.source.read_text()
account = args.account.read_text()
source = source[source.index('public struct WebAppPermissionsState:'):] + account[account.index('public func webAppPermissionsState('):]
source = source.replace('public ', '').replace('package ', '')
profile = args.profile.read_text()
a = profile.index('{', profile.index('hooks.toggleWebAppLocationPermission = ')) + len('{ context, peerId in'); b = profile.index('\n    }\n', a)
fixture = Path(__file__).with_name('WebAppPermissionsTests.swift').read_text().replace('__SOURCE__', source).replace('__PROFILE__', 'func togglePermissionsGeo() {' + profile[a:b] + '\n    }')
with tempfile.TemporaryDirectory(prefix='web-app-permissions-') as directory:
    directory = Path(directory)
    dependency = json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit'))
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "WebAppPermissions", platforms: [.macOS(.v10_13)], dependencies: [.package(path: ''' + dependency + ''')], targets: [.testTarget(name: "WebAppPermissionsTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])
''')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/WebAppPermissionsTests.swift').write_text(fixture)
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4']).returncode)
