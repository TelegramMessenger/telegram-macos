from pathlib import Path
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[3]
BASE = 'night-base-media'
CURRENT_BETA = '2e2f1ee125122923c72ff9916c646e0ddf0daff6'
UNCHANGED = [
    'packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift',
    'packages/TelegramMedia/Sources/GIFPlayerView.swift',
    'packages/TelegramMedia/Sources/ChunkMediaPlayerDirectFetchSourceImpl.swift',
    'packages/TelegramMedia/Sources/SoftwareVideoLayerFrameManager.swift',
    'packages/GalleryUI/Package.swift',
    'packages/LocalAgent/Sources/LocalAgent/AIAssistantHistory.swift',
    'packages/LocalAgent/Package.swift',
    'packages/TelegramCallsCore/Sources/TelegramCallsCore/GroupCallStreamPlayer.swift',
    'packages/ChatUI/Sources/ChatUI/RecordingPreviewPlayer.swift',
    'packages/MediaRecorderUI/Sources/MediaRecorderUI/VideoRecorderModalView.swift',
    'Telegram-Mac/packages-integration/hooks/PreviewSenderUIHooksInstall.swift',
    'packages/ChatHistoryModel/Package.swift',
    'packages/ChatHistoryModel/Sources/ChatHistoryModel/SenderController.swift',
    'packages/AvatarEditorUI/Package.swift',
    'packages/AvatarEditorUI/Sources/AvatarEditorUI/AvatarMediaPreparation.swift',
    'packages/AvatarEditorUI/Sources/AvatarEditorUI/MediaObjectToAvatar.swift',
    'packages/StoriesUI/Package.swift',
    'packages/StoriesUI/Sources/StoriesUI/StoryCreationAudioTrack.swift',
    'packages/StoriesUI/Sources/StoriesUI/StoryCreationController.swift',
    'packages/ImageCanvasUI/Package.swift',
    'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasStickerAnimation.swift',
    'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditVideoController.swift',
    'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditVideoExport.swift',
    'packages/QrStudioUI/Sources/QrStudioUI/QrStudioExportStickers.swift',
]
REMOVED = [
    'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditVideoIsolatedReader.swift',
    'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditVideoPreview.swift',
    'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditVideoPreviewThumbnails.swift',
]

