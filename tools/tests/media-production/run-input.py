import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
core_pin = subprocess.check_output(['git', '-C', str(root), 'rev-parse', 'HEAD:submodules/telegram-ios'], text=True).strip()
source = (root / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedMediaInput.swift').read_text()
source = source.replace('import Postbox\n', '').replace('import TelegramCore\n', '')
with tempfile.TemporaryDirectory(prefix='media-input-') as directory:
    directory = Path(directory)
    (directory / 'Sources').mkdir()
    (directory / 'Tests').mkdir()
    media = root / 'packages/MediaDecodeXPC'
    signal = root / 'submodules/telegram-ios/submodules/SSignalKit'
    (directory / 'Package.swift').write_text(f'// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "MediaInput", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "{media}"), .package(path: "{signal}")], targets: [.target(name: "MediaInput", dependencies: [.product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"), .product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Sources"), .testTarget(name: "Tests", dependencies: ["MediaInput"], path: "Tests")])\n')
    (directory / 'Sources/Input.swift').write_text(source)
    chunk_input = (root / 'packages/TelegramMedia/Sources/IsolatedChunkMediaInput.swift').read_text().replace('import Postbox\n', '')
    (directory / 'Sources/ChunkInput.swift').write_text(chunk_input)
    preview = (root / 'packages/GalleryUI/Sources/GalleryUI/IsolatedMediaFramePreviewSource.swift').read_text()
    for module in ['Postbox', 'TelegramCore']:
        preview = preview.replace(f'import {module}\n', '')
    (directory / 'Sources/Preview.swift').write_text(preview)
    (directory / 'Sources/PreviewFixtures.swift').write_text('import CoreMedia\nstruct TelegramMediaFile { let resource: MediaResource; let size: Int64? }\nstruct FileMediaReference { let media: TelegramMediaFile; var userLocation: MediaResourceUserLocation { .other }; var userContentType: MediaResourceUserContentType { .other }; func resourceReference(_ resource: MediaResource) -> MediaResourceReference { MediaResourceReference(resource: resource) } }\n')

    video = (root / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedVideoSource.swift').read_text().replace('import TelegramMediaPlayer\n', '')
    (directory / 'Sources/Video.swift').write_text(video)
    frame_source = (root / 'packages/TelegramMedia/Sources/IsolatedMediaFrameSource.swift').read_text()
    for module in ['Postbox', 'TelegramCore', 'TelegramMediaPlayer']:
        frame_source = frame_source.replace(f'import {module}\n', '')
    frame_source = frame_source.replace('private func isolatedMediaAudioTrackFrame', 'func isolatedMediaAudioTrackFrame')
    (directory / 'Sources/FrameSource.swift').write_text(frame_source)
    (directory / 'Sources/IsolatedMediaFrameBuffer.swift').write_text((root / 'packages/TelegramMedia/Sources/IsolatedMediaFrameBuffer.swift').read_text().replace('import TelegramMediaPlayer\n', ''))
    shared = root / 'submodules/telegram-ios/submodules/MediaPlayer/Sources'
    for filename in ['MediaFrameSource.swift', 'MediaTrackFrame.swift', 'MediaTrackFrameDecoder.swift', 'MediaTrackFrameBuffer.swift', 'MediaPlaybackData.swift']:
        (directory / 'Sources' / filename).write_text(subprocess.check_output(['git', '-C', str(root / 'submodules/telegram-ios'), 'show', core_pin + ':submodules/MediaPlayer/Sources/' + filename], text=True))
    (directory / 'Sources/Fixtures.swift').write_text(Path(__file__).with_name('InputFixtures.swift').read_text())
    (directory / 'Tests/InputTests.swift').write_text(Path(__file__).with_name('InputTests.swift').read_text())
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-swift-cache')
    raise SystemExit(subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4'], env=env).returncode)
