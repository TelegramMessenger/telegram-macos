from pathlib import Path
import unittest
from test_round4 import ROOT, swift


class Round3ReviewTests(unittest.TestCase):
    def test_resident_overhead_and_unallocated_reservations_are_additive(self):
        program = """import Foundation
var resident = 80
let budget = MediaDecodeSurfaceBudget(maximumBytes: 200, maximumSurfaceBytes: 100, maximumResidentBytes: 120, residentBytes: { resident })
let first = UUID(), second = UUID()
precondition(budget.reserveWorking(owner: first, bytes: 30))
precondition(!budget.reserveWorking(owner: second, bytes: 30), "Unallocated reservations lost the resident overhead")
precondition(!budget.resizeWorking(owner: first, bytes: 50))
precondition(!budget.waitForWorking(owner: second, bytes: 30, cancelled: { false }))
precondition(!budget.reserve(owner: second, surface: 1, bytes: 30))
budget.releaseWorking(owner: first)
precondition(budget.reserveWorking(owner: second, bytes: 30))
budget.releaseWorking(owner: second)
precondition(budget.reservedBytes == 0)
"""
        result = swift(program, [ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeResources.swift'])
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_resident_growth_cannot_spend_another_openers_pending_bytes(self):
        program = """import Foundation
var resident = 20
let budget = MediaDecodeSurfaceBudget(maximumBytes: 200, maximumSurfaceBytes: 100, maximumResidentBytes: 120, residentBytes: { resident })
let first = UUID(), second = UUID()
precondition(budget.reserveWorking(owner: first, bytes: 70))
resident = 80
precondition(!budget.reserveWorking(owner: second, bytes: 30), "An opener spent another opener's pending allocation")
budget.materializeWorking(owner: first)
precondition(budget.reserveWorking(owner: second, bytes: 20))
budget.releaseWorking(owner: first)
budget.releaseWorking(owner: second)
precondition(budget.reservedBytes == 0)
"""
        result = swift(program, [ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeResources.swift'])
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_surface_allocation_converts_its_pending_charge_without_double_counting_rss(self):
        program = """import Foundation
var resident = 20
let budget = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 100, maximumResidentBytes: 120, residentBytes: { resident })
let owner = UUID()
precondition(budget.reserveAllocation(owner: owner, bytes: 80))
precondition(!budget.reserveAllocation(owner: UUID(), bytes: 30))
resident = 100
precondition(budget.reserve(owner: owner, surface: 1, bytes: 75))
precondition(budget.reservedBytes == 75)
precondition(budget.reserve(owner: owner, surface: 1, bytes: 75))
precondition(!budget.reserveAllocation(owner: owner, bytes: 30))
budget.release(owner: owner, surface: 1)
budget.release(owner: owner, surface: 1)
resident = 20
precondition(budget.reserveAllocation(owner: owner, bytes: 80))
budget.releaseAllocation(owner: owner)
precondition(budget.reservedBytes == 0)
precondition(budget.reserveAllocation(owner: owner, bytes: 20))
precondition(!budget.reserve(owner: owner, surface: 2, bytes: 30))
precondition(budget.reservedBytes == 0)
precondition(budget.reserveAllocation(owner: owner, bytes: 20))
budget.release(owner: owner)
precondition(budget.reservedBytes == 0)
"""
        result = swift(program, [ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeResources.swift'])
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_thumbnail_source_dimensions_are_validated_independently_of_pixels(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeImages.swift').read_text().split('    public static func preparedImage(', 1)[0] + '}\n'
        program = """
for size in [CGSize.zero, CGSize(width: -1, height: 10), CGSize(width: Double.nan, height: 10), CGSize(width: 10, height: Double.infinity), CGSize(width: 131073, height: 10)] {
    precondition(MediaDecodeImages.validatedSourceSize(size) == nil)
}
var buffer: CVPixelBuffer?
precondition(CVPixelBufferCreate(nil, 800, 450, kCVPixelFormatType_32BGRA, nil, &buffer) == kCVReturnSuccess)
precondition(MediaDecodeImages.thumbnailSourceSize(buffer!) == nil)
CVBufferSetAttachment(buffer!, "org.telegram.MediaDecode.sourceSize" as CFString, [1920.0, 1080.0] as CFArray, .shouldPropagate)
precondition(MediaDecodeImages.thumbnailSourceSize(buffer!) == CGSize(width: 1920, height: 1080))
CVBufferSetAttachment(buffer!, "org.telegram.MediaDecode.sourceSize" as CFString, [Double.nan, 1080.0] as CFArray, .shouldPropagate)
precondition(MediaDecodeImages.thumbnailSourceSize(buffer!) == nil)
"""
        result = swift(source + program)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_sticker_open_avoids_redundant_prefetch(self):
        source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedVideoSource.swift').read_text()
        self.assertIn('prefetchVideo: false', source)


if __name__ == '__main__':
    unittest.main()
