from pathlib import Path
import json
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/PreviewSenderUI/Sources/PreviewSenderUI/PreviewSenderLoomLibrary.swift').read_text()
start = source.index('    private func senderOptionsKey(')
end = source.index('    var getMedias:', start)
fixture = Path(__file__).with_name('PreparationTests.swift').read_text().replace('__PREPARATION__', source[start:end].replace('private func', 'func'))
fixture = fixture.replace('__PENDING__', (root / 'packages/PreviewSenderUI/Sources/PreviewSenderUI/PreviewSenderPendingActions.swift').read_text())
with tempfile.TemporaryDirectory(prefix='preview-image-preparation-', dir=os.environ['TMPDIR']) as directory:
    directory = Path(directory)
    dependency = json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit'))
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "PreviewImagePreparation", platforms: [.macOS(.v10_13)], dependencies: [.package(path: ''' + dependency + ''')], targets: [.testTarget(name: "PreviewImagePreparationTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])
''')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/PreparationTests.swift').write_text(fixture)
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4', '--cache-path', str(directory / 'cache')]).returncode)
