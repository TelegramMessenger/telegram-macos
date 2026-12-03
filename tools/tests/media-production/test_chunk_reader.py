import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]


class ChunkReaderTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.scratch = tempfile.TemporaryDirectory(prefix='media-chunk-reader-')
        directory = Path(cls.scratch.name)
        reader = (ROOT / 'packages/TelegramMedia/Sources/IsolatedChunkMediaDataReader.swift').read_text()
        for module in ['SwiftSignalKit', 'TelegramMediaPlayer', 'MediaDecodeXPC']:
            reader = reader.replace(f'import {module}\n', '')
        prefetch = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodePrefetch.swift').read_text().replace('public ', '')
        program = Path(__file__).with_name('chunk-reader-support.swift').read_text().replace('PREFETCH', prefetch).replace('READER', reader)
        source = directory / 'main.swift'
        source.write_text(program)
        cls.binary = directory / 'test'
        environment = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(directory / 'cache'))
        subprocess.run(['xcrun', 'swiftc', '-typecheck', '-target', 'x86_64-apple-macos10.13', str(source)], env=environment, check=True)
        subprocess.run(['xcrun', 'swiftc', str(source), '-o', str(cls.binary)], env=environment, check=True)

    @classmethod
    def tearDownClass(cls):
        cls.scratch.cleanup()

    def check(self, scenario):
        result = subprocess.run([str(self.binary), scenario], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr[-2000:])

    def test_busy_open_waits_for_capacity(self): self.check('busy')
    def test_interrupted_open_retries(self): self.check('interrupted')
    def test_unavailable_open_retries(self): self.check('unavailable')
    def test_pressure_does_not_consume_relaunch_budget(self): self.check('pressure')
    def test_cancelled_wait_does_not_reopen(self): self.check('cancel')
    def test_late_open_closes_unowned_stream(self): self.check('late')
    def test_poisoned_payload_is_terminal(self): self.check('poisoned')
    def test_rejected_payload_is_terminal(self): self.check('rejected')
    def test_missing_audio_track_ends(self): self.check('missing')
    def test_relaunch_retries_are_bounded(self): self.check('exhausted')
    def test_finished_fragment_releases_capacity(self): self.check('release')


if __name__ == '__main__':
    unittest.main()
