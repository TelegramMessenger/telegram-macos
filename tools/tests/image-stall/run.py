import argparse
import json
import os
import re
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--scratch-path', type=Path)
args = parser.parse_args()
directory = args.scratch_path or Path(tempfile.mkdtemp(prefix='image-stall-signals-'))
directory.mkdir(parents=True, exist_ok=True)
source = (root / 'packages/TelegramUtils/Sources/TelegramUtils/StickerImage.swift').read_text()
start = source.index('private func stickerDecodeOptions(')
end = source.index('\npublic func chatMessageSticker(', start)
helper = source[start:end]
drawing = (root / 'packages/LoomNative/Sources/LoomNative/Graphics/DrawingContext.swift').read_text()
start = drawing.index('public final class ImageRenderData {')
model = drawing[start:drawing.index('\n\n', start)]
fixture = Path(__file__).with_name('StickerDecodeTests.swift').read_text().replace('__HELPER__', helper).replace('__MODEL__', model)
qr = (root / 'packages/QrStudioUI/Sources/QrStudioUI/QrStudioThemeBackgroundView.swift').read_text()
qr_queue = re.search(r'\|> deliverOn\((.*?)\)\s*\|> map \{ wallpaper in generateBackgroundMode', qr).group(1)
representations = (root / 'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift').read_text()
sticker_queue = re.search(r'\|> deliverOn\((.*?)\)\s*\|> mapToSignal \{ frame, data, resourceData in', representations).group(1)
fixture = fixture.replace('__QR_QUEUE__', qr_queue).replace('__STICKER_QUEUE__', sticker_queue)
theme = (root / 'packages/TelegramTheme/Sources/TelegramTheme/TelegramPresentationTheme.swift').read_text()
theme_queue = re.search(r'(\S+(?:\([^\n]*?\))?)\.async \{ \[weak self\] in\s*guard let self else \{ return \}\s*let computed = self.loadBackgroundMode\(\)', theme).group(1)
fixture = fixture.replace('__THEME_QUEUE__', theme_queue)
dep_root = root
if not (root / 'submodules/telegram-ios/submodules/SSignalKit').exists():
    common = Path(subprocess.check_output(['git', '-C', str(root), 'rev-parse', '--git-common-dir'], text=True).strip())
    if not common.is_absolute():
        common = (root / common).resolve()
    dep_root = common.parent
image = json.dumps(str(root / 'packages/ImageDecodeXPC'))
signals = json.dumps(str(dep_root / 'submodules/telegram-ios/submodules/SSignalKit'))
(directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "ImageStallSignals", platforms: [.macOS(.v10_13)], dependencies: [.package(path: ''' + image + '''), .package(path: ''' + signals + ''')], targets: [.testTarget(name: "ImageStallSignalsTests", dependencies: [.product(name: "ImageDecodeXPC", package: "ImageDecodeXPC"), .product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])
''')
(directory / 'Tests').mkdir(exist_ok=True)
(directory / 'Tests/StickerDecodeTests.swift').write_text(fixture)
environment = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(directory / 'module-cache'), SWIFTPM_MODULECACHE_OVERRIDE=str(directory / 'module-cache'))
command = ['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--build-system', 'native', '--jobs', '4', '--cache-path', str(directory / 'cache'), '-c', 'release']
if dep_root != root:
    command += ['-Xcc', '-I' + str(dep_root / 'submodules/libwebp/SharedHeaders/libwebp/include'), '-Xlinker', '-L' + str(dep_root / 'core-xprojects/libwebp/build/libwebp/lib')]
raise SystemExit(subprocess.run(command, env=environment).returncode)
