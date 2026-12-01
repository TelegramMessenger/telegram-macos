import hashlib
import json
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import patch


class RebuildStarted(Exception):
    pass


class CodecPrerequisiteTests(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory()
        self.root = Path(self.scratch.name)
        self.script = self.root / 'tools/tests/media-lab/prepare_codecs.py'
        self.script.parent.mkdir(parents=True)
        self.script.write_text(Path(__file__).with_name('prepare_codecs.py').read_text())
        native = self.root / 'core-xprojects/FFmpeg'
        configuration = native / 'ffmpeg/build.sh'
        configuration.parent.mkdir(parents=True)
        configuration.write_text('media configuration')
        self.stamp = hashlib.sha256(configuration.read_bytes() + b'media-codecs-v1').hexdigest()
        self.marker = native / 'build/media-codecs/complete'
        self.marker.parent.mkdir(parents=True)
        self.outputs = {}
        for name in ['avcodec', 'avformat', 'avutil', 'swresample']:
            library = native / f'build/ffmpeg/lib/lib{name}.a'
            library.parent.mkdir(parents=True, exist_ok=True)
            library.write_bytes(name.encode())
            self.outputs[library.name] = hashlib.sha256(library.read_bytes()).hexdigest()
        config = native / 'build/scratch/arm64/ffbuild/config.mak'
        config.parent.mkdir(parents=True)
        config.write_text(f'FFMPEG_CONFIGURATION=--prefix={native}/build/thin/arm64\n')
        self.marker.write_text(json.dumps({'configuration': self.stamp, 'outputs': self.outputs}))

    def tearDown(self):
        self.scratch.cleanup()

    def rebuilds(self):
        with patch('subprocess.check_output', return_value='arm64'), patch('subprocess.run', side_effect=RebuildStarted):
            try:
                runpy.run_path(str(self.script), run_name='__main__')
            except RebuildStarted:
                return True
            except SystemExit as error:
                self.assertEqual(error.code, 0)
                return False
        self.fail('Prerequisite neither accepted its artifacts nor started rebuilding')

    def test_unchanged_artifacts_keep_the_cached_build(self):
        self.assertFalse(self.rebuilds())

    def test_configuration_only_stamp_cannot_accept_overwritten_artifacts(self):
        self.marker.write_text(self.stamp)
        self.assertTrue(self.rebuilds())

    def test_overwritten_library_invalidates_the_stamp(self):
        (self.root / 'core-xprojects/FFmpeg/build/ffmpeg/lib/libavcodec.a').write_bytes(b'old decoder inventory')
        self.assertTrue(self.rebuilds())

    def test_missing_library_invalidates_the_stamp(self):
        (self.root / 'core-xprojects/FFmpeg/build/ffmpeg/lib/libavformat.a').unlink()
        self.assertTrue(self.rebuilds())


if __name__ == '__main__':
    unittest.main()
