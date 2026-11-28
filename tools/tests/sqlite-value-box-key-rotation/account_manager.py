import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
submodules = root / 'submodules/telegram-ios/submodules'
parser = argparse.ArgumentParser()
parser.add_argument('--scratch', type=Path)
parser.add_argument('--filter')
args = parser.parse_args()
with tempfile.TemporaryDirectory(prefix='account-manager-read-only-') as temporary:
    directory = args.scratch or Path(temporary)
    tests = directory / 'Tests/AccountManagerReadOnlyTests'
    tests.mkdir(parents=True, exist_ok=True)
    for existing in tests.iterdir():
        existing.unlink()
    (tests / 'AccountManagerReadOnlyTests.swift').symlink_to(Path(__file__).with_name('AccountManagerReadOnlyTests.swift'))
    packages = {'TelegramCore': submodules / 'TelegramCore', 'Postbox': submodules / 'Postbox', 'SSignalKit': submodules / 'SSignalKit'}
    dependencies = ', '.join('.package(name: ' + json.dumps(name) + ', path: ' + json.dumps(str(path)) + ')' for name, path in packages.items())
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "AccountManagerReadOnly", platforms: [.macOS(.v10_15)], dependencies: [''' + dependencies + '''], targets: [.testTarget(name: "AccountManagerReadOnlyTests", dependencies: [.product(name: "TelegramCore", package: "TelegramCore"), .product(name: "Postbox", package: "Postbox"), .product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests/AccountManagerReadOnlyTests")])
''')
    environment = os.environ.copy()
    environment['CLANG_MODULE_CACHE_PATH'] = str(directory / 'ModuleCache')
    environment['SWIFTPM_MODULECACHE_OVERRIDE'] = str(directory / 'ModuleCache')
    command = ['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--manifest-cache', 'none', '--jobs', '8']
    if args.filter:
        command += ['--filter', args.filter]
    raise SystemExit(subprocess.run(command, env=environment).returncode)
