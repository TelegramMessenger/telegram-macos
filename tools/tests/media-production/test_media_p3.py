from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[3]
MEDIA = ROOT / 'packages/TelegramMedia/Sources'


class MediaP3RoutingTests(unittest.TestCase):
    def test_video_playback_cannot_opt_out_of_the_service(self):
        player = (MEDIA / 'MediaPlayer.swift').read_text()
        self.assertIn('self.isolateDecoder = isolateDecoder || video', player)
        for path in ['ChatUI/Sources/ChatUI/ChatInteractiveContentView.swift', 'GalleryUI/Sources/GalleryUI/MGalleryGIFItem.swift']:
            source = (ROOT / 'packages' / path).read_text()
            self.assertIn('MediaPlayer(', source)
            self.assertIn('video: true', source)

    def test_direct_failure_clears_the_last_decoded_frame(self):
        proxy = (MEDIA / 'VideoPlayerProxy.swift').read_text()
        self.assertIn('context.node?.reset(removeImage: removeImage)', proxy)
        view = (MEDIA / 'MediaPlayerView.swift').read_text().split('public func reset(', 1)[1]
        self.assertIn('if removeImage', view)
        self.assertIn('flushAndRemoveImage()', view)

    def test_direct_fetch_cannot_start_the_ffmpeg_lookahead(self):
        source = (MEDIA / 'ChunkMediaPlayerV2.swift').read_text()
        direct = source.split('case let .directFetch(resource):', 1)[1].split('case let .custom(source):', 1)[0]
        self.assertNotIn('ChunkMediaPlayerDirectFetchSourceImpl(', direct)
        self.assertIn('isolateDecoder: true', direct)
        player = (MEDIA / 'MediaPlayer.swift').read_text()
        self.assertIn('if self.isolateDecoder {', player)
        self.assertIn('frameSource = IsolatedMediaFrameSource(', player)

    def test_chunk_playback_uses_only_isolated_readers(self):
        source = (MEDIA / 'ChunkMediaPlayerV2.swift').read_text()
        self.assertIn('IsolatedChunkMediaDataReader(', source)
        for decoder in ['AVAssetVideoDataReader(', 'FFMpegMediaDataReaderV1(', 'FFMpegMediaDataReaderV2(']:
            self.assertNotIn(decoder, source)
        self.assertIn('startAt: directReaderSeekPosition', source)
        self.assertIn('mediaDataAvailable()', source)
        self.assertIn('failPlayback(seekId:', source)

    def test_fragment_timing_never_parses_in_the_app(self):
        source = (ROOT / 'packages/GalleryUI/Sources/GalleryUI/HLSNative/HLSNativePartStore.swift').read_text()
        self.assertIn('isolatedMediaTiming(path: tempFile.path, fragment: true)', source)
        self.assertNotIn('extractFFMpegMediaInfo(', source)
        self.assertNotIn('HLSFragmentTiming.parse(', source)

    def test_gallery_scrubbing_uses_the_quarantined_source(self):
        source = (ROOT / 'packages/GalleryUI/Sources/GalleryUI/MediaPlayerFramePreview.swift').read_text()
        self.assertIn('IsolatedMediaFramePreviewSource(queue: queue', source)
        self.assertNotIn('UniversalSoftwareVideoSource', source)
        self.assertNotIn('._cgImage!', source)


if __name__ == '__main__':
    unittest.main()
