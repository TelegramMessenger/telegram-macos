from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[3]


class ReviewTests(unittest.TestCase):
    def test_production_enables_mpeg4(self):
        source = (ROOT / 'core-xprojects/FFmpeg/ffmpeg/build.sh').read_text()
        decoders = re.search(r'--enable-decoder=([^\s]+)', source).group(1).split(',')
        self.assertIn('mpeg4', decoders)

    def test_lab_uses_production_decoder_list(self):
        source = (ROOT / 'tools/tests/media-lab/prepare_codecs.py').read_text()
        self.assertNotIn("'--enable-decoder=mpeg4,av1'", source)
        self.assertIn('configuration.decode()', source)

    def test_thumbnail_does_not_retain_a_stream(self):
        source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedMediaInput.swift').read_text().split('public func isolatedMediaThumbnail', 1)[1]
        self.assertIn('firstFrame', source)
        self.assertNotIn('openIsolatedMedia', source)

    def test_deferred_thumbnail_admission_is_unchanged(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeService.swift').read_text()
        declaration = next(line for line in source.splitlines() if 'private static let thumbnailAdmission' in line)
        self.assertIn('attributes: .concurrent', declaration)

    def test_service_thumbnail_decodes_have_eight_concurrent_slots(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeService.swift').read_text()
        admission = next(line for line in source.splitlines() if 'private static let firstFrameAdmission' in line)
        self.assertIn('attributes: .concurrent', admission)
        self.assertIn('maximumPending: 64, maximumConcurrent: 8', admission)
        self.assertIn('func firstFrame(', source)

    def test_growing_resources_have_stable_identity(self):
        source = (ROOT / 'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift').read_text()
        for signature in ['resourceData: MediaResourceData)', 'representation: CachedVideoFirstFrameRepresentation)']:
            body = source.split('private func fetchCachedVideoFirstFrameRepresentation(account: Account, resource: MediaResource, ' + signature, 1)[1].split('\nprivate func ', 1)[0]
            self.assertIn('identity: resource.id.stringRepresentation', body)


if __name__ == '__main__':
    unittest.main()
