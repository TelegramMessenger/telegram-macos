import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


CHECKER = Path(__file__).resolve().parents[1] / "check-markdown-links.py"


class MarkdownLinkTests(unittest.TestCase):
    def test_reference_destinations_with_spaces(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "User Guide.md").write_text("# Setup\n", encoding="utf-8")
            page = root / "index.md"
            for target, error in [
                ("<User Guide.md#setup>", None),
                ("User%20Guide.md#setup", None),
                ("<User Guide.md#gone>", "missing anchor #gone"),
                ("<Missing Guide.md>", "missing target"),
            ]:
                with self.subTest(target=target):
                    page.write_text(f'[Guide][ref]\n\n[ref]: {target} "Manual"\n', encoding="utf-8")
                    result = subprocess.run([sys.executable, "-B", str(CHECKER), str(page)],
                                            capture_output=True, text=True)
                    self.assertEqual(result.returncode, 1 if error else 0, result.stdout + result.stderr)
                    self.assertIn("1 relative links", result.stdout)
                    if error:
                        self.assertIn(f"{target[1:-1]} ({error})", result.stdout)


if __name__ == "__main__":
    unittest.main()
