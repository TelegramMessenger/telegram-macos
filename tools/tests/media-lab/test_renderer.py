from pathlib import Path
import os
import contextlib
import json
import subprocess
import shutil
import tempfile
import struct
import unittest
from prepare_baseline import prepare
from prepare_renderer import generated

ROOT = Path(__file__).resolve().parents[3]
LAB = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeLab'


def current_frame_cache(text):
    player = ROOT / 'packages/LottiePlayer/Sources/LottiePlayer'
    current = generated()
    for start, end in [
        ('private func canMakeDirectFrameImage', 'public enum RenderFrameResult'),
        ('private final class WebmExportRenderer', 'private let enableDifference'),
        ('private let enableDifference', 'private let lottieInitializationQueue:'),
        ('    private func refill() {', '    func read(_ completion:'),
    ]:
        text = text[:text.index(start)] + current[current.index(start):current.index(end)] + text[text.index(end):]
    support = (player / 'LottieFrameBufferPool.swift').read_text()
    support += (ROOT / 'packages/IdentifiedEquatable/Sources/IdentifiedEquatable/ValueEquatable.swift').read_text()
    palette = ROOT / 'packages/ColorPalette/Sources/ColorPalette/ContentFilter.swift'
    support += palette.read_text().split('public enum ThemeFontFamily', 1)[0]
    support += '\nprivate struct FrameCachePresentation { let contentFilter = ContentFilter.none }\nprivate let presentation = FrameCachePresentation()\n'
    display = 'case .temporaryLZ4: supplyment = '
    old_display = text.split(display, 1)[1].splitlines()[0]
    new_display = current.split(display, 1)[1].splitlines()[0]
    text = text.replace(display + old_display, display + new_display)
    initializer = (player / 'LottiePlayer.swift').read_text().split('fileprivate func initialize(waitingForService:', 1)[1]
    export = initializer.split('case .webm:', 1)[1].split('fileSupplyment = ', 1)[1].splitlines()[0]
    old_export = 'let supplyment = LottieFileSupplyment(animation, bufferSize: animation.bufferSize, queue: Queue())'
    if text.count(old_export) != 1:
        raise ValueError('WebM export cache constructor missing from renderer host')
    new_export = export.replace('(self, bufferSize: bufferSize', '(animation, bufferSize: animation.bufferSize')
    return text.replace(old_export, 'let supplyment = ' + new_export), support


