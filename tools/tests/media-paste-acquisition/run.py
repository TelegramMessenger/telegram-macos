from pathlib import Path
import os
import json
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/ChatUI/Sources/ChatUI/InputPasteboardParser.swift').read_text()
start = source.index('    public class func getPasteboardUrls(')
method = source[start:source.rfind('\n}')]
fixture = Path(__file__).with_name('PasteTests.swift').read_text().replace('__PROCESS__', method)
with tempfile.TemporaryDirectory(prefix='media-paste-acquisition-') as directory:
    directory = Path(directory)
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "MediaPasteAcquisition", dependencies: [.package(path: ''' + json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit')) + ''')], targets: [.testTarget(name: "MediaPasteAcquisitionTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])
''')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/PasteTests.swift').write_text(fixture)
    environment = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(directory / 'module-cache'), SWIFTPM_MODULECACHE_OVERRIDE=str(directory / 'module-cache'))
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--build-system', 'native', '--jobs', '4', '--cache-path', str(directory / 'cache')], env=environment).returncode)
