from pathlib import Path
import json
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
fixture = Path(__file__).with_name('ComposeImportTests.swift').read_text()
for marker, filename, start_marker, end_marker in [
    ('__CHANNEL__', 'CreateChannelController', '}, updatePicture: { select in', '    }, revokePeerId:'),
    ('__GROUP__', 'CreateGroupViewController', 'choicePicture: { select in', '        }, updatedText:'),
]:
    source = (root / f'packages/ComposeUI/Sources/ComposeUI/{filename}.swift').read_text()
    start = source.index(start_marker) + len(start_marker)
    end = source.index(end_marker, start)
    body = source[start:end]
    declaration = ''
    if 'let picturePreparation = MetaDisposable()' in source:
        declaration = '        let picturePreparation = MetaDisposable()\n        actionsDisposable.add(picturePreparation)\n'
    fixture = fixture.replace(marker, declaration + '        return { select in' + body + '\n        }')
with tempfile.TemporaryDirectory(prefix='compose-image-import-') as directory:
    directory = Path(directory)
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "ComposeImageImport", platforms: [.macOS(.v10_13)], dependencies: [.package(path: ''' + json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit')) + ''')], targets: [.testTarget(name: "ComposeImageImportTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])
''')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/ComposeImportTests.swift').write_text(fixture)
    environment = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(directory / 'module-cache'), SWIFTPM_MODULECACHE_OVERRIDE=str(directory / 'module-cache'))
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--build-system', 'native', '--jobs', '4', '--cache-path', str(directory / 'cache')], env=environment).returncode)
