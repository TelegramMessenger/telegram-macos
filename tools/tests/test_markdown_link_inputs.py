import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


class MarkdownLinkInputTests(unittest.TestCase):
    def test_explicit_and_default_inputs(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            checker = root / "tools" / "check-markdown-links.py"
            checker.parent.mkdir()
            shutil.copyfile(Path(__file__).resolve().parents[1] / checker.name, checker)
            (root / "docs").mkdir()
            guide = "docs/Guide.md"
            (root / guide).write_text("# Guide\n[Back](#guide)\n", encoding="utf-8")
            missing = "docs/Missing.md"

            for args in ([], ["docs"], [guide], [missing], [guide, missing]):
                with self.subTest(args=args):
                    result = subprocess.run(
                        [sys.executable, "-B", str(checker), *args], capture_output=True, text=True
                    )
                    if missing in args:
                        self.assertEqual(result.returncode, 2)
                        self.assertIn(str(Path(missing)), result.stderr)
                    else:
                        self.assertEqual(result.returncode, 0, result.stderr)
                        self.assertIn("Checked 1 files, 1 relative links: 0 broken", result.stdout)


if __name__ == "__main__":
    unittest.main()
