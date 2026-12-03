from pathlib import Path
import os
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]


class PlaybackPacingTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeLab/Playback.swift').read_text()
        enqueue = '    func enqueue(' + source.split('    func enqueue(', 1)[1].split('    func finish()', 1)[0]
        enqueue = '    private var presentationTime:' + source.split('    private var presentationTime:', 1)[1].split('    func enqueue(', 1)[0] + enqueue
        initialization = '    init(videoCount:' + source.split('    init(videoCount:', 1)[1].split('    func enqueue(', 1)[0]
        support = Path(__file__).with_name('playback-pacing-support.swift').read_text()
        cls.scratch = tempfile.TemporaryDirectory(prefix='media-playback-pacing-')
        path = Path(cls.scratch.name)
        (path / 'main.swift').write_text(support.replace('PRODUCTION_ENQUEUE', enqueue).replace('PRODUCTION_INITIALIZATION', initialization))
        cls.binary = path / 'test'
        result = subprocess.run(['swiftc', '-O', str(path / 'main.swift'), '-o', str(cls.binary)], env=dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache'), capture_output=True, text=True)
        if result.returncode:
            cls.scratch.cleanup()
            raise AssertionError(result.stderr)

    @classmethod
    def tearDownClass(cls):
        cls.scratch.cleanup()

    def check(self, scenario):
        result = subprocess.run([str(self.binary), scenario], capture_output=True, text=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr[-1000:])

    def test_pacing_sleeps_to_the_frame_deadline_without_millisecond_polling(self):
        self.check('pacing')

    def test_renderer_backpressure_uses_a_readiness_callback(self):
        self.check('backpressure')

    def test_real_decode_lateness_still_counts_as_a_stall(self):
        self.check('late-input')

    def test_real_renderer_delay_still_counts_as_a_stall(self):
        self.check('late-renderer')

    def test_audio_counts_and_timing_remain_intact(self):
        self.check('audio')

    def test_cached_grid_publishes_frames_without_a_worker_run_loop(self):
        self.check('cached-grid')

    def test_cached_emoji_publishes_frames_without_a_worker_run_loop(self):
        self.check('cached-emoji')

    def test_display_setup_is_committed_before_workers_are_released(self):
        self.check('initialization')


if __name__ == '__main__':
    unittest.main()
