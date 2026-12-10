import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest
from test_round4 import ROOT, NATIVE, swift


class Round2ReviewTests(unittest.TestCase):
    def test_gallery_dimensions_never_parse_received_video(self):
        source = (ROOT / 'packages/GalleryUI/Sources/GalleryUI/MGalleryVideoItem.swift').read_text()
        getter = source.split('public var dimensions: CGSize?', 1)[1].split('public override var notFittedSize', 1)[0]
        self.assertNotIn('mediaBoxAsset', getter)
        self.assertNotIn('tracks(withMediaType:', getter)
        self.assertIn('isolatedMediaThumbnail', source)
        self.assertIn('dimensionsDisposable.dispose()', source)
        self.assertIn('dimensionsDisposable.set(nil)', source)

    def test_contention_releases_all_eight_workers(self):
        resources = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeResources.swift'
        program = '''import Foundation
let budget = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 100)
let sticker = UUID()
precondition(budget.reserveWorking(owner: sticker, bytes: 100))
let group = DispatchGroup()
let started = DispatchTime.now()
for _ in 0 ..< 8 {
    group.enter()
    DispatchQueue.global().async {
        precondition(!budget.waitForWorking(owner: UUID(), bytes: 80, cancelled: { false }))
        group.leave()
    }
}
precondition(group.wait(timeout: .now() + 1) == .success, "All thumbnail workers remained blocked behind a persistent sticker")
precondition(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds < 1_000_000_000)
budget.releaseWorking(owner: sticker)
let healthy = UUID()
precondition(budget.waitForWorking(owner: healthy, bytes: 80, cancelled: { false }))
budget.releaseWorking(owner: healthy)
precondition(budget.reservedBytes == 0)
'''
        result = swift(program, [resources])
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_cancelled_range_read_releases_service_worker(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeService.swift').read_text()
        reader = source[source.index('private final class MediaDecodeInputReader'):source.index('private final class MediaDecodeSession')]
        program = """import Foundation
protocol MediaDecodeInputXPC { func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) }
let flagLock = NSLock()
func MDAtomicLoad32(_ p: UnsafeMutableRawPointer) -> UInt32 { flagLock.lock(); defer { flagLock.unlock() }; return p.load(as: UInt32.self) }
final class MediaDecodeWatchdog {
    static let shared = MediaDecodeWatchdog()
    func suspend(marker: UnsafeMutableRawPointer) {}
    func resume(marker: UnsafeMutableRawPointer) {}
}
final class Input: MediaDecodeInputXPC {
    let started = DispatchSemaphore(value: 0)
    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) { started.signal() }
}
""" + reader + """
let marker = UnsafeMutableRawPointer.allocate(byteCount: 16, alignment: 8)
marker.initializeMemory(as: UInt8.self, repeating: 0, count: 16)
defer { marker.deallocate() }
let input = Input()
private let reader = MediaDecodeInputReader(input: input, marker: marker, size: 100)
reader.reserveThumbnailMemory = { _ in true }
let done = DispatchSemaphore(value: 0)
DispatchQueue.global().async {
    var bytes = [UInt8](repeating: 0, count: 16)
    let result = bytes.withUnsafeMutableBufferPointer { reader.read(offset: 0, destination: $0.baseAddress!, count: 16) }
    precondition(result == -1)
    done.signal()
}
precondition(input.started.wait(timeout: .now() + 1) == .success)
flagLock.lock(); marker.advanced(by: 4).storeBytes(of: UInt32(1), as: UInt32.self); flagLock.unlock()
precondition(done.wait(timeout: .now() + 0.5) == .success)
precondition(reader.isCancelled)
"""
        result = swift(program)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_thumbnail_timeout_and_cancellation_reach_service(self):
        client = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeClient.swift').read_text()
        timeout = client.split('private func armTimeout', 1)[1].split('private func finish', 1)[0]
        self.assertIn('firstFrame', timeout)
        service = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeService.swift').read_text()
        self.assertIn('marker.advanced(by: 4)', service)
        self.assertIn('marker.advanced(by: 4)', client)
        self.assertIn('request.cancel()', (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedMediaInput.swift').read_text())

    def test_stream_pressure_is_retryable(self):
        service = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeService.swift').read_text()
        client = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeClient.swift').read_text()
        source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedVideoSource.swift').read_text()
        self.assertIn('MediaDecodeLimits.busy', service)
        self.assertIn('id == MediaDecodeLimits.busy', client)
        self.assertIn('case .failure(.busy)', source)

    def test_reclaim_runs_after_worker_autoreleases(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeResources.swift').read_text()
        self.assertIn('didFinish', source)
        self.assertLess(source.index('autoreleasepool { body() }'), source.index('self.didFinish()'))

    def test_resident_memory_counts_storage_outside_reservations(self):
        program = """import Foundation
var resident = 80
let budget = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 100, maximumResidentBytes: 120, residentBytes: { resident })
let owner = UUID()
precondition(!budget.reserveWorking(owner: owner, bytes: 50))
precondition(budget.reserveWorking(owner: owner, bytes: 30))
resident = 110
precondition(!budget.resizeWorking(owner: owner, bytes: 50))
precondition(!budget.reserve(owner: owner, surface: 1, bytes: 20))
resident = 30
precondition(budget.resizeWorking(owner: owner, bytes: 50))
precondition(budget.reserve(owner: owner, surface: 1, bytes: 20))
budget.release(owner: owner)
budget.releaseWorking(owner: owner)
precondition(budget.reservedBytes == 0)
"""
        result = swift(program, [ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeResources.swift'])
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_thumbnail_metadata_reservation_can_grow_after_contention(self):
        program = """import Foundation
let budget = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 100)
let thumbnail = UUID(), sticker = UUID()
precondition(budget.reserveWorking(owner: thumbnail, bytes: 4))
precondition(budget.reserveWorking(owner: sticker, bytes: 90))
precondition(!budget.waitForWorking(owner: thumbnail, bytes: 30, cancelled: { false }))
precondition(budget.reservedBytes == 94)
budget.releaseWorking(owner: sticker)
precondition(budget.waitForWorking(owner: thumbnail, bytes: 30, cancelled: { false }))
precondition(budget.reservedBytes == 30)
budget.releaseWorking(owner: thumbnail)
"""
        result = swift(program, [ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeResources.swift'])
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_sticker_busy_retries_then_opens_without_placeholder(self):
        source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedVideoSource.swift').read_text()
        method = 'static func open' + source.split('static func open', 1)[1].split('    public func takeFrame', 1)[0]
        program = """import Foundation
enum MediaDecodeError: Error { case busy, poisoned, rejected }
struct Frame {}
enum Output { case video(Frame) }
final class MediaDecodeStream {
    func read(_ completion: (Result<Output?, MediaDecodeError>) -> Void) { completion(.success(.video(Frame()))) }
    func close() {}
}
let lock = NSLock()
var opens = 0
var poison = false
func openIsolatedMedia(path: String, audio: Bool, hardware: Bool, prefetchVideo: Bool, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
    precondition(!prefetchVideo)
    lock.lock(); opens += 1; let attempt = opens; let terminal = poison; lock.unlock()
    completion(terminal ? .failure(.poisoned) : attempt < 4 ? .failure(.busy) : .success(MediaDecodeStream()))
}
final class IsolatedVideoSource {
    init(stream: MediaDecodeStream, first: Frame) {}
""" + method + """}
let done = DispatchSemaphore(value: 0)
IsolatedVideoSource.open(path: "healthy") { source in precondition(source != nil); done.signal() }
precondition(done.wait(timeout: .now() + 1) == .success)
lock.lock(); precondition(opens == 4); opens = 0; poison = true; lock.unlock()
IsolatedVideoSource.open(path: "culprit") { source in precondition(source == nil); done.signal() }
precondition(done.wait(timeout: .now() + 1) == .success)
lock.lock(); precondition(opens == 1); lock.unlock()
"""
        result = swift(program)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_sticker_prefetch_bounds_the_outer_handoff_queue(self):
        source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedVideoSource.swift').read_text()
        self.assertIn('prefetchVideo: false', source)
        self.assertIn('MediaDecodePrefetch(capacity: 1', source)

    def test_mjpeg_sample_description_and_decoder_are_preserved(self):
        program = r'''#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef int32_t (*MDInputRead)(void *, int64_t, uint8_t *, int32_t);
#include "MediaDecodeThumbnailInput.h"
int main(void) {
    const char *codecs[] = {"jpeg", "mjpa", "mjpb"};
    for (int i = 0; i < 3; i++) {
        uint8_t stsd[102] = {0};
        stsd[3] = sizeof(stsd);
        memcpy(stsd + 4, "stsd", 4);
        stsd[15] = 1;
        stsd[19] = 86;
        memcpy(stsd + 20, codecs[i], 4);
        stsd[49] = 32;
        stsd[51] = 24;
        MDThumbnailInput state = {0};
        assert(thumbnail_boxes(&state, stsd, sizeof(stsd), 0));
        assert(memcmp(stsd + 4, "stsd", 4) == 0);
        assert(state.frameWorkingBytes > 0);
    }
}
'''
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)
            (path / 'test.c').write_text(program)
            subprocess.run(['xcrun', 'clang', '-I', str(NATIVE), str(path / 'test.c'), '-o', str(path / 'test')], check=True)
            result = subprocess.run([str(path / 'test')], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
        source = (ROOT / 'core-xprojects/FFmpeg/ffmpeg/build.sh').read_text()
        decoders = re.search(r'--enable-decoder=([^\s]+)', source).group(1).split(',')
        for name in ['mjpeg', 'mjpegb']:
            self.assertIn(name, decoders)


if __name__ == '__main__':
    unittest.main()