class RendererTests(unittest.TestCase):
    def test_production_refill_finishes_both_layouts_with_scaled_frames(self):
        with (contextlib.nullcontext(os.environ['MEDIA_RENDER_TEST_DIR']) if 'MEDIA_RENDER_TEST_DIR' in os.environ else tempfile.TemporaryDirectory(prefix='media-renderer-')) as directory:
            directory = Path(directory)
            prepare(ROOT, directory / 'Baseline')
            sources = directory / 'Sources'
            sources.mkdir(exist_ok=True)
            for name in ['WebMProduction.swift', 'WebMInput.swift', 'EncryptedFixtures.swift', 'WebMSamples.swift', 'ScheduledSource.swift', 'SampleBuffers.swift', 'Measurements.swift']:
                (sources / name).write_bytes((LAB / name).read_bytes())
            renderer = sources / 'WebMProduction.swift'
            text = renderer.read_text()
            bench = os.environ.get('MEDIA_FRAME_CACHE_BENCH_BINARY')
            probe = ''
            if bench:
                text, support = current_frame_cache(text)
                probe = support + Path(__file__).with_name('frame-cache-memory.swift').read_text()
            head, tail = text.rsplit('#else', 1)
            control = r'''
func mediaLabFinishedCacheControl() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    LottieData.directoryOverride = directory.path + "/"
    defer { LottieData.directoryOverride = nil; try? FileManager.default.removeItem(at: directory) }
    let animation = LottieAnimation(size: CGSize(width: 8, height: 8), key: .init(id: UUID().uuidString), compressed: Data("missing.webm".utf8), runOnQueue: MediaLabWebMRuntime.animationQueue)
    let pixels = Data(repeating: 42, count: animation.bufferSize)
    autoreleasepool {
        let cache = LottieFileSupplyment(animation, bufferSize: animation.bufferSize, queue: Queue())
        cache.initialize(fps: 7, startFrame: 0, endFrame: 2)
        cache.addFrame(nil, (pixels, 0))
        cache.addFrame(nil, (pixels, 1))
        cache.markFinished()
        precondition(cache.endFrame == 2)
    }
    let preparation = MediaLabWebMPreparation(animation: animation)
    animation.runOnQueue.justDispatch { preparation.startInitialization() }
    guard let container = try preparation.ready.wait() else { fatalError("Actual cached WebM initialization failed") }
    precondition(container.fps == 7 && container.endFrame == 2)
    guard case let .value(frame) = container.renderResult(at: 0, frames: [], previousFrame: nil) else { fatalError("Actual cached WebM frame missing") }
    precondition(frame.data == pixels && frame.duration == 1.0 / 7.0)
    print("Actual production cached WebM initialization: FPS, end frame and LZFSE pixels verified without a decoder")
}
'''
            renderer.write_text(head + control + probe + '#else' + tail)
            main = (LAB / 'main.swift').read_text()
            reply = main[main.index('final class MediaLabReply'):main.index('func directDecode')]
            support = '''import Foundation
import CoreMedia
import MediaDecodeXPC
''' + reply + '''
enum MediaLabFailure: Error { case message(String) }

final class MediaLabPlayback {
    private let lock = NSLock()
    private var frames = 0
    private let side: Int
    init(videoCount: Int, hasAudio: Bool, emoji: Bool) throws { side = emoji ? 72 : 192 }
    func enqueue(_ sample: CMSampleBuffer, track: Int, audio: Bool) throws {
        guard let image = CMSampleBufferGetImageBuffer(sample), CVPixelBufferGetWidth(image) == side, CVPixelBufferGetHeight(image) == side else { throw MediaLabFailure.message("wrong render size") }
        lock.lock(); frames += 1; lock.unlock()
    }
    func finish() -> [String: Any] { ["video_frames": frames] }
}
'''
            (sources / 'Support.swift').write_text(support.replace('import CoreMedia', 'import CoreMedia\nimport CoreVideo'))
            fixture = ROOT / 'submodules/telegram-ios/Telegram/WatchApp/Assets/SampleStickers/sticker_vp9.webm'
            fractional = []
            original = fixture.read_bytes()
            offset = original.index(bytes.fromhex('2383e384')) + 4
            for rate in [7.5, 29.97]:
                data = bytearray(original)
                data[offset:offset + 4] = struct.pack('>f', rate)
                path = directory / f'sticker-{rate}.webm'
                path.write_bytes(data)
                fractional.append(str(path))
            program = r'''import Foundation
import CoreVideo
import MediaLabBeta
import MediaDecodeFFmpeg
for (path, rate) in [(FRACTIONAL0, 7.5), (FRACTIONAL1, 29.97)] {
    let beta = SoftwareVideoSource(path: path, hintVP9: true, unpremultiplyAlpha: false, useHardwareAcceleration: false)
    let fd = open(path, O_RDONLY)
    guard fd >= 0, let decoder = MDDecoderOpen(fd, true, false) else { fatalError("Fractional fixture open") }
    close(fd)
    let info = MDDecoderGetInfo(decoder)
    precondition(abs(info.frameRate - rate) < 0.00001)
    precondition(Int(info.frameRate) == beta.getFramerate())
    MDDecoderClose(decoder)
}
print("Fractional WebM FPS matches unchanged beta: 7.5 -> 7, 29.97 -> 29")
let cacheControl = DispatchGroup()
cacheControl.enter()
Thread.detachNewThread {
    defer { cacheControl.leave() }
    do { try mediaLabFinishedCacheControl() } catch { fatalError("Cache control failed: \(error)") }
}
precondition(cacheControl.wait(timeout: .now() + 5) == .success)
var probe: CVPixelBuffer?
if CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &probe) != kCVReturnSuccess { exit(77) }
let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: directory) }
let encrypted = try MediaLabEncryptedFixtures(directory: directory)
defer { withExtendedLifetime(encrypted) {} }
let protected = try encrypted.write(Data(contentsOf: URL(fileURLWithPath: PATH)), name: "sticker.webm")
for path in [PATH, protected.path] {
for (count, emoji) in [(30, false), (20, true)] {
    let result = mediaLabWebMPlayback(client: nil, path: path, videoCount: count, emoji: emoji)
    if result["error"] != nil { fputs("render failure: \(result)\n", stderr); exit(1) }
    if result["video_frames"] as? Int != count * 24 { fputs("frame count: \(result)\n", stderr); exit(1) }
    let cached = result["cached_playback"] as! [String: Any]
    precondition(cached["error"] == nil, "Cached initialization failed: \(cached)")
    precondition(cached["video_frames"] as? Int == count * 24)
    precondition(cached["cache_state"] as? String == "finished")
    precondition((cached["first_frame_ms"] as? Double ?? 0) > 0)
    precondition((result["first_frame_ms"] as? Double ?? 0) > 0)
    precondition((result["p95_render_ms"] as? Double ?? 0) > 0)
    print("production refill baseline count=\(count) result=\(result)")
}
}
'''.replace('FRACTIONAL0', '"' + fractional[0] + '"').replace('FRACTIONAL1', '"' + fractional[1] + '"').replace('PATH', '"' + str(fixture) + '"')
            if bench:
                program = 'import Foundation\nif CommandLine.arguments.count > 1 { runMediaLabFrameCacheMemory(path: ' + json.dumps(str(fixture)) + ') }\n' + program
            (sources / 'main.swift').write_text(program)
            manifest = '''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "RendererTest", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "MEDIA"), .package(path: "Baseline")], targets: [.executableTarget(name: "RendererTest", dependencies: [.product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"), .product(name: "MediaDecodeServer", package: "MediaDecodeXPC"), .product(name: "MediaLabBeta", package: "Baseline"), .product(name: "MediaLabPostbox", package: "Baseline")], path: "Sources")])
'''.replace('MEDIA', str(ROOT / 'packages/MediaDecodeXPC'))
            (directory / 'Package.swift').write_text(manifest)
            environment = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-renderer-clang', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-renderer-clang')
            result = subprocess.run(['swift', 'run', '--build-system', 'native', '--package-path', str(directory), '--disable-sandbox', '-c', 'release', '--jobs', '4', 'RendererTest'], env=environment, capture_output=True, text=True, timeout=120)
            if result.returncode == 77 and os.environ.get("MEDIA_BACKEND_SKIP_SURFACE_TESTS") != "0":
                print(result.stdout.strip())
                self.skipTest("IOSurface allocation unavailable; signed runner requires this test")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn('count=30', result.stdout)
            self.assertIn('count=20', result.stdout)
            if bench:
                shutil.copy2(directory / '.build/release/RendererTest', bench)
            print(result.stdout.strip())


if __name__ == '__main__':
    unittest.main()
