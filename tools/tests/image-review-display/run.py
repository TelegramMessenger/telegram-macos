import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--scratch', type=Path)
parser.add_argument('--dependency-root', type=Path)
args = parser.parse_args()
dependency_root = args.dependency_root
if dependency_root is None:
    if (root / 'submodules/telegram-ios/submodules/SSignalKit').exists():
        dependency_root = root
    else:
        common = Path(subprocess.check_output(['git', '-C', str(root), 'rev-parse', '--git-common-dir'], text=True).strip())
        if not common.is_absolute():
            common = (root / common).resolve()
        dependency_root = common.parent
directory = args.scratch or Path(tempfile.mkdtemp(prefix='image-review-display-'))
directory.mkdir(parents=True, exist_ok=True)
media = (root / 'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/WallpaperImages.swift').read_text()
start = media.index('private enum WallpaperPreparedImageState')
end = media.index('            let context = DrawingContext', start)
thumbnail_start = media.index('            var thumbnailImage', end)
thumbnail_end = media.index('            var blurredThumbnailImage', thumbnail_start)
wallpaper = (media[start:end] + '            let thumbnailData = data.thumbnailData\n' + media[thumbnail_start:thumbnail_end]).replace('ImageDecodeClient.shared', 'testClient').replace('func chatWallpaperInternal(', 'private func chatWallpaperInternal(') + '            return DrawingContext(image: fullSizeImage ?? thumbnailImage)\n        })\n    }\n}\n'
avatar = (root / 'packages/AvatarEditorUI/Sources/AvatarEditorUI/MediaObjectToAvatar.swift').read_text()
avatar = avatar[avatar.index('private func avatarPatternBackground('):avatar.index('private final class StickerToMp4Context')]
gallery = (root / 'packages/GalleryUI/Sources/GalleryUI/MGalleryVideoItem.swift').read_text()
start = gallery.index('        let result = signal |>')
end = gallery.index('\n        path.set(', start)
gallery = 'private func galleryPoster(_ signal: Signal<ImageDataTransformation, NoError>, arguments: TransformImageArguments) -> Signal<CGImage?, NoError> {\n' + gallery[start:end] + '\nreturn result\n}\n'
preview = (root / 'packages/WallpaperUI/Sources/WallpaperUI/WallpaperPreviewLoomLibrary.swift').read_text()
start = preview.index('        private func loadImage(')
end = preview.index('        private func observeStatus(', start)
preview = preview[start:end].replace('private func loadImage(', 'func loadImage(')
model = (root / 'packages/LoomNative/Sources/LoomNative/Graphics/DrawingContext.swift').read_text()
model = model[model.index('public final class ImageDataTransformation'):model.index('public func generateImage(')]
rating = (root / 'packages/PeerInfoUI/Sources/PeerInfoUI/PeerRatingView.swift').read_text()
scales = re.findall(r'drawSvgImage\(data, size, nil, nil, ([^,]+), false\)', rating)
assert len(scales) == 2
fixture = Path(__file__).with_name('DisplayTests.swift').read_text().replace('__MODEL__', model).replace('__WALLPAPER__', wallpaper).replace('__AVATAR__', avatar).replace('__GALLERY__', gallery).replace('__PREVIEW__', preview).replace('__SCALES__', ', '.join(scales)).replace('__ROOT__', json.dumps(str(root)))
packages = [('ImageDecodeXPC', 'packages/ImageDecodeXPC'), ('SSignalKit', 'submodules/telegram-ios/submodules/SSignalKit'), ('Svg', 'packages/Svg')]
dependencies = ', '.join('.package(path: ' + json.dumps(str((dependency_root if path.startswith('submodules/') else root) / path)) + ')' for _, path in packages)
products = ', '.join('.product(name: "' + product + '", package: "' + package + '")' for package, product in [('ImageDecodeXPC', 'ImageDecodeXPC'), ('ImageDecodeXPC', 'ImageDecodeServer'), ('SSignalKit', 'SwiftSignalKit'), ('Svg', 'Svg')])
(directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "ImageReviewDisplay", platforms: [.macOS(.v11)], dependencies: [' + dependencies + '], targets: [.testTarget(name: "ImageReviewDisplayTests", dependencies: [' + products + '], path: "Tests")])\n')
(directory / 'Tests').mkdir(exist_ok=True)
(directory / 'Tests/DisplayTests.swift').write_text(fixture)
environment = dict(os.environ, LOOM_BENCH='1', CLANG_MODULE_CACHE_PATH=str(directory / 'module-cache'), SWIFTPM_MODULECACHE_OVERRIDE=str(directory / 'module-cache'))
command = ['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--build-system', 'native', '--jobs', '4', '--cache-path', str(directory / 'cache'), '-c', 'release']
if dependency_root != root:
    command += ['-Xcc', '-I' + str(dependency_root / 'submodules/libwebp/SharedHeaders/libwebp/include'), '-Xlinker', '-L' + str(dependency_root / 'core-xprojects/libwebp/build/libwebp/lib')]
process = subprocess.run(command, env=environment, capture_output=True, text=True)
output = process.stdout + process.stderr
(directory / 'test.log').write_text(output)
for line in output.splitlines():
    if 'error:' in line or re.search(r'Test Case .* (passed|failed|skipped)', line) or 'Executed' in line:
        print(line)
print(f'Full log: {directory / "test.log"}')
raise SystemExit(process.returncode)
