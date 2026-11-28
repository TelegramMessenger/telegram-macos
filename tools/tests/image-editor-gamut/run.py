from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
renderer = (root / 'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasRenderer.swift').read_text()
start = renderer.index('func editImageCanvasBlurredImage(')
end = renderer.index('\nfunc editImageCanvasDrawUpright(', start)
archive = (root / 'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasArchive.swift').read_text()
encode_start = archive.index('        let bitmap = NSBitmapImageRep(cgImage: image)')
encode_end = archive.index('        try values.encode(encodedImage, forKey: .image)', encode_start)
blur = renderer[start:end]
if os.environ.get('IMAGE_EDITOR_GAMUT_NATIVE_CI') != '1':
    print('Validating uniform blur pixels and selected output format through CPU conversion; set IMAGE_EDITOR_GAMUT_NATIVE_CI=1 to exercise CoreImage rendering.', flush=True)
    blur = blur.replace('ciContext.createCGImage(output, from: input.extent, format:', 'uniformBlurOutput(small, format:')
fixture = Path(__file__).with_name('GamutTests.swift').read_text().replace('__BLUR__', blur).replace('__ARCHIVE__', archive[encode_start:encode_end])
with tempfile.TemporaryDirectory(prefix='image-editor-gamut-') as directory:
    directory = Path(directory)
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "ImageEditorGamut", platforms: [.macOS(.v11)], targets: [.testTarget(name: "ImageEditorGamutTests", path: "Tests")])
''')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/GamutTests.swift').write_text(fixture)
    environment = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(directory / 'module-cache'), SWIFTPM_MODULECACHE_OVERRIDE=str(directory / 'module-cache'))
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4', '--cache-path', str(directory / 'cache')], env=environment).returncode)
