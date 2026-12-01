from pathlib import Path
import os
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]


class RecoveryCloseTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeClient.swift').read_text()
        recovery = '    private func reopen(' + source.split('    private func reopen(', 1)[1].split('    fileprivate func setStateHandler(', 1)[0]
        close = '    fileprivate func close(' + source.split('    fileprivate func close(', 1)[1].split('    private func remove(', 1)[0]
        program = Path(__file__).with_name('recovery-close-support.swift').read_text().replace('RECOVERY_METHODS', recovery).replace('CLOSE_METHODS', close)
        cls.scratch = tempfile.TemporaryDirectory(prefix='media-recovery-close-')
        path = Path(cls.scratch.name)
        (path / 'main.swift').write_text(program)
        cls.binary = path / 'test'
        result = subprocess.run(['swiftc', str(path / 'main.swift'), '-o', str(cls.binary)], env=dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache'), capture_output=True, text=True)
        if result.returncode:
            raise AssertionError(result.stderr)

    @classmethod
    def tearDownClass(cls):
        cls.scratch.cleanup()

    def check(self, scenario):
        result = subprocess.run([str(self.binary), scenario], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_cancel_reopen_keeps_crash_attribution(self):
        self.check('open')

    def test_cancel_resume_seek_keeps_crash_attribution(self):
        self.check('seek')

    def test_failed_recovery_keeps_remote_id_until_teardown(self):
        self.check('failed')

    def test_invalid_reopen_reply_keeps_native_teardown_attributed(self):
        self.check('invalid')

    def test_acknowledged_teardown_releases_input_before_timeout(self):
        self.check('lifetime')

    def test_missing_teardown_acknowledgement_disconnects(self):
        self.check('timeout')


if __name__ == '__main__':
    unittest.main()
