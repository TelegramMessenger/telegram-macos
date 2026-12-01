from pathlib import Path
import unittest
from test_round4 import ROOT, swift


class StreamMemoryTests(unittest.TestCase):
    def test_pool_storage_stays_charged_after_client_release(self):
        program = '''import Foundation
let budget = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 100)
let owner = UUID(), thumbnail = UUID()
precondition(budget.reserveWorking(owner: owner, bytes: 20))
precondition(budget.resizeWorking(owner: owner, bytes: 40))
precondition(!budget.resizeWorking(owner: owner, bytes: 101))
precondition(budget.reservedBytes == 40)
precondition(budget.reserve(owner: owner, surface: 1, bytes: 50))
precondition(budget.reserve(owner: owner, surface: 1, bytes: 50))
budget.release(owner: owner, surface: 1)
precondition(budget.reservedBytes == 90)
precondition(!budget.reserveWorking(owner: thumbnail, bytes: 20))
budget.release(owner: owner, surface: 1)
precondition(budget.reserveWorking(owner: thumbnail, bytes: 60))
precondition(budget.reservedBytes == 100)
budget.releaseWorking(owner: thumbnail)
budget.releaseWorking(owner: owner)
precondition(budget.reservedBytes == 0)
precondition(!budget.resizeWorking(owner: owner, bytes: 1))
'''
        result = swift(program, [ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeResources.swift'])
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_native_pool_and_decoder_allocations_enter_shared_budget(self):
        native = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeFFmpeg/MediaDecodeFFmpeg.c').read_text()
        service = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeService.swift').read_text()
        self.assertIn('MDDecoderSetOutputBudget', native)
        self.assertIn('MDDecoderOpenInputWithBudget', service)
        self.assertIn('MDDecoderOpenWithBudget', service)
        opening = native.split('static bool open_stream_codec', 1)[1].split('static bool header_has_stream_info', 1)[0]
        self.assertLess(opening.index('reserveWorking'), opening.index('avcodec_open2'))
        destroy = service.split('private func destroy(', 1)[1].split('func timing(', 1)[0]
        self.assertLess(destroy.index('MDDecoderClose'), destroy.index('releaseWorking'))
        self.assertIn('releaseOutputPool', native)


if __name__ == '__main__':
    unittest.main()
