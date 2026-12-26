import runpy
import unittest
from io import StringIO
from pathlib import Path
from unittest.mock import Mock, patch

tgprecommit = runpy.run_path(str(Path(__file__).resolve().parents[1] / "tgprecommit"))


class XcodeChecksTests(unittest.TestCase):
    def run_check(self, name, macos):
        check = tgprecommit[name]
        run_tool = Mock()
        change = Mock()
        change.paths.return_value = ["packages/Demo/Sources/Demo/Demo.swift"]
        with patch.dict(check.__globals__, MACOS=macos, run_tool=run_tool, library_sources=lambda paths: paths), \
                patch("sys.stdout", new_callable=StringIO) as output:
            report = tgprecommit["Report"]()
            check(change, report)
        return run_tool, report, output.getvalue()

    def test_xcode_checks_are_skipped_off_the_mac(self):
        for name in ("typecheck_targets", "check_1013"):
            with self.subTest(name):
                run_tool, report, output = self.run_check(name, False)
                run_tool.assert_not_called()
                self.assertFalse(report.failed)
                self.assertTrue(output.startswith("skip"), output)

    def test_xcode_checks_still_run_on_the_mac(self):
        for name in ("typecheck_targets", "check_1013"):
            with self.subTest(name):
                run_tool = self.run_check(name, True)[0]
                run_tool.assert_called_once()


if __name__ == "__main__":
    unittest.main()
