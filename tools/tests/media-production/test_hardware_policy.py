from pathlib import Path
import unittest

root = Path(__file__).resolve().parents[3]


class HardwarePolicyTests(unittest.TestCase):
    def test_gif_decoder_respects_hardware_toggle(self):
        source = (root / 'packages/SoftwareVideoPlayer/Sources/SoftwareVideoPlayer/SoftwareVideoLayerFrameManager.swift').read_text()
        self.assertIn('useHardwareAcceleration: SoftwareVideoLayerFrameManager.usesHardwareDecoding', source)

    def test_service_propagates_policy_to_both_native_openers(self):
        source = (root / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeService.swift').read_text()
        self.assertIn('MDDecoderOpenWithBudget(file.fileDescriptor, !audio, hardware, ignoreEditList,', source)
        self.assertIn('MDDecoderOpenInputWithBudget(', source)
        self.assertIn('}, !audio, hardware, ignoreEditList,', source)

    def test_playback_preserves_software_preference_for_file_and_remote_inputs(self):
        source = (root / 'packages/TelegramMedia/Sources/IsolatedMediaFrameSource.swift').read_text()
        self.assertIn('let hardware = !self.preferSoftwareDecoding', source)
        self.assertIn('identity: input.identity, audio: audio, hardware: hardware,', source)
        self.assertIn('path: data.storagePath, audio: audio, hardware: hardware,', source)

    def test_bundled_decoder_inventory_preserves_beta_av1_and_adds_mpeg4(self):
        source = (root / 'core-xprojects/FFmpeg/ffmpeg/build.sh').read_text()
        decoder_option = next(line for line in source.splitlines() if '--enable-decoder=' in line)
        decoders = decoder_option.split('--enable-decoder=')[1].split()[0].split(',')
        self.assertIn('mpeg4', decoders)
        self.assertIn('libdav1d', decoders)
        self.assertNotIn('av1', decoders)
        lab = (root / 'tools/tests/media-lab/prepare_codecs.py').read_text()
        self.assertIn("'--enable-decoder=av1'", lab)

    def test_av1_hardware_selection_requires_a_hardware_capable_decoder(self):
        source = (root / 'packages/MediaDecodeXPC/Sources/MediaDecodeFFmpeg/MediaDecodeFFmpeg.c').read_text()
        self.assertIn('avcodec_find_decoder_by_name("av1")', source)
        self.assertIn('avcodec_get_hw_config', source)
        self.assertIn('VTIsHardwareDecodeSupported', source)


if __name__ == '__main__':
    unittest.main()
