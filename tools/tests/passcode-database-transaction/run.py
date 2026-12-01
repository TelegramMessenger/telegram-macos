import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--configuration', choices=['debug', 'release'], default='debug')
args = parser.parse_args()
package = root / 'submodules/telegram-ios/submodules/PasscodeCore'
with tempfile.TemporaryDirectory(prefix='passcode-database-transaction-') as directory:
    directory = Path(directory)
    (directory / 'Sources').mkdir()
    (directory / 'Tests').mkdir()
    for name in ['Passcode.swift', 'PasscodeCrypto.swift', 'PasscodeKeychainScope.swift']:
        shutil.copy2(package / 'Sources' / name, directory / 'Sources' / name)
    shutil.copy2(package / 'Tests/PasscodeCoreTests/PasscodeDatabaseTransactionTests.swift', directory / 'Tests')
    dependency = json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit'))
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "PasscodeDatabaseTransaction", platforms: [.macOS(.v10_15)], dependencies: [.package(path: ''' + dependency + ''')], targets: [.target(name: "PasscodeCore", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Sources"), .testTarget(name: "PasscodeCoreTests", dependencies: ["PasscodeCore"], path: "Tests")])
''')
    environment = os.environ.copy()
    environment['CLANG_MODULE_CACHE_PATH'] = str(directory / 'ModuleCache')
    environment['SWIFTPM_MODULECACHE_OVERRIDE'] = str(directory / 'ModuleCache')
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--build-system', 'native', '--manifest-cache', 'none', '--jobs', '4', '--configuration', args.configuration], env=environment).returncode)
