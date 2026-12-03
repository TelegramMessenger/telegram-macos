from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/HTMLBubbles/Sources/HTMLBubbles/HTMLBubbleState.swift').read_text()
start = source.index('    func loadWidgetPayload(')
end = source.index('\n    deinit {', start)
load = source[start:end]
fixture = Path(__file__).with_name('PayloadLifecycleTests.swift').read_text().replace('__LOAD__', load)
with tempfile.TemporaryDirectory(prefix='widget-payload-lifecycle-', dir=os.environ.get('TMPDIR', '/private/tmp')) as directory:
    directory = Path(directory)
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "WidgetPayloadLifecycle", platforms: [.macOS(.v10_13)], targets: [.testTarget(name: "WidgetPayloadLifecycleTests", path: "Tests")])
''')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/PayloadLifecycleTests.swift').write_text(fixture)
    environment = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(directory / 'module-cache'), SWIFTPM_MODULECACHE_OVERRIDE=str(directory / 'module-cache'))
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--build-system', 'native', '--jobs', '4', '--cache-path', str(directory / 'cache'), '-c', 'release'], env=environment).returncode)
