from pathlib import Path
import os
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]
SERVER = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer'


class SurfacePressureTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        source = (SERVER / 'MediaDecodeService.swift').read_text()
        program = Path(__file__).with_name('surface-pressure-support.swift').read_text()
        replacements = {
            'ENTRY_METHODS': '        var info:' + source.split('        var info:', 1)[1].split('        private let inputLock', 1)[0],
            'READ_METHOD': '    func read(_ id:' + source.split('    func read(_ id:', 1)[1].split('    private func readAudioBatch(', 1)[0],
            'RELEASE_METHODS': '    func releaseFrame(_ id:' + source.split('    func releaseFrame(_ id:', 1)[1].split('    func seek(', 1)[0],
            'SEEK_METHOD': '    func seek(' + source.split('    func seek(', 1)[1].split('    func close(', 1)[0],
            'DESTROY_METHOD': '    private func destroy(' + source.split('    private func destroy(', 1)[1].split('    func timing(', 1)[0],
            'OPEN_FRAME': '                var initialSurface:' + source.split('                var initialSurface:', 1)[1].split('                let info = entry.info', 1)[0],
        }
        for key, value in replacements.items():
            program = program.replace(key, value)
        cls.scratch = tempfile.TemporaryDirectory(prefix='media-surface-pressure-')
        path = Path(cls.scratch.name)
        (path / 'main.swift').write_text(program)
        cls.binary = path / 'test'
        result = subprocess.run(['swiftc', str(SERVER / 'MediaDecodeResources.swift'), str(SERVER / 'MediaDecodeReadAhead.swift'), str(path / 'main.swift'), '-o', str(cls.binary)], env=dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache'), capture_output=True, text=True)
        if result.returncode:
            raise AssertionError(result.stderr)

    @classmethod
    def tearDownClass(cls):
        cls.scratch.cleanup()

    def check(self, scenario):
        result = subprocess.run([str(self.binary), scenario], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_budget_pressure_retries_the_same_frame(self):
        self.check('read')

    def test_native_open_pressure_is_retryable(self):
        self.check('native-open')

    def test_opening_frame_survives_budget_pressure(self):
        self.check('open')

    def test_seek_discards_deferred_frame(self):
        self.check('seek')

    def test_close_releases_deferred_frame(self):
        self.check('close')

    def test_invalid_surface_remains_terminal(self):
        self.check('invalid')


if __name__ == '__main__':
    unittest.main()
