from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
with tempfile.TemporaryDirectory(prefix='media-frame-source-') as directory:
    directory = Path(directory)
    (directory / 'Sources').mkdir()
    (directory / 'Tests').mkdir()
    signal = root / 'submodules/telegram-ios/submodules/SSignalKit'
    (directory / 'Package.swift').write_text(f'// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "MediaInput", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "{signal}")], targets: [.target(name: "MediaInput", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Sources"), .testTarget(name: "Tests", dependencies: ["MediaInput"], path: "Tests")])\n')
    for filename in ['IsolatedMediaFrameSource.swift', 'IsolatedMediaFrameBuffer.swift', 'LocalMediaFrameSource.swift']:
        source = (root / 'packages/TelegramMedia/Sources' / filename).read_text()
        for module in ['Postbox', 'TelegramCore', 'TelegramMediaPlayer', 'MediaDecodeXPC']:
            source = source.replace(f'import {module}\n', '')
        (directory / 'Sources' / filename).write_text(source)
    pin = subprocess.check_output(['git', '-C', str(root), 'rev-parse', 'HEAD:submodules/telegram-ios'], text=True).strip()
    for filename in ['MediaFrameSource.swift', 'MediaTrackFrame.swift', 'MediaTrackFrameDecoder.swift', 'MediaTrackFrameBuffer.swift', 'MediaPlaybackData.swift']:
        (directory / 'Sources' / filename).write_text(subprocess.check_output(['git', '-C', str(root / 'submodules/telegram-ios'), 'show', pin + ':submodules/MediaPlayer/Sources/' + filename], text=True))
    (directory / 'Sources/InputFixtures.swift').write_text(Path(__file__).with_name('InputFixtures.swift').read_text())
    (directory / 'Sources/FrameSourceFixtures.swift').write_text(Path(__file__).with_name('FrameSourceFixtures.swift').read_text())
    (directory / 'Tests/FrameSourceTests.swift').write_text(Path(__file__).with_name('FrameSourceTests.swift').read_text())
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-swift-cache')
    raise SystemExit(subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4'], env=env).returncode)
