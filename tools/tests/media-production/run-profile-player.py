import argparse
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
here = Path(__file__).resolve().parent
parser = argparse.ArgumentParser()
parser.add_argument('--telegram-ios', type=Path, default=root / 'submodules/telegram-ios')
parser.add_argument('--player-source', type=Path, default=root / 'packages/TelegramMedia/Sources/MediaPlayer.swift')
args = parser.parse_args()
ios = args.telegram_ios.resolve()
media = root / 'packages/TelegramMedia/Sources'

with tempfile.TemporaryDirectory(prefix='profile-player-') as directory:
    directory = Path(directory)
    sources = directory / 'Sources'
    tests = directory / 'Tests'
    sources.mkdir()
    tests.mkdir()
    (directory / 'Package.swift').write_text(f'''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "ProfilePlayer", platforms: [.macOS(.v12)], dependencies: [.package(path: "{ios / 'submodules/SSignalKit'}")], targets: [.target(name: "ProfilePlayer", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Sources"), .testTarget(name: "ProfilePlayerTests", dependencies: ["ProfilePlayer"], path: "Tests")])
''')
    for path in [args.player_source, *(media / name for name in ['IsolatedMediaFrameSource.swift', 'IsolatedMediaFrameBuffer.swift', 'LocalMediaFrameSource.swift'])]:
        source = path.read_text()
        for module in ['Postbox', 'TelegramCore', 'TelegramMediaResources', 'TelegramMediaPlayer', 'MediaDecodeXPC', 'ObjcUtils', 'AudioFeatureExtraction', 'LottiePlayer']:
            source = source.replace(f'import {module}\n', '')
        (sources / path.name).write_text(source)
    source = (root / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedMediaInput.swift').read_text()
    start = source.index('public final class IsolatedMediaResourceInput:')
    end = source.index('public func openIsolatedMedia', start)
    (sources / 'ResourceInput.swift').write_text('import Foundation\nimport SwiftSignalKit\n' + source[start:end])
    pin = subprocess.check_output(['git', '-C', str(root), 'rev-parse', 'HEAD:submodules/telegram-ios'], text=True).strip()
    for name in ['MediaFrameSource.swift', 'MediaTrackFrame.swift', 'MediaTrackFrameDecoder.swift', 'MediaTrackFrameBuffer.swift', 'MediaPlaybackData.swift']:
        data = subprocess.check_output(['git', '-C', str(ios), 'show', pin + ':submodules/MediaPlayer/Sources/' + name])
        (sources / name).write_bytes(data)
    source = (here / 'InputFixtures.swift').read_text()
    (sources / 'InputFixtures.swift').write_text(source.replace('case other }', 'case other, audio }').replace(
        'struct MediaResourceReference { let resource: MediaResource }',
        'public struct MediaResourceReference { let resource: MediaResource; var savedMusicPeer: Int? = nil }'
    ).replace('enum MediaResourceUserLocation', 'public enum MediaResourceUserLocation').replace(
        'enum MediaResourceUserContentType', 'public enum MediaResourceUserContentType'
    ).replace('final class Postbox', 'public final class Postbox').replace(
        'var fetched: ((Range<Int64>) -> Void)?', 'var fetched: ((Range<Int64>) -> Void)?\n    var fetchedReference: ((MediaResourceReference) -> Void)?'
    ).replace('if let range, let disposable', 'mediaBox.fetchedReference?(reference)\n        if let range, let disposable'))
    fixture = (here / 'FrameSourceFixtures.swift').read_text()
    fixture = fixture[:fixture.index('final class MediaDecodeClient')] + fixture[fixture.index('func isolatedMediaTrackFrame('):]
    fixture = fixture.replace('func seek(to time: CMTime, completion: @escaping (Bool) -> Void) { completion(true) }',
                              'func seek(to time: CMTime, completion: @escaping (Bool) -> Void) {\n        outputs.removeAll { result in\n            if case let .success(.audio(frame)) = result { return frame.pts + frame.duration <= time }\n            return false\n        }\n        completion(true)\n    }')
    (sources / 'FrameSourceFixtures.swift').write_text(fixture)
    (sources / 'PlayerFixtures.swift').write_bytes((here / 'ProfilePlayerFixtures.swift').read_bytes())
    (tests / 'ProfilePlayerTests.swift').write_bytes((here / 'ProfilePlayerTests.swift').read_bytes())
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(directory / 'clang'), SWIFTPM_MODULECACHE_OVERRIDE=str(directory / 'clang'))
    raise SystemExit(subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4'], env=env).returncode)
