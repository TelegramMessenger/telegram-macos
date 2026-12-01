import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/PassportUI/Sources/PassportUI/PassportController.swift').read_text()
assert 'imageImports.load(file: file, field: relative.valueKey, kind: .front)' in source, 'front import is not scoped to the identity editor lifetime'
assert 'imageImports.load(file: file, field: relative.valueKey, kind: .back)' in source
assert 'imageImports.loadTemporary(file: path, field: relative.valueKey, kind: .selfie)' in source
for kind in ['front', 'back', 'selfie']:
    assert f'imageImports.cancel(field: relative.valueKey, kind: .{kind})' in source
assert 'afterDisappear: {\n                        imageImports.dispose()' in source
assert 'relative: relative, imageImports: imageImports, updateState: updateState)' in source
start = source.index('private final class PassportImageImports {')
end = source.index('\nprivate func updateFrontMrz(', start)
helper = source[start:end]
fixture = Path(__file__).with_name('ImportTests.swift').read_text().replace('__HELPER__', helper)
with tempfile.TemporaryDirectory(prefix='passport-image-import-') as directory:
    directory = Path(directory)
    dependency = str(root / 'submodules/telegram-ios/submodules/SSignalKit')
    (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "PassportImageImport", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "' + dependency + '")], targets: [.testTarget(name: "PassportImageImportTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])\n')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/ImportTests.swift').write_text(fixture)
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(directory / 'modules'), SWIFTPM_MODULECACHE_OVERRIDE=str(directory / 'modules'))
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--build-system', 'native', '--jobs', '4', '-c', 'release'], env=env).returncode)
