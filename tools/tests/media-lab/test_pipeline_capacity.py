from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[3]

class PipelineCapacityTests(unittest.TestCase):
    def test_native_pool_and_remote_leases_fit_presentation_and_prefetch(self):
        native = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeFFmpeg/MediaDecodeFFmpeg.c').read_text()
        server = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeService.swift').read_text()
        native_limit = int(re.search(r'int maximumBuffers = (\d+)', native)[1])
        remote_limit = int(re.search(r'entry.frames.count < (\d+)', server)[1])
        presentation_frames = 8
        prefetch_frames = 4
        in_flight_frames = 2
        for value in (native_limit, remote_limit):
            self.assertGreaterEqual(value, presentation_frames + prefetch_frames + in_flight_frames)
            self.assertLessEqual(value, 16)

    def test_local_descriptor_loader_advertises_immediate_random_access(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeThumbnail.swift').read_text()
        method = source.split('func resourceLoader(', 1)[1].split('private func serve(', 1)[0]
        self.assertIn('info.isEntireLengthAvailableOnDemand = true', method)
        self.assertIn('#available(macOS 13.0, *)', method)

    def test_probe_options_only_allocate_for_present_streams(self):
        native = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeFFmpeg/MediaDecodeFFmpeg.c').read_text()
        setup = native.split('AVDictionary *probeOptions[32]', 1)[1].split('result = avformat_find_stream_info', 1)[0]
        self.assertIn('decoder->format->nb_streams', setup)

if __name__ == '__main__':
    unittest.main()
