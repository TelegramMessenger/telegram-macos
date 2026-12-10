from pathlib import Path
import unittest
import subprocess
from beta_scope import verify_beta

ROOT = Path(__file__).resolve().parents[3]

class ProductionBoundaryTests(unittest.TestCase):
    def test_anonymous_codec_workers_do_not_serialize_independent_items(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeWatchdog.swift').read_text()
        self.assertNotIn('workerLock', source)
        service = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeService.swift').read_text()
        self.assertNotIn('enterWorker(', service)
        self.assertIn('guarded(marker:', service)

    def test_audio_rings_are_reused_only_after_acknowledged_close(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeClient.swift').read_text()
        self.assertIn('reusableAudioRings.popLast()', source)
        self.assertIn('reusableAudioRings.count < 4', source)
        self.assertIn('self.remove(token, recycleRing: true)', source)
        self.assertIn('reusableAudioRings.removeAll()', source)

    def test_excluded_beta_behavior_0(self):
        path = 'packages/AvatarEditorUI/Sources/AvatarEditorUI/AvatarMediaPreparation.swift'
        self.assertEqual((ROOT / path).read_bytes(), subprocess.check_output(['git', 'show', '2e2f1ee125122923c72ff9916c646e0ddf0daff6:' + path], cwd=ROOT))

    def test_excluded_beta_behavior_1(self):
        path = 'packages/StoriesUI/Sources/StoriesUI/StoryCreationAudioTrack.swift'
        self.assertEqual((ROOT / path).read_bytes(), subprocess.check_output(['git', 'show', '2e2f1ee125122923c72ff9916c646e0ddf0daff6:' + path], cwd=ROOT))

    def test_excluded_beta_behavior_2(self):
        path = 'packages/StoriesUI/Sources/StoriesUI/StoryCreationController.swift'
        self.assertEqual((ROOT / path).read_bytes(), subprocess.check_output(['git', 'show', '2e2f1ee125122923c72ff9916c646e0ddf0daff6:' + path], cwd=ROOT))

    def test_assistant_attachment_preparation_matches_beta(self):
        path = 'packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift'
        expected = subprocess.check_output(['git', 'show', '2e2f1ee125122923c72ff9916c646e0ddf0daff6:' + path], cwd=ROOT).decode()
        actual = (ROOT / path).read_text()
        self.assertEqual(actual.split('    public func sendStagedFiles(')[1].split('    private static let knownMimeTypes')[0], expected.split('    public func sendStagedFiles(')[1].split('    private static let knownMimeTypes')[0])

    def test_gallery_preview_size_uses_only_safe_pixels(self):
        source = (ROOT / 'packages/GalleryUI/Sources/GalleryUI/MGalleryVideoItem.swift').read_text()
        getter = source.split('public var dimensions: CGSize?', 1)[1].split('private func requestDimensions', 1)[0]
        self.assertNotIn('mediaBoxAsset', getter)
        self.assertNotIn('tracks(withMediaType:', getter)
        self.assertIn('isolatedMediaThumbnail', source)


    def test_excluded_beta_behavior_4(self):
        path = 'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditVideoController.swift'
        self.assertEqual((ROOT / path).read_bytes(), subprocess.check_output(['git', 'show', '2e2f1ee125122923c72ff9916c646e0ddf0daff6:' + path], cwd=ROOT))

    def test_excluded_beta_behavior_7(self):
        path = 'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditVideoController.swift'
        self.assertEqual((ROOT / path).read_bytes(), subprocess.check_output(['git', 'show', '2e2f1ee125122923c72ff9916c646e0ddf0daff6:' + path], cwd=ROOT))

    def test_queued_metadata_does_not_parse_after_disconnect(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeService.swift').read_text()
        body = source.split('    func metadata(', 1)[1].split('    func thumbnail(', 1)[0]
        self.assertLess(body.index('guard !invalidated'), body.index('MediaDecodeMetadataProbe('))

    def test_phase_one_service_does_not_accept_upload_conversion(self):
        for name in ['MediaDecodeXPC/MediaDecodeProtocol.swift', 'MediaDecodeXPC/MediaDecodeClient.swift', 'MediaDecodeServer/MediaDecodeService.swift']:
            source = (ROOT / 'packages/MediaDecodeXPC/Sources' / name).read_text()
            self.assertNotIn('func remux(', source)
        self.assertFalse((ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeRemux.swift').exists())

    def test_excluded_beta_behavior_8(self):
        path = 'packages/ChatHistoryModel/Sources/ChatHistoryModel/SenderController.swift'
        self.assertEqual((ROOT / path).read_bytes(), subprocess.check_output(['git', 'show', '2e2f1ee125122923c72ff9916c646e0ddf0daff6:' + path], cwd=ROOT))

    def test_excluded_beta_behavior_9(self):
        path = 'packages/StoriesUI/Sources/StoriesUI/StoryCreationAudioTrack.swift'
        self.assertEqual((ROOT / path).read_bytes(), subprocess.check_output(['git', 'show', '2e2f1ee125122923c72ff9916c646e0ddf0daff6:' + path], cwd=ROOT))

    def test_excluded_beta_behavior_10(self):
        path = 'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditVideoExport.swift'
        self.assertEqual((ROOT / path).read_bytes(), subprocess.check_output(['git', 'show', '2e2f1ee125122923c72ff9916c646e0ddf0daff6:' + path], cwd=ROOT))

    def test_webm_thumbnails_keep_the_existing_isolated_frame_path(self):
        source = (ROOT / 'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift').read_text()
        video = source.split('    if representation.isVideo {', 1)[1].split('    return data |> deliverOn', 1)[0]
        self.assertIn('webm: true', video)
        adapter = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedMediaInput.swift').read_text()
        webm = adapter.split('private func isolatedWebmThumbnail(', 1)[1].split('public func isolatedMediaThumbnail(', 1)[0]
        self.assertIn('prefetchVideo: true', webm)
        self.assertIn('if webm { return isolatedWebmThumbnail(', adapter)
        self.assertNotIn('.firstFrame(', webm)
        self.assertNotIn('MediaDecodeClient.shared.thumbnail', adapter)

    def test_excluded_beta_behavior_11(self):
        path = 'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasStickerAnimation.swift'
        self.assertEqual((ROOT / path).read_bytes(), subprocess.check_output(['git', 'show', '2e2f1ee125122923c72ff9916c646e0ddf0daff6:' + path], cwd=ROOT))

    def test_excluded_beta_behavior_12(self):
        path = 'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasStickerAnimation.swift'
        self.assertEqual((ROOT / path).read_bytes(), subprocess.check_output(['git', 'show', '2e2f1ee125122923c72ff9916c646e0ddf0daff6:' + path], cwd=ROOT))

    def test_assistant_received_video_keeps_beta_parser(self):
        verify_beta('packages/LocalAgent/Sources/LocalAgent/AIAssistantHistory.swift')

    def test_local_video_thumbnails_keep_beta_assets(self):
        from test_phase1_scope import PhaseOneScopeTests
        PhaseOneScopeTests().test_local_video_thumbnail_implementations_are_identical_to_beta()

    def test_webm_renderer_does_not_create_a_local_decoder(self):
        source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/LottiePlayer.swift').read_text()
        display = source.split('private final class WebmRenderer : RenderContainer {', 1)[1].split('private final class LottieRenderer', 1)[0]
        self.assertNotIn('SoftwareVideoSource', display)
        self.assertIn('IsolatedVideoSource', display)

    def test_webm_startup_can_retry_after_transient_service_loss(self):
        source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/LottiePlayer.swift').read_text()
        body = source[source.index('private func completeInitialization'):source.index('func playAgain()')]
        self.assertIn('self.animation.type == .webm', body)

    def test_only_direct_playback_selects_isolated_frame_source(self):
        self.assertIn('isolateDecoder: Bool = false', (ROOT / 'packages/TelegramMedia/Sources/MediaPlayer.swift').read_text())

    def test_gif_frame_manager_keeps_beta_decoder(self):
        verify_beta('packages/TelegramMedia/Sources/SoftwareVideoLayerFrameManager.swift')

    def test_video_messages_keeps_beta_parser(self):
        verify_beta('packages/TelegramMedia/Sources/GIFPlayerView.swift')

    def test_hls_timing_is_isolated_and_broadcast_keeps_beta_parser(self):
        verify_beta('packages/TelegramCallsCore/Sources/TelegramCallsCore/GroupCallStreamPlayer.swift')
        self.assertIn('isolatedMediaTiming(', (ROOT / 'packages/GalleryUI/Sources/GalleryUI/HLSNative/HLSNativePartStore.swift').read_text())

    def test_timing_reply_uses_the_fixed_metadata_board(self):
        protocol = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeProtocol.swift').read_text()
        signature = next(line for line in protocol.splitlines() if 'func timing(' in line)
        self.assertIn('reply: @escaping (Bool) -> Void', signature)
        client = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeClient.swift').read_text()
        method = client[client.index('    public func timing('):client.index('    public func thumbnail(')]
        self.assertIn('readMetadata(board: board, slot: entry.slot, count: 7)', method)
        service = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeService.swift').read_text()
        method = service[service.index('    func timing('):service.index('    func thumbnail(')]
        self.assertIn('writeMetadata(values, board: board, slot: slot)', method)

    def test_protected_inputs_use_bounded_ranges_without_materializing(self):
        source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedMediaInput.swift').read_text()
        self.assertIn('MediaBoxContent.reader(', source)
        self.assertIn('maximumRead', source)
        self.assertNotIn('.wait(', source)
        self.assertNotIn('.lease(', source)
        self.assertNotIn('.export(', source)

    def test_chunk_readers_are_isolated(self):
        verify_beta('packages/TelegramMedia/Sources/ChunkMediaPlayerDirectFetchSourceImpl.swift')
        self.assertIn('IsolatedChunkMediaDataReader(', (ROOT / 'packages/TelegramMedia/Sources/ChunkMediaPlayerV2.swift').read_text())

    def test_scrub_previews_are_isolated(self):
        self.assertIn('IsolatedMediaFramePreviewSource(', (ROOT / 'packages/GalleryUI/Sources/GalleryUI/MediaPlayerFramePreview.swift').read_text())

if __name__ == '__main__':
    unittest.main()
