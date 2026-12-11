from pathlib import Path
import re
import sys
import unittest

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / 'tools/tests/media-thumbnails'))
from test_round4 import swift


class WebMGridMemoryTests(unittest.TestCase):
    def test_thirty_renderers_fit_with_decoder_and_surface_reservations(self):
        source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedVideoSource.swift').read_text()
        capacity = int(re.search(r'MediaDecodePrefetch\(capacity: (\d+)', source)[1])
        nested = 4 if 'prefetchVideo: true' in source else 0
        surfaces = capacity + nested + 2
        program = '''import Foundation
let budget = MediaDecodeSurfaceBudget(maximumBytes: 432 * 1024 * 1024, maximumSurfaceBytes: 16 * 1024 * 1024, maximumResidentBytes: 448 * 1024 * 1024)
let owners = (0..<30).map { _ in UUID() }
for owner in owners {
    precondition(budget.reserveWorking(owner: owner, bytes: 576 * 576 * 9 * 3 + 2 * 1024 * 1024))
    budget.materializeWorking(owner: owner)
}
for owner in owners {
    for surface in 1...SURFACES {
        precondition(budget.reserve(owner: owner, surface: UInt32(surface), bytes: 512 * 512 * 4), "30 uncached WebM renderers cannot coexist")
    }
}
for owner in owners { budget.release(owner: owner); budget.releaseWorking(owner: owner) }
precondition(budget.reservedBytes == 0)
'''.replace('SURFACES', str(surfaces))
        result = swift(program, [ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeResources.swift'])
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr[-1000:])


if __name__ == '__main__':
    unittest.main()
