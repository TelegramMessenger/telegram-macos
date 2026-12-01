from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]


class ThumbnailMetadataTests(unittest.TestCase):
    def test_bounded_metadata_mutations_and_byte_preserving_media_reader(self):
        with tempfile.TemporaryDirectory(prefix='thumbnail-metadata-') as directory:
            binary = Path(directory) / 'test'
            subprocess.run(['xcrun', 'clang', '-O1', '-g', '-fsanitize=address,undefined', '-I', str(ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeFFmpeg'), str(Path(__file__).with_name('ThumbnailMetadataTests.c')), '-o', str(binary)], check=True)
            result = subprocess.run([str(binary), str(ROOT / 'tools/tests/video-playback/fixtures/h264.mp4')], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            print(result.stdout.strip())


if __name__ == '__main__':
    unittest.main()
