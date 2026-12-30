import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TOOL = Path(__file__).with_name("teleharness-appcast.py")


class TeleharnessAppcastInputTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.root = Path(self.directory.name)
        self.archive = self.root / "Dictator.dmg"
        self.archive.write_bytes(b"dmg")

    def tearDown(self):
        self.directory.cleanup()

    def run_tool(self, archive, *extra):
        return subprocess.run(
            [sys.executable, str(TOOL), "--build", "7", "--version", "1.0", "--signature", "sig",
             "--archive", str(archive), "--internal-url", "https://example.invalid/a.dmg", *extra],
            capture_output=True, text=True)

    def assert_one_line_refusal(self, result, mention):
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertEqual(result.stdout, "")
        self.assertEqual(len(result.stderr.strip().splitlines()), 1, result.stderr)
        self.assertTrue(result.stderr.startswith("teleharness-appcast.py: "), result.stderr)
        self.assertIn(mention, result.stderr)

    def test_a_missing_archive_is_named_in_one_line(self):
        missing = self.root / "absent.dmg"
        self.assert_one_line_refusal(self.run_tool(missing), str(missing))

    def test_notes_that_are_not_utf8_are_refused_in_one_line(self):
        notes = self.root / "notes.txt"
        notes.write_bytes(b"\xff\xfe\x00bad")
        self.assert_one_line_refusal(self.run_tool(self.archive, "--notes", str(notes)), "utf-8")

    def test_a_good_archive_still_writes_the_feed(self):
        result = self.run_tool(self.archive)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('length="3"', result.stdout)


if __name__ == "__main__":
    unittest.main()
