from pathlib import Path
import unittest
from test_round4 import ROOT, swift


class Round5Tests(unittest.TestCase):
    def test_resampling_matches_single_native_rgb_draw(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeImages.swift').read_text().split('    public static func preparedImage(', 1)[0] + '}\n'
        program = '''import Foundation
import CoreVideo
import CoreGraphics
var storage: CVPixelBuffer?
precondition(CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_32BGRA, nil, &storage) == kCVReturnSuccess)
let buffer = storage!
CVPixelBufferLockBaseAddress(buffer, [])
let bytes = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
for y in 0 ..< 1080 { for x in 0 ..< 1920 {
    let offset = y * CVPixelBufferGetBytesPerRow(buffer) + x * 4
    bytes[offset] = UInt8((x / 8) % 256)
    bytes[offset + 1] = UInt8((y / 4) % 256)
    bytes[offset + 2] = UInt8((x / 16 + y / 8) % 256)
    bytes[offset + 3] = 255
} }
CVPixelBufferUnlockBaseAddress(buffer, [])
let native = MediaDecodeImages.thumbnailImage(buffer)!
let (transform, size) = MediaDecodeImages.firstFrameGeometry(size: CGSize(width: 1920, height: 1080), transform: .identity, aspect: 1, maximumSize: CGSize(width: 800, height: 800))!
let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: native.colorSpace!, bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
context.interpolationQuality = .low
context.concatenate(transform)
context.draw(native, in: CGRect(x: 0, y: 0, width: 1920, height: 1080))
let expected = context.makeImage()!
let actual = MediaDecodeImages.firstFrameImage(buffer, transform: .identity, aspect: 1, maximumSize: CGSize(width: 800, height: 800))!
func pixels(_ image: CGImage) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    bytes.withUnsafeMutableBytes { storage in
        let context = CGContext(data: storage.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return bytes
}
let delta = zip(pixels(expected), pixels(actual)).map { abs(Double($0) - Double($1)) }
let mae = delta.reduce(0, +) / Double(delta.count)
let maxError = delta.max()!
let mse = delta.reduce(0) { $0 + $1 * $1 } / Double(delta.count)
let psnr = mse == 0 ? 1000 : 10 * log10(255 * 255 / mse)
print("native RGB resampling: MAE", mae, "maximum", maxError, "PSNR", psnr)
fflush(stdout)
precondition(mae <= 2 && maxError <= 32 && psnr >= 40)
var wide: CVPixelBuffer?
precondition(CVPixelBufferCreate(nil, 4096, 1, kCVPixelFormatType_32BGRA, nil, &wide) == kCVReturnSuccess)
precondition(MediaDecodeImages.firstFrameImage(wide!, transform: .identity, aspect: 1, maximumSize: CGSize(width: 4096, height: 1)) == nil, "Output must retain its 2048-pixel bound")
'''
        result = swift(source + program)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        print(result.stdout.strip())

    def test_working_memory_shares_surface_budget_and_releases(self):
        program = '''import Foundation
let budget = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 100)
let stream = UUID(), first = UUID(), second = UUID()
precondition(budget.reserve(owner: stream, surface: 1, bytes: 30))
precondition(budget.reserveWorking(owner: first, bytes: 60))
precondition(budget.reservedBytes == 90)
precondition(!budget.reserveWorking(owner: second, bytes: 20))
precondition(!budget.reserve(owner: stream, surface: 2, bytes: 20))
budget.releaseWorking(owner: first)
precondition(budget.reserveWorking(owner: second, bytes: 70))
precondition(budget.reservedBytes == 100)
budget.release(owner: stream)
budget.releaseWorking(owner: second)
precondition(budget.reservedBytes == 0)
precondition(!budget.reserveWorking(owner: first, bytes: 101))
precondition(!budget.reserveWorking(owner: first, bytes: -1))
'''
        result = swift(program, [ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeResources.swift'])
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_budget_wait_is_cancellable_and_releases_capacity(self):
        program = 'import Foundation\nlet budget = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 100)\nlet owner = UUID()\nprecondition(budget.reserveWorking(owner: owner, bytes: 100))\nlet done = DispatchSemaphore(value: 0)\nlet lock = NSLock()\nvar cancel = false\nDispatchQueue.global().async {\n    precondition(!budget.waitForWorking(owner: UUID(), bytes: 50, cancelled: { lock.lock(); defer { lock.unlock() }; return cancel }))\n    done.signal()\n}\nlock.lock(); cancel = true; lock.unlock()\nprecondition(done.wait(timeout: .now() + 1) == .success)\nprecondition(budget.reservedBytes == 100)\nDispatchQueue.global().async {\n    let next = UUID()\n    precondition(budget.waitForWorking(owner: next, bytes: 100, cancelled: { false }))\n    budget.releaseWorking(owner: next)\n    done.signal()\n}\nbudget.releaseWorking(owner: owner)\nprecondition(done.wait(timeout: .now() + 1) == .success)\nprecondition(budget.reservedBytes == 0)\n'
        result = swift(program, [ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeResources.swift'])
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_signed_run_keeps_native_parity_artifacts_and_new_regressions(self):
        runner = (ROOT / 'tools/tests/media-lab/signed-run.sh').read_text()
        self.assertIn('test_round5.py', runner)
        main = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeLab/main.swift').read_text()
        self.assertIn('mediaLabSaveThumbnailPair', main)
        pixels = (ROOT / 'tools/tests/media-thumbnails/run-pixels.py').read_text()
        self.assertIn('prores.mov', pixels)
        self.assertIn('h264-trimmed.mp4', pixels)


if __name__ == '__main__':
    unittest.main()
