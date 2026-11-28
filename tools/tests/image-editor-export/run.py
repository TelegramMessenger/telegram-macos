from pathlib import Path
import json
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageControls.swift').read_text()
start = source.index('    private func exportImageSize(')
end = source.index('    public func renderAnimatedPhoto(', start)
fixture = Path(__file__).with_name('EditorExportTests.swift').read_text().replace('__EXPORT__', source[start:end].replace('editImageExportToTemp', 'testExportToTemp'))
modal = (root / 'packages/AvatarEditorUI/Sources/AvatarEditorUI/EditImageModalController.swift').read_text()
start = modal.index('    public override func returnKeyAction()', modal.index('public class EditImageModalController'))
end = modal.index('    public override func measure(', start)
fixture = fixture.replace('__MODAL_EXPORT__', modal[start:end].replace('public override', 'override'))
canvas = (root / 'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasController.swift').read_text()
start = canvas.index('    private func done()')
end = canvas.index('    private func cancel()', start)
fixture = fixture.replace('__CANVAS_EXPORT__', canvas[start:end].replace('private func', 'func'))
start = source.index('    fileprivate static func makeImage(')
end = source.index('    private static let videoQueue', start)
composition = source[start:end].replace('EditedImageData', 'StrictComposition').replace('editImageCanvasGenerateImage', 'controlledGenerateImage').replace('EditImageDrawTouch', 'Paint').replace('EditImageCanvasEntity', 'Entity')
fixture = fixture.replace('__COMPOSITION__', composition)

with tempfile.TemporaryDirectory(prefix='image-editor-export-') as directory:
    directory = Path(directory)
    dependency = json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit'))
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "ImageEditorExport", platforms: [.macOS(.v10_13)], dependencies: [.package(path: ''' + dependency + ''')], targets: [.testTarget(name: "ImageEditorExportTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])
''')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/EditorExportTests.swift').write_text(fixture)
    geometry = root / 'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageExport.swift'
    (directory / 'Tests/EditImageExport.swift').write_text(geometry.read_text())
    environment = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(directory / 'module-cache'), SWIFTPM_MODULECACHE_OVERRIDE=str(directory / 'module-cache'))
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4', '--cache-path', str(directory / 'cache')], env=environment).returncode)
