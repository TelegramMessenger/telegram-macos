from pathlib import Path
import json
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/AvatarEditorUI/Sources/AvatarEditorUI/AvatarVideoImagePreparation.swift').read_text()
source = '\n'.join(line for line in source.splitlines() if not line.startswith('import ')).replace('public func ', 'func ')
fixture = Path(__file__).with_name('PreparationTests.swift').read_text().replace('__PREPARATION__', source)
row = (root / 'packages/PeerInfoUI/Sources/PeerInfoUI/UserInfoSuggestPhotoItem.swift').read_text()
start = row.index('        currentPhoto.setPeer(')
start = row.index('\n', start) + 1
end = row.index('        textView.update(item.textLayout)', start)
fixture = fixture.replace('__SUGGEST_PHOTO__', row[start:end].replace('image?._cgImage', 'image.map { ObjectIdentifier($0) }'))
drag = (root / 'packages/PeerInfoUI/Sources/PeerInfoUI/PeerInfoHeadItem.swift').read_text()
start = drag.index('    override public func performDragOperation(')
end = drag.index('    override public func draggingEntered(', start)
fixture = fixture.replace('__AVATAR_DROP__', drag[start:end].replace('override public ', '').replace('NSDraggingInfo', 'DragSender').replace('PeerInfoHeadItem<Context>', 'DragItem'))
with tempfile.TemporaryDirectory(prefix='avatar-image-import-preparation-') as directory:
    directory = Path(directory)
    dependency = json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit'))
    (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "AvatarImageImportPreparation", platforms: [.macOS(.v10_13)], dependencies: [.package(path: ' + dependency + ')], targets: [.testTarget(name: "PreparationTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])\n')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/PreparationTests.swift').write_text(fixture)
    environment = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(directory / 'module-cache'), SWIFTPM_MODULECACHE_OVERRIDE=str(directory / 'module-cache'))
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--build-system', 'native', '--disable-sandbox', '--jobs', '4', '--cache-path', str(directory / 'cache')], env=environment).returncode)
