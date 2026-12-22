import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
TOOL = ROOT / "tools/tgprecommit"


class TgprecommitPipeTests(unittest.TestCase):
    def test_missing_unicode_path_uses_utf8_when_piped(self):
        with tempfile.TemporaryDirectory() as root:
            missing = Path(root) / "例子.loomb"
            result = subprocess.run(
                [sys.executable, "-B", str(TOOL), str(missing)],
                cwd=root,
                env=dict(os.environ, PYTHONIOENCODING="cp1251:strict"),
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
        self.assertEqual(result.returncode, 2)
        self.assertEqual(result.stderr, b"")
        self.assertIn("例子.loomb", result.stdout.decode("utf-8"))
        self.assertIn("is not a file", result.stdout.decode("utf-8"))


if __name__ == "__main__":
    unittest.main()
