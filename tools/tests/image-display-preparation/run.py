from pathlib import Path
import json
import os
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/PhotoImages.swift').read_text() + '\n' + (root / 'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/VideoImages.swift').read_text()
start = source.index('\nfunc prefetchMediaImages(') + 1
end = source.index('\npublic func chatMessagePhoto(', start)
helper = source[start:end].replace('private func', 'func')
start = source.index('    let fullCoversBlurred: Bool', end)
end = source.index('    context.withContext(isHighQuality:', start)
preview = source[start:end]
drawing = (root / 'packages/LoomNative/Sources/LoomNative/Graphics/DrawingContext.swift').read_text()
start = drawing.index('public final class ImageRenderData {')
end = drawing.index('\n\n', start)
model = drawing[start:end]
for name in ['chatMessagePhoto', 'chatMessageWebFilePhoto', 'chatWebpageSnippetPhoto', 'mediaGridMessagePhoto', 'chatMessageVideoThumbnail', 'mediaGridMessageVideo']:
    start = source.index('public func ' + name + '(')
    end = source.find('\npublic func ', start + 1)
    while end != -1 and source[end + 1:].startswith('public func ' + name + '('):
        end = source.find('\npublic func ', end + 1)
    block = re.sub(r'/\*.*?\*/|//[^\n]*', '', source[start:end if end != -1 else len(source)], flags=re.S)
    assert 'prepare: {' in block and 'prefetchMediaImages(' in block, name
    assert 'remoteImageSourceCreateImageAtIndex(' not in block, name
    assert block.count('kCGImageSourceThumbnailMaxPixelSize') == block.count('let options = NSMutableDictionary()'), name
fixture = Path(__file__).with_name('PreparationTests.swift').read_text().replace('__HELPER__', helper).replace('__MODEL__', model).replace('__PHOTO_PREVIEW__', preview)
with tempfile.TemporaryDirectory(prefix='image-display-preparation-', dir=os.environ.get('TMPDIR', '/private/tmp')) as directory:
    directory = Path(directory)
    dependency = json.dumps(str(root / 'packages/ImageDecodeXPC'))
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "ImageDisplayPreparation", platforms: [.macOS(.v10_13)], dependencies: [.package(path: ''' + dependency + ''')], targets: [.testTarget(name: "ImageDisplayPreparationTests", dependencies: [.product(name: "ImageDecodeXPC", package: "ImageDecodeXPC"), .product(name: "ImageDecodeServer", package: "ImageDecodeXPC")], path: "Tests")])
''')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/PreparationTests.swift').write_text(fixture)
    environment = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(directory / 'module-cache'), SWIFTPM_MODULECACHE_OVERRIDE=str(directory / 'module-cache'))
    command = ['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--build-system', 'native', '--jobs', '4', '--cache-path', str(directory / 'cache'), '-c', 'release']
    if not (root / 'submodules/libwebp/SharedHeaders/libwebp/include').exists():
        common = Path(subprocess.check_output(['git', '-C', str(root), 'rev-parse', '--git-common-dir'], text=True).strip())
        if not common.is_absolute():
            common = (root / common).resolve()
        dep = common.parent
        command += ['-Xcc', '-I' + str(dep / 'submodules/libwebp/SharedHeaders/libwebp/include'), '-Xlinker', '-L' + str(dep / 'core-xprojects/libwebp/build/libwebp/lib')]
    raise SystemExit(subprocess.run(command, env=environment).returncode)
