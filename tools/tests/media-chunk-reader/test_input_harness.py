from pathlib import Path
import runpy
from types import SimpleNamespace
import unittest
from unittest.mock import patch


class InputHarnessTests(unittest.TestCase):
    def test_chunk_harness_only_copies_tests_for_compiled_types(self):
        def inspect(command, **kwargs):
            root = Path(command[command.index('--package-path') + 1])
            tests = (root / 'Tests/InputTests.swift').read_text()
            self.assertNotIn('IsolatedMediaFrameSource', tests)
            self.assertIn('testNetworkInterruptionLongerThanSevenSecondsResumesThePendingRange', tests)
            self.assertIn('testHelperLossDrainsOldReadsWithoutCancellingReusableChunkInput', tests)
            self.assertIn('testPendingReadsStayBoundedUntilDataOrCancellation', tests)
            return SimpleNamespace(returncode=0)

        with patch('subprocess.run', side_effect=inspect), self.assertRaises(SystemExit) as result:
            runpy.run_path(str(Path(__file__).with_name('run-input.py')))
        self.assertEqual(result.exception.code, 0)


if __name__ == '__main__':
    unittest.main()
