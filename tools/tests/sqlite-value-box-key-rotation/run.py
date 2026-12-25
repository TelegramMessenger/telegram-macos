import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
postbox = root / 'submodules/telegram-ios/submodules/Postbox'
parser = argparse.ArgumentParser()
parser.add_argument('--scratch', type=Path)
parser.add_argument('--filter')
parser.add_argument('--tests', nargs='*', default=['SqliteValueBoxKeyRotationTests.swift', 'SqliteValueBoxRecoveryPolicyTests.swift', 'SqliteValueBoxExistsTests.swift'])
parser.add_argument('--app-tests', nargs='*', default=['DatabaseKeyRotationAppTests.swift'])
args = parser.parse_args()
with tempfile.TemporaryDirectory(prefix='sqlite-value-box-key-rotation-') as temporary:
    directory = args.scratch or Path(temporary)
    tests = directory / 'Tests/PostboxKeyRotationTests'
    tests.mkdir(parents=True, exist_ok=True)
    for existing in tests.iterdir():
        existing.unlink()
    for name in args.tests:
        (tests / name).symlink_to(postbox / 'Tests' / name)
    for name in args.app_tests:
        (tests / name).symlink_to(Path(__file__).resolve().with_name(name))
    if args.app_tests:
        source = (root / 'Telegram-Mac/account/DatabaseKeyRotation.swift').read_text()
        for name in ['let queue =', 'func attempt()']:
            assert source.count('private ' + name) == 1, name
            source = source.replace('private ' + name, name)
        (tests / 'DatabaseKeyRotation.swift').write_text(source + 'extension DatabaseKeyRotationFinisher { func attemptNow() -> DatabaseKeyRotationAttempt { queue.sync { attempt() } } }\n')
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "PostboxKeyRotation", platforms: [.macOS(.v10_15)], dependencies: [.package(name: "Postbox", path: ''' + json.dumps(str(postbox)) + '''), .package(name: "SSignalKit", path: ''' + json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit')) + '''), .package(name: "sqlcipher", path: ''' + json.dumps(str(root / 'submodules/telegram-ios/submodules/sqlcipher')) + '''), .package(name: "BuildConfig", path: ''' + json.dumps(str(root / 'submodules/BuildConfig')) + ''')], targets: [.testTarget(name: "PostboxKeyRotationTests", dependencies: [.product(name: "Postbox", package: "Postbox"), .product(name: "SwiftSignalKit", package: "SSignalKit"), .product(name: "sqlcipher", package: "sqlcipher"), .product(name: "BuildConfig", package: "BuildConfig")], path: "Tests/PostboxKeyRotationTests")])
''')
    environment = os.environ.copy()
    environment['CLANG_MODULE_CACHE_PATH'] = str(directory / 'ModuleCache')
    environment['SWIFTPM_MODULECACHE_OVERRIDE'] = str(directory / 'ModuleCache')
    command = ['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--manifest-cache', 'none', '--jobs', '8']
    if args.filter:
        command += ['--filter', args.filter]
    raise SystemExit(subprocess.run(command, env=environment).returncode)