class PhaseOneScopeTests(unittest.TestCase):
    def test_shared_player_buffers_are_identical_to_beta(self):
        revision = subprocess.check_output(['git', 'rev-parse', BASE + ':submodules/telegram-ios'], cwd=ROOT, text=True).strip()
        shared = ROOT / 'submodules/telegram-ios'
        for name in ['MediaFrameSource.swift', 'MediaTrackFrameBuffer.swift']:
            path = 'submodules/MediaPlayer/Sources/' + name
            self.assertEqual((shared / path).read_bytes(), subprocess.check_output(['git', 'show', revision + ':' + path], cwd=shared))

    def test_local_video_thumbnail_implementations_are_identical_to_beta(self):
        path = 'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift'
        expected = subprocess.check_output(['git', 'show', f'{CURRENT_BETA}:{path}'], cwd=ROOT).decode()
        actual = (ROOT / path).read_text()
        for signature in ['private func fetchCachedVideoFirstFrameRepresentation(account: Account, resource: MediaResource, resourceData:', 'private func fetchCachedVideoFirstFrameRepresentation(account: Account, resource: MediaResource, representation:']:
            with self.subTest(signature=signature):
                left = actual.split(signature)[1].split('\nprivate func ')[0].strip()
                right = expected.split(signature)[1].split('\nprivate func ')[0].strip()
                boundary = '    return Signal' if 'resourceData:' in signature else '    return account.postbox.mediaBox.resourceRangesStatus'
                self.assertEqual(left[left.index('\n' + boundary) + 1:], right[right.index('\n' + boundary) + 1:])

    def test_local_round_player_keeps_beta_implementation(self):
        expected = subprocess.check_output(['git', 'show', f'{BASE}:packages/TelegramMedia/Sources/GIFPlayerView.swift'], cwd=ROOT).decode()
        actual = (ROOT / 'packages/TelegramMedia/Sources/LocalRecordingPreviewView.swift').read_text()
        for old, new in [('GIFPlayerView', 'LocalRecordingPreviewView'), ('AVGifData', 'LocalRecordingPreviewData'), ('sampleBufferQueue', 'localRecordingSampleBufferQueue')]:
            expected = expected.replace(old, new)
        expected = '\n'.join(line for line in expected.splitlines() if not line.lstrip().startswith('//')) + '\n'
        self.assertEqual(actual, expected)

    def test_synchronous_webm_export_retains_the_beta_renderer(self):
        path = 'packages/LottiePlayer/Sources/LottiePlayer/LottiePlayer.swift'
        expected = subprocess.check_output(['git', 'show', f'{BASE}:{path}'], cwd=ROOT).decode()
        actual = (ROOT / path).read_text()
        base = expected.split('private final class WebmRenderer : RenderContainer {', 1)[1].split('private final class LottieRenderer', 1)[0]
        base = '\n'.join(line.rstrip() for line in base.split('\n'))
        self.assertIn('private final class WebmExportRenderer : RenderContainer {' + base, actual)
        initialization = actual.split('    fileprivate func initialize(waitingForService:', 1)[1]
        self.assertIn('WebmExportRenderer(animation: self, decoder: decoder', initialization)
        display = actual.split('    private func startInitialization()', 1)[1].split('    private func completeInitialization', 1)[0]
        self.assertIn('WebmRenderer(animation: animation, path: path', display)
        self.assertNotIn('WebmExportRenderer', display)

    def test_excluded_files_are_identical_to_beta(self):
        for path in UNCHANGED:
            with self.subTest(path=path):
                expected = subprocess.check_output(['git', 'show', f'{CURRENT_BETA}:{path}'], cwd=ROOT)
                self.assertEqual((ROOT / path).read_bytes(), expected, path)

    def test_gallery_playback_is_identical_to_beta(self):
        path = 'packages/GalleryUI/Sources/GalleryUI/MGalleryVideoItem.swift'
        expected = subprocess.check_output(['git', 'show', f'{CURRENT_BETA}:{path}'], cwd=ROOT).decode()
        actual = (ROOT / path).read_text()
        start = '    public var dimensions: CGSize?'
        end = '    public override var notFittedSize'
        original = start + expected.split(start, 1)[1].split(end, 1)[0]
        actual = actual[:actual.index(start)] + original + actual[actual.index(end):]
        for line in ['        dimensionsDisposable.dispose()', '    private let dimensionsDisposable = MetaDisposable()', '        dimensionsDisposable.set(nil)', '        requestDimensions()']:
            actual = actual.replace(line + '\n', '')
        self.assertEqual([line.rstrip() for line in actual.splitlines() if line.strip()], [line.rstrip() for line in expected.splitlines() if line.strip()])

    def test_excluded_editor_implementations_are_absent(self):
        for path in REMOVED:
            with self.subTest(path=path):
                self.assertFalse((ROOT / path).exists(), path)

    def test_assistant_attachment_preparation_is_identical_to_beta(self):
        path = 'packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift'
        expected = subprocess.check_output(['git', 'show', f'{CURRENT_BETA}:{path}'], cwd=ROOT).decode()
        actual = (ROOT / path).read_text()
        for marker in ['    public func sendStagedFiles(', '    private func stagedMedia(']:
            if marker not in expected:
                continue
            with self.subTest(marker=marker):
                self.assertEqual(actual.split(marker)[1].split('\n    private static let knownMimeTypes')[0], expected.split(marker)[1].split('\n    private static let knownMimeTypes')[0])

if __name__ == '__main__':
    unittest.main()
