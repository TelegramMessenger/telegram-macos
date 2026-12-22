import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


class SkinBranchPathsTests(unittest.TestCase):
    def test_git_quoting_does_not_hide_skin_branches(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            tool = root / "tools/lint-skin-branches"
            tool.parent.mkdir()
            shutil.copyfile(Path(__file__).resolve().parents[1] / tool.name, tool)
            (root / "Экран.loom").write_text("skin.header", encoding="utf-8")
            (root / "Меню.swift").write_text("LoomSkinHost.tabBarHidden", encoding="utf-8")
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            subprocess.run(["git", "add", "."], cwd=root, check=True)

            for setting in ("true", "false"):
                with self.subTest(quote_path=setting):
                    subprocess.run(["git", "config", "core.quotePath", setting], cwd=root, check=True)
                    result = subprocess.run([sys.executable, tool, "--ci"], cwd=root, capture_output=True, text=True)
                    self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                    self.assertIn("Экран.loom:1: skin.header", result.stdout)
                    self.assertIn("Меню.swift:1: LoomSkinHost.tabBarHidden", result.stdout)


if __name__ == "__main__":
    unittest.main()
