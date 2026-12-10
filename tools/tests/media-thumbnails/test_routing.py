from pathlib import Path
import sys
import unittest

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / 'tools/tests/media-production'))


class ReceivedThumbnailRoutingTests(unittest.TestCase):
    def test_both_received_first_frame_entry_points_use_isolation(self):
        source = (ROOT / 'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift').read_text()
        for signature in ['resourceData: MediaResourceData)', 'representation: CachedVideoFirstFrameRepresentation)']:
            body = source.split('private func fetchCachedVideoFirstFrameRepresentation(account: Account, resource: MediaResource, ' + signature, 1)[1].split('\nprivate func ', 1)[0]
            self.assertIn('if requiresIsolatedVideoThumbnail(resource)', body)
            self.assertIn('isolatedThumbnailRepresentation(', body)

    def test_received_thumbnail_never_selects_the_avfoundation_service_api(self):
        source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedMediaInput.swift').read_text().split('public func isolatedMediaThumbnail', 1)[1]
        self.assertNotIn('MediaDecodeClient.shared.thumbnail', source)
        self.assertIn('MediaDecodeClient.shared.firstFrame', source)

    def test_signed_runner_references_existing_scripts(self):
        import re
        source = (ROOT / 'tools/tests/media-lab/signed-run.sh').read_text()
        for name in re.findall(r'"\$lab_dir/([^" ]+\.py)"', source):
            self.assertTrue((ROOT / 'tools/tests/media-lab' / name).is_file(), name)


if __name__ == '__main__':
    unittest.main()
