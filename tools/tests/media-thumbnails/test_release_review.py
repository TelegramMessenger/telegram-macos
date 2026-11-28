from pathlib import Path
import unittest
from test_round4 import ROOT, swift


SERVER = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer'


class ReleaseReviewTests(unittest.TestCase):
    def test_unscaled_chroma_is_independent_of_display_rotation(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeImages.swift').read_text().split('    public static func preparedImage(', 1)[0] + '}\n'
        program = '''
var storage: CVPixelBuffer?
precondition(CVPixelBufferCreate(nil, 128, 96, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &storage) == kCVReturnSuccess)
let buffer = storage!
CVPixelBufferLockBaseAddress(buffer, [])
memset(CVPixelBufferGetBaseAddressOfPlane(buffer, 0), 100, CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) * 96)
let chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!.assumingMemoryBound(to: UInt8.self)
for y in 0 ..< 48 { for x in 0 ..< 64 {
    chroma[y * CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) + x * 2] = (x / 4 + y / 4) % 2 == 0 ? 64 : 192
    chroma[y * CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) + x * 2 + 1] = 128
} }
CVPixelBufferUnlockBaseAddress(buffer, [])
let rotation = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0)
let upright = MediaDecodeImages.firstFrameImage(buffer, transform: .identity, aspect: 1, maximumSize: CGSize(width: 800, height: 800))!
let rotated = MediaDecodeImages.firstFrameImage(buffer, transform: rotation, aspect: 1, maximumSize: CGSize(width: 800, height: 800))!
let context = CGContext(data: nil, width: 96, height: 128, bitsPerComponent: 8, bytesPerRow: 96 * 4, space: upright.colorSpace!, bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
let (transform, _) = MediaDecodeImages.firstFrameGeometry(size: CGSize(width: 128, height: 96), transform: rotation, aspect: 1, maximumSize: CGSize(width: 800, height: 800))!
context.concatenate(transform)
context.draw(upright, in: CGRect(x: 0, y: 0, width: 128, height: 96))
let expected = context.makeImage()!.dataProvider!.data! as Data
let actual = rotated.dataProvider!.data! as Data
let mse = zip(expected, actual).reduce(0.0) { $0 + pow(Double($1.0) - Double($1.1), 2) } / Double(expected.count)
precondition(mse == 0 || 10 * log10(255 * 255 / mse) >= 35, "Display rotation changed unscaled chroma reconstruction")
'''
        result = swift(source + program)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_thirty_sticker_codec_allocations_do_not_count_resident_bytes_twice(self):
        source = (SERVER / 'MediaDecodeService.swift').read_text()
        for method, end in [('func open(_ file:', 'func openAsset('), ('func openInput(', 'func read(')]:
            body = source.split(method, 1)[1].split(end, 1)[0]
            callback = 'let accepted = MediaDecodeSession.surfaceBudget.' + body.split('let accepted = MediaDecodeSession.surfaceBudget.', 1)[1].split('return accepted', 1)[0] + 'return accepted'
            program = '''import Foundation
let mib = 1024 * 1024
var resident = 20 * mib
enum MediaDecodeLimits { static let busy = Int64(-2) }
final class Entry { let reservation = UUID(); var openFailure: Int64 = 0; var workingMaterialized = false }
enum MediaDecodeSession {
    static let surfaceBudget = MediaDecodeSurfaceBudget(maximumBytes: 432 * mib, maximumSurfaceBytes: 16 * mib, maximumResidentBytes: 448 * mib, residentBytes: { resident })
}
func reserve(_ entry: Entry, _ bytes: Int64) -> Bool {
CALLBACK
}
var entries: [Entry] = []
for _ in 0 ..< 30 {
    let entry = Entry()
    precondition(MediaDecodeSession.surfaceBudget.reserveWorking(owner: entry.reservation, bytes: 4 * mib))
    precondition(reserve(entry, Int64(11 * mib)), "Healthy sticker codec was rejected")
    resident += 9 * mib
    entries.append(entry)
}
for entry in entries {
    for surface in 1 ... 6 {
        precondition(MediaDecodeSession.surfaceBudget.reserveAllocation(owner: entry.reservation, bytes: 400000))
        resident += 400000
        precondition(MediaDecodeSession.surfaceBudget.reserve(owner: entry.reservation, surface: UInt32(surface), bytes: 400000))
    }
}
precondition(!MediaDecodeSession.surfaceBudget.reserveWorking(owner: UUID(), bytes: 100 * mib))
for entry in entries {
    MediaDecodeSession.surfaceBudget.release(owner: entry.reservation)
    MediaDecodeSession.surfaceBudget.releaseWorking(owner: entry.reservation)
}
precondition(MediaDecodeSession.surfaceBudget.reservedBytes == 0)
print("30 sticker opens and 180 retained surfaces, bounded memory, no busy replies")
'''.replace('CALLBACK', callback)
            result = swift(program, [SERVER / 'MediaDecodeResources.swift'])
            self.assertEqual(result.returncode, 0, method + result.stdout + result.stderr)

    def test_batch_reclamation_runs_once_after_the_queue_drains(self):
        program = '''import Foundation
let queue = DispatchQueue(label: "test")
let entered = DispatchSemaphore(value: 0), unblock = DispatchSemaphore(value: 0), finished = DispatchSemaphore(value: 0)
var reclaims = 0, completed = 0
let admission = MediaDecodeWorkAdmission(queue: queue, maximumPending: 64, maximumConcurrent: 1, didFinish: { precondition(completed == 64, "Reclaimed during a pending batch"); reclaims += 1; finished.signal() })
admission.perform({ preconditionFailure() }) { entered.signal(); unblock.wait(); completed += 1 }
precondition(entered.wait(timeout: .now() + 1) == .success)
for _ in 1 ..< 64 { admission.perform({ preconditionFailure() }) { completed += 1 } }
unblock.signal()
precondition(finished.wait(timeout: .now() + 2) == .success)
queue.sync { precondition(reclaims == 1, "Allocator reclamation ran between queued previews") }
'''
        result = swift(program, [SERVER / 'MediaDecodeResources.swift'])
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == '__main__':
    unittest.main()
