from pathlib import Path
import json
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'TelegramShare/SESelectController.swift').read_text()
start = source.index('    private func prepareMedia(')
end = source.index('    private func sendMedia(', start)
fixture = Path(__file__).with_name('FallbackTests.swift').read_text().replace('__PREPARATION__', source[start:end].replace('private func', 'func'))
with tempfile.TemporaryDirectory(prefix='share-image-fallback-', dir=os.environ['TMPDIR']) as directory:
    directory = Path(directory)
    dependency = json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit'))
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "ShareImageFallback", platforms: [.macOS(.v10_13)], dependencies: [.package(path: ''' + dependency + ''')], targets: [.testTarget(name: "ShareImageFallbackTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])
''')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/FallbackTests.swift').write_text(fixture)
    environment = os.environ | {'CLANG_MODULE_CACHE_PATH': str(directory / 'clang-cache'), 'SWIFT_MODULECACHE_PATH': str(directory / 'swift-cache')}
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4', '--cache-path', str(directory / 'cache')], env=environment).returncode)
