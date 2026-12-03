import argparse
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
submodules = root / 'submodules/telegram-ios/submodules'
parser = argparse.ArgumentParser()
parser.add_argument('--scratch', type=Path)
parser.add_argument('--filter', default='MediaBoxEncryptionTests\\.')
parser.add_argument('--tests', nargs='*', default=sorted(path.stem for path in (submodules / 'Postbox/Tests').glob('MediaBox*Tests.swift')))
args = parser.parse_args()
with tempfile.TemporaryDirectory(prefix='media-encryption-') as temporary:
    directory = args.scratch or Path(temporary)
    tests = directory / 'Tests'
    tests.mkdir(parents=True, exist_ok=True)
    for existing in tests.glob('*.swift'):
        existing.unlink()
    for name in args.tests:
        (tests / (name + '.swift')).symlink_to(submodules / 'Postbox/Tests' / (name + '.swift'))
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "MediaBoxEncryption", platforms: [.macOS(.v10_15)], dependencies: [
    .package(name: "Postbox", path: "''' + str(submodules / 'Postbox') + '''"),
    .package(name: "SSignalKit", path: "''' + str(submodules / 'SSignalKit') + '''"),
    .package(name: "ManagedFile", path: "''' + str(submodules / 'ManagedFile') + '''"),
    .package(name: "RangeSet", path: "''' + str(submodules / 'Utils/RangeSet') + '''"),
], targets: [.testTarget(name: "MediaBoxEncryptionTests", dependencies: [
    .product(name: "Postbox", package: "Postbox"),
    .product(name: "SwiftSignalKit", package: "SSignalKit"),
    .product(name: "ManagedFile", package: "ManagedFile"),
    .product(name: "RangeSet", package: "RangeSet"),
], path: "Tests")])
''')
    environment = os.environ.copy()
    environment['CLANG_MODULE_CACHE_PATH'] = str(directory / 'ModuleCache')
    environment['SWIFTPM_MODULECACHE_OVERRIDE'] = str(directory / 'ModuleCache')
    result = subprocess.run(['swift', 'test', '--package-path', str(directory), '--scratch-path', str(directory / '.build'), '--disable-sandbox', '--jobs', '8', '--filter', args.filter], env=environment)
    raise SystemExit(result.returncode)
