import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


def copy_tool(root):
    tools = root / "tools"
    tools.mkdir()
    source = Path(__file__).resolve().parents[1]
    for name in ("lint-skin-branches", "swift_masking.py"):
        shutil.copyfile(source / name, tools / name)
    return tools / "lint-skin-branches"


class SkinBranchPathsTests(unittest.TestCase):
    def test_new_sources_are_checked_before_staging_but_ignored_files_are_not(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            tool = copy_tool(root)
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
            tool = copy_tool(root)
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

    def test_swift_comments_and_literals_are_not_skin_branches(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            tool = copy_tool(root)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            (root / "Host.swift").write_text(
                '// LoomSkinHost.tabBarHidden\n'
                '/* outer /* LoomSkinHost.classicChrome */ LoomSkinHost.chat?.header */\n'
                'let ordinary = "LoomSkinHost.deprecatedBox"\n'
                'let raw = #"LoomSkinHost.chrome(screen: screen)"#\n'
                'let multiline = """\nLoomSkinHost.chat?.composerPanels\n"""\n'
                'let regex = #/LoomSkinHost.tabBarHidden/#\n'
            )
            result = subprocess.run([sys.executable, tool, "--ci"], cwd=root, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("skin branches: 0 in 0 files", result.stdout)

    def test_swift_interpolation_and_comments_between_tokens_are_checked(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            tool = copy_tool(root)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            (root / "Host.swift").write_text(
                'let hidden = LoomSkinHost /* ignored */\n'
                '    .tabBarHidden\n'
                r'let ordinary = "state: \(LoomSkinHost.chat?.header)"' '\n'
                r'let raw = #"state: \#(LoomSkinHost.chrome(screen: screen))"#' '\n'
            )
            (root / "Page.loom").write_text('skin.header\n')
            result = subprocess.run([sys.executable, tool, "--ci"], cwd=root, capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("Host.swift: 3 skin branch(es)", result.stdout)
            self.assertIn("Host.swift:1: LoomSkinHost.tabBarHidden", result.stdout)
            self.assertIn("Host.swift:3: LoomSkinHost.chat?.header", result.stdout)
            self.assertIn("Host.swift:4: LoomSkinHost.chrome(screen:", result.stdout)
            self.assertIn("Page.loom:1: skin.header", result.stdout)

    def test_locale_encoding_does_not_hide_skin_branches(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            tool = copy_tool(root)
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
            tool = copy_tool(root)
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
            tool = copy_tool(root)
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

    def test_a_broken_baseline_is_reported_and_kept(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            tool = copy_tool(root)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            (root / "Host.swift").write_text("LoomSkinHost.tabBarHidden")
            baseline = root / "tools" / "lint-skin-branches.baseline.json"
            for text in ("{", "[]", "null", '{"Host.swift": "1"}'):
                for option in ("--ci", "--update-baseline"):
                    with self.subTest(text=text, option=option):
                        baseline.write_text(text)
                        result = subprocess.run([sys.executable, tool, option], cwd=root, capture_output=True, text=True)
                        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                        self.assertEqual(result.stderr, "")
                        self.assertTrue(result.stdout.startswith("error: tools/lint-skin-branches.baseline.json"), result.stdout)
                        self.assertEqual(len(result.stdout.splitlines()), 1, result.stdout)
                        self.assertEqual(baseline.read_text(), text)

    def test_a_source_that_is_not_utf8_is_still_checked(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            tool = copy_tool(root)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            (root / "Page.loom").write_bytes(b'Text("caf\xe9")\nskin.header\n')
            (root / "Host.swift").write_bytes(b'let name = "caf\xe9"\nlet hidden = LoomSkinHost.tabBarHidden\n')
            result = subprocess.run([sys.executable, tool, "--ci"], cwd=root, capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("Page.loom:2: skin.header", result.stdout)
            self.assertIn("Host.swift:2: LoomSkinHost.tabBarHidden", result.stdout)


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
        with patch.object(sys, "path", [str(tool.parent), *sys.path]):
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

    def test_a_source_that_cannot_be_read_is_an_error_and_a_deleted_one_is_skipped(self):
        mod = self._load_tool()
        with patch.object(mod, "files", return_value=["x.loom"]):
            with patch.object(Path, "read_text", side_effect=PermissionError("denied")):
                with self.assertRaises(RuntimeError) as raised:
                    mod.scan()
            self.assertIn("cannot read x.loom", str(raised.exception))
            with patch.object(Path, "read_text", side_effect=FileNotFoundError("gone")):
                self.assertEqual(mod.scan(), {})


if __name__ == "__main__":
    unittest.main()
