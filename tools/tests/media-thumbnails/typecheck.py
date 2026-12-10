import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[3]


def function(source, signature):
    start = source.index(signature)
    opening = source.index('{', start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end] + '\n'


with tempfile.TemporaryDirectory(prefix='media-thumbnail-typecheck-') as directory:
    directory = Path(directory)
    environment = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(directory / 'cache'))
    base = ['xcrun', 'swiftc', '-target', 'x86_64-apple-macos10.13', '-I', str(directory)]

    def check(module, files, emit=False):
        subprocess.run(base + ['-typecheck', '-module-name', module] + list(map(str, files)), env=environment, check=True)
        if emit:
            subprocess.run(base + ['-emit-module', '-module-name', module, '-emit-module-path', str(directory / (module + '.swiftmodule'))] + list(map(str, files)), env=environment, check=True)

    transport = directory / 'MediaDecodeTransport'
    transport.mkdir()
    header = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeTransport/include/MediaDecodeTransport.h'
    (transport / 'module.modulemap').write_text('module MediaDecodeTransport { header "' + str(header) + '" export * }\n')
    check('MediaDecodeXPC', sorted((ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC').glob('*.swift')), emit=True)
    check('SwiftSignalKit', sorted((ROOT / 'submodules/telegram-ios/submodules/SSignalKit/SwiftSignalKit/Source').glob('*.swift')), emit=True)
    source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedMediaInput.swift').read_text().replace('import Postbox\n', '').replace('import TelegramCore\n', '')
    input_file = directory / 'Input.swift'
    input_file.write_text(source)
    fixtures = directory / 'Fixtures.swift'
    fixtures.write_text((ROOT / 'tools/tests/media-production/InputFixtures.swift').read_text().split('public enum MediaTrackFrameType', 1)[0])
    check('TelegramMedia', [input_file, fixtures], emit=True)
    player = directory / 'Player.swift'
    player.write_text("import CoreMedia\npublic enum MediaTrackFrameType { case video, audio }\npublic struct MediaTrackFrame { public init(type: MediaTrackFrameType, sampleBuffer: CMSampleBuffer, resetDecoder: Bool, decoded: Bool) {} }\n")
    check('TelegramMediaPlayer', [player], emit=True)
    check('TelegramMedia', [input_file, fixtures, ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedVideoSource.swift'])
    source = (ROOT / 'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift').read_text()
    functions = '\n'.join(function(source, signature) for signature in [
        'private func requiresIsolatedVideoThumbnail(',
        'private func isolatedThumbnailRepresentation(',
        'private func fetchCachedVideoFirstFrameRepresentation(account: Account, resource: MediaResource, resourceData:',
        'private func fetchCachedVideoFirstFrameRepresentation(account: Account, resource: MediaResource, representation:',
    ])
    callers = directory / 'Callers.swift'
    callers.write_text('''import Foundation
import AppKit
import AVFoundation
import ImageIO
import CoreServices
import SwiftSignalKit
import TelegramMedia
protocol MediaResource {}
struct ResourceId { let stringRepresentation = "resource" }
extension MediaResource { var id: ResourceId { ResourceId() } }
struct LocalFileMediaResource: MediaResource {}
struct LocalFileReferenceMediaResource: MediaResource {}
struct LocalFileVideoMediaResource: MediaResource {}
struct LocalFileGifMediaResource: MediaResource {}
struct LocalBundleResource: MediaResource {}
struct MediaResourceData { let storagePath: String }
struct CachedVideoFirstFrameRepresentation {}
enum CachedMediaResourceRepresentationResult { case temporaryPath(String) }
enum FetchVideoFirstFrameError { case generic }
struct Account { let postbox: Postbox }
struct Postbox { let mediaBox: MediaBox }
struct MediaBox {
    func resourceRangesStatus(_ resource: MediaResource) -> Signal<Int, NoError> { .never() }
    func resourceData(_ resource: MediaResource) -> Signal<MediaResourceData, NoError> { .never() }
}
let cacheThreadPool = ThreadPool(threadCount: 1, threadPriority: 0.1)
func mediaBoxAsset(path: String, pathExtension: String) -> AVURLAsset { AVURLAsset(url: URL(fileURLWithPath: path)) }
''' + functions)
    check('TelegramMediaUtils', [callers])
    native = directory / 'MediaDecodeFFmpeg'
    native.mkdir()
    header = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeFFmpeg/include/MediaDecodeFFmpeg.h'
    (native / 'module.modulemap').write_text('module MediaDecodeFFmpeg { header "' + str(header) + '" export * }\n')
    check('HLSPlayback', sorted((ROOT / 'packages/HLSPlayback/Sources/HLSPlayback').glob('*.swift')), emit=True)
    check('MediaDecodeServer', sorted((ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer').glob('*.swift')), emit=True)
    baseline = Path(os.environ['MEDIA_LAB_BASELINE_PACKAGE']) if os.environ.get('MEDIA_LAB_BASELINE_PACKAGE') else directory / 'baseline'
    if not (baseline / 'Sources/Postbox').exists():
        subprocess.run(['python3', str(ROOT / 'tools/tests/media-lab/prepare_baseline.py'), str(ROOT), str(baseline)], check=True, stdout=subprocess.DEVNULL)
    check('Postbox', sorted((baseline / 'Sources/Postbox').glob('*.swift')), emit=True)
    check('MediaDecodeLab', sorted((ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeLab').glob('*.swift')))
    backend = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeFFmpeg'
    native_command = ['xcrun', 'clang', '-fsyntax-only', '-target', 'x86_64-apple-macos10.13', '-I', str(backend / 'include'), '-I', str(ROOT / 'core-xprojects/FFmpeg/build/ffmpeg/include'), str(backend / 'MediaDecodeFFmpeg.c')]
    for flags in [[], ['-DMEDIA_DECODE_LAB_FAULTS']]:
        subprocess.run(native_command + flags, env=environment, check=True)
    print('macOS 10.13 x86_64: client, server, lab, exact TelegramMedia input and TelegramMediaUtils thumbnail callers passed; native backend syntax passed with and without fault injection')
