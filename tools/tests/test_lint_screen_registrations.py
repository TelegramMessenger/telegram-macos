import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


class ScreenRegistrationTests(unittest.TestCase):
    def test_multiline_calls_in_files_without_single_line_calls(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            tool = root / "tools/lint-screen-registrations"
            tool.parent.mkdir()
            shutil.copyfile(Path(__file__).resolve().parents[1] / tool.name, tool)
            source = root / "packages/Example/Screen.swift"
            source.parent.mkdir(parents=True)
            source.write_text("LoomScreenRegistry\n    .register(screen)\n"
                              "LoomScreenRegistry\n    .registerScreen(other)\n"
                              "LoomScreenRegistry.lookup(id)\n", encoding="utf-8")
            result = subprocess.run([sys.executable, "-B", str(tool), "--ci"], cwd=root,
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("packages/Example/Screen.swift: 2, ceiling 0", result.stdout)


if __name__ == "__main__":
    unittest.main()
