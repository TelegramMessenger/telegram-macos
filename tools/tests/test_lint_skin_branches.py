import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


class SkinBranchPathsTests(unittest.TestCase):
    def test_new_sources_are_checked_before_staging_but_ignored_files_are_not(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            tool = root / "tools/lint-skin-branches"
            tool.parent.mkdir()
            shutil.copyfile(Path(__file__).resolve().parents[1] / tool.name, tool)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            (root / ".gitignore").write_text("Generated.swift\n")
            (root / "Generated.swift").write_text("LoomSkinHost.tabBarHidden")
            (root / "New Page.loom").write_text("skin.header")
            (root / "Host.swift").write_text("LoomSkinHost.tabBarHidden")
            result = subprocess.run([sys.executable, tool, "--ci"], cwd=root, capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("New Page.loom:1: skin.header", result.stdout)
            self.assertIn("Host.swift:1: LoomSkinHost.tabBarHidden", result.stdout)
            self.assertNotIn("Generated.swift", result.stdout)

    def test_wrapped_host_access_reports_one_line_per_branch(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            tool = root / "tools/lint-skin-branches"
            tool.parent.mkdir()
            shutil.copyfile(Path(__file__).resolve().parents[1] / tool.name, tool)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            (root / "Host.swift").write_text(
                "let hidden = LoomSkinHost\n    .tabBarHidden\n"
                "let header = LoomSkinHost.chat?\n    .header\n"
                "let chrome = LoomSkinHost.chrome(\n    screen: screen)\n"
                "let tokens = LoomSkinHost.chat?\n    .tokens\n"
                "let other = OtherLoomSkinHost.tabBarHidden\n"
            )
            result = subprocess.run([sys.executable, tool, "--ci"], cwd=root, capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("Host.swift: 3 skin branch(es)", result.stdout)
            self.assertIn("Host.swift:1: LoomSkinHost.tabBarHidden", result.stdout)
            self.assertIn("Host.swift:3: LoomSkinHost.chat?.header", result.stdout)
            self.assertIn("Host.swift:5: LoomSkinHost.chrome(screen:", result.stdout)

    def test_locale_encoding_does_not_hide_skin_branches(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            tool = root / "tools/lint-skin-branches"
            tool.parent.mkdir()
            shutil.copyfile(Path(__file__).resolve().parents[1] / tool.name, tool)
            (root / "page.loom").write_text('Text("История Аккаунта")\nskin.header', encoding="utf-8")
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            subprocess.run(["git", "add", "."], cwd=root, check=True)
            env = {**os.environ, "LC_ALL": "C", "PYTHONCOERCECLOCALE": "0", "PYTHONUTF8": "0"}
            result = subprocess.run([sys.executable, tool, "--ci"], cwd=root, env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("page.loom:2: skin.header", result.stdout)

    def test_unencodable_paths_keep_the_lint_result(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            tool = root / "tools/lint-skin-branches"
            tool.parent.mkdir()
            shutil.copyfile(Path(__file__).resolve().parents[1] / tool.name, tool)
            (root / "Экран.loom").write_text("skin.header", encoding="utf-8")
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            subprocess.run(["git", "add", "."], cwd=root, check=True)
            env = {**os.environ, "PYTHONIOENCODING": "ascii:strict"}
            result = subprocess.run([sys.executable, tool, "--ci"], cwd=root, env=env, capture_output=True, encoding="ascii")
            self.assertEqual(result.returncode, 1)
            self.assertEqual(result.stderr, "")
            self.assertIn("".join(f"\\u{ord(c):04x}" for c in "Экран") + ".loom:1: skin.header", result.stdout)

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
                    result = subprocess.run([sys.executable, tool, "--ci"], cwd=root, env={**os.environ, "PYTHONIOENCODING": "utf-8"}, capture_output=True, encoding="utf-8")
                    self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                    self.assertIn("Экран.loom:1: skin.header", result.stdout)
                    self.assertIn("Меню.swift:1: LoomSkinHost.tabBarHidden", result.stdout)


import importlib.machinery
import importlib.util
from unittest.mock import patch


class LintSkinBranchesRegressionTests(unittest.TestCase):
    @staticmethod
    def _load_tool():
        tool = Path(__file__).resolve().parents[1] / "lint-skin-branches"
        loader = importlib.machinery.SourceFileLoader("lint_skin_branches", str(tool))
        spec = importlib.util.spec_from_loader(loader.name, loader)
        mod = importlib.util.module_from_spec(spec)
        loader.exec_module(mod)
        return mod

    def _scan(self, path, source):
        mod = self._load_tool()
        with patch.object(mod, "files", return_value=[path]), \
                patch.object(Path, "read_text", return_value=source):
            return mod.scan().get(path, [])

    def test_box_state_reports_actual_line_after_blank_lines(self):
        self.assertEqual(
            self._scan("x.loom", "x\n\n  meta boxState"),
            [(3, "meta boxState", "asks the host for the box flag")],
        )

    def test_skin_composer_panels_is_counted_once(self):
        self.assertEqual(
            self._scan("x.loom", "skin.composerPanels"),
            [(1, "skin.composerPanels", "reads a skin layout choice")],
        )
        self.assertEqual(
            self._scan("x.loom", "other.composerPanels"),
            [(1, ".composerPanels", "reads the composer panel style")],
        )

    def test_swift_comment_does_not_count_as_skin_branch(self):
        self.assertEqual(
            self._scan("x.swift", "// LoomSkinHost.classicChrome\n"),
            [],
        )
        self.assertEqual(
            self._scan("x.swift", "// LoomSkinHost.classicChrome\nlet a = LoomSkinHost.classicChrome\n"),
            [(2, "LoomSkinHost.classicChrome", "reads a host skin switch")],
        )


if __name__ == "__main__":
    unittest.main()
