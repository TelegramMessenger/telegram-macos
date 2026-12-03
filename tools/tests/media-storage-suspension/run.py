import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--repeat', type=int, default=1)
parser.add_argument('--scratch', type=Path)
args = parser.parse_args()
source = (root / 'submodules/telegram-ios/submodules/Postbox/Sources/MediaBox.swift').read_text()
methods = source[source.index('    public func suspendResourceStorage('):source.index('    public func resourceStatus(')]
methods += source[source.index('    public func storeCachedResourceRepresentation('):source.index('    public func resourceUsage(')]
methods += source[source.index('    public func resourceStatus(_ resource: MediaResource'):source.index('    private func fileContext(for id')]
contexts = source[source.index('private struct CachedMediaResourceRepresentationKey:'):source.index('public enum ResourceDataRequestOption')]
fixture = Path(__file__).with_name('Fixture.swift').read_text().replace('__CONTEXTS__', contexts).replace('__METHODS__', methods)
with tempfile.TemporaryDirectory(prefix='media-storage-suspension-') as temporary:
    directory = args.scratch or Path(temporary)
    (directory / 'Sources/Postbox').mkdir(parents=True, exist_ok=True)
    (directory / 'Tests').mkdir(exist_ok=True)
    (directory / 'Sources/Postbox/MediaBox.swift').write_text(fixture)
    shutil.copy2(root / 'submodules/telegram-ios/submodules/Postbox/Sources/MediaBoxResourceAccess.swift', directory / 'Sources/Postbox')
    shutil.copy2(root / 'submodules/telegram-ios/submodules/Postbox/Sources/MediaBoxPurgeJournal.swift', directory / 'Sources/Postbox')
    shutil.copy2(root / 'submodules/telegram-ios/submodules/Postbox/Sources/MediaBoxFileCipher.swift', directory / 'Sources/Postbox')
    shutil.copy2(root / 'submodules/telegram-ios/submodules/Postbox/Tests/MediaBoxResourceSuspensionTests.swift', directory / 'Tests')
    dependency = json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit'))
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "MediaStorageSuspension", platforms: [.macOS(.v10_13)], dependencies: [.package(path: ''' + dependency + ''')], targets: [.target(name: "Postbox", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")]), .testTarget(name: "MediaStorageTests", dependencies: ["Postbox", .product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])
''')
    environment = os.environ.copy()
    environment['CLANG_MODULE_CACHE_PATH'] = str(directory / 'ModuleCache')
    environment['SWIFTPM_MODULECACHE_OVERRIDE'] = str(directory / 'ModuleCache')
    for iteration in range(args.repeat):
        result = subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--build-system', 'native', '--manifest-cache', 'none', '--jobs', '4'], env=environment)
        if result.returncode:
            raise SystemExit(result.returncode)
