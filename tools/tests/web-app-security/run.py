import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--configuration', choices=['debug', 'release'], default='debug')
args = parser.parse_args()
source_root = root / 'packages/WebAppUI/Sources/WebAppUI'
sources = ['WebAppBiometricTokenStore.swift', 'WebAppBiometricOperation.swift', 'WebAppSecureStorageTransfer.swift', 'WebAppBridgeSecurity.swift']
with tempfile.TemporaryDirectory(prefix='web-app-security-') as directory:
    directory = Path(directory)
    (directory / 'Sources/WebAppUI').mkdir(parents=True)
    (directory / 'Tests/WebAppUITests').mkdir(parents=True)
    for source in sources:
        shutil.copy2(source_root / source, directory / 'Sources/WebAppUI' / source)
    shutil.copy2(root / 'packages/WebAppUI/Tests/WebAppUITests/WebAppSecurityTests.swift', directory / 'Tests/WebAppUITests')
    services = root / 'packages/PlatformServices'
    (directory / 'Package.swift').write_text(f'''// swift-tools-version:5.9
import PackageDescription
let services = Target.Dependency.product(name: "PlatformServices", package: "PlatformServices")
let package = Package(name: "WebAppSecurity", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "{services}")], targets: [.target(name: "WebAppUI", dependencies: [services]), .testTarget(name: "WebAppUITests", dependencies: ["WebAppUI", services])])
''')
    environment = os.environ.copy()
    environment['CLANG_MODULE_CACHE_PATH'] = str(directory / 'ModuleCache')
    environment['SWIFTPM_MODULECACHE_OVERRIDE'] = str(directory / 'ModuleCache')
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--build-system', 'native', '--manifest-cache', 'none', '--jobs', '4', '--configuration', args.configuration], env=environment).returncode)
