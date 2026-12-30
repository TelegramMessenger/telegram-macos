import io
import os
import subprocess
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import layout_gate as gate


class GateTests(unittest.TestCase):
    def test_loom_json_uses_utf8_for_validation_and_budgets(self):
        run = subprocess.run

        def loom(command, **kwargs):
            self.assertEqual(command, gate.wrapper_command(gate.ROOT / "tools/loom/loom", command[-3], file, "--json"))
            self.assertEqual(kwargs["env"]["LOOM_BIN"], "loom")
            kwargs.setdefault("encoding", "cp1252")
            output = '{"findings":[{"detail":"Привет"}]}' if command[-3] == "validate" else '{"error":"Привет"}'
            script = f"import sys; sys.stdout.buffer.write({output.encode('utf-8')!r})"
            return run([sys.executable, "-c", script], **kwargs)

        with patch("layout_gate.subprocess.run", side_effect=loom):
            file = Path("sample.loom")
            self.assertEqual(gate.render("loom", file, "builtin"), [{"detail": "Привет"}])
            with self.assertRaisesRegex(ValueError, "Привет"):
                gate.budget("loom", file)

    def test_moving_a_fixture_checks_both_surviving_screens(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(gate, "ROOT", Path(folder)):
            def git(*args):
                subprocess.run(["git", "-C", folder, *args], check=True)

            screens = gate.ROOT / "packages/Example/Loom"
            screens.mkdir(parents=True)
            for name in ("before.loom", "before.test.loom", "before.mock.json", "after.loom"):
                (screens / name).write_text(name)
            git("init", "-q")
            git("config", "diff.renames", "true")
            git("add", ".")
            git("-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "--no-gpg-sign", "-qm", "base")
            git("mv", "packages/Example/Loom/before.mock.json", "packages/Example/Loom/after.mock.json")
            self.assertEqual(gate.changed_screens("HEAD"), [screens / "after.loom", screens / "before.loom"])

    def test_budget_alone_makes_a_changed_screen_checkable(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(gate, "ROOT", Path(folder)):
            screen = gate.ROOT / "packages/ChatUI/Loom/chat.header.back.loom"
            screen.parent.mkdir(parents=True)
            screen.write_text('Text("Back")\n', encoding="utf-8")
            budget = screen.with_suffix(".budget.json")
            budget.write_text('{"firstFrameMs": 35}', encoding="utf-8")
            screen.with_name("plain.loom").write_text('Text("Plain")\n', encoding="utf-8")
            changed = os.fsencode(screen.relative_to(gate.ROOT).as_posix()) + b"\0"
            limit = os.fsencode(budget.relative_to(gate.ROOT).as_posix()) + b"\0"
            for tracked, untracked in [(b"", limit), (limit, b""), (changed, b""), (changed, limit)]:
                with self.subTest(tracked=tracked, untracked=untracked), patch.object(
                    gate, "git", side_effect=[tracked + b"packages/ChatUI/Loom/plain.loom\0", untracked]
                ):
                    self.assertEqual(gate.changed_screens("HEAD"), [screen])

    def test_only_existing_counts_are_allowed(self):
        issue = {"element": "title", "rule": "contrast", "detail": "2.8"}
        self.assertEqual(gate.regressions([issue, issue], {"contrast/title": 1}), [issue])
        self.assertEqual(gate.regressions([issue], {"contrast/value": 1}), [issue])
        self.assertEqual(gate.regressions([], {"contrast/title": 1}), [])

    @patch("layout_gate.subprocess.run")
    def test_prior_fixture_uses_its_own_prelude_and_skin(self, run):
        run.return_value.returncode = 0
        run.return_value.stdout = '{"findings":[]}'
        root = Path("/previous")
        gate.render("loomc-telegram", root / "auth.phone.loom", "desktop-base", root)
        self.assertEqual(run.call_args.args[0], gate.wrapper_command(gate.ROOT / "tools/loom/loom", "validate", root / "auth.phone.loom", "--json"))
        env = run.call_args.kwargs["env"]
        self.assertEqual(env["LOOM_BIN"], "loomc-telegram")
        self.assertEqual(env["LOOM_SKIN_SOURCE"], str(root / "skins/desktop-base"))
        self.assertEqual(env["LOOM_LAYOUT_RESOURCES"], str(root / "packages/LoomTelegram/Sources/LoomTelegram/Resources"))

    @patch("layout_gate.git")
    def test_identical_screen_moved_between_packages(self, git):
        buffer = io.BytesIO()
        with tarfile.open(fileobj=buffer, mode="w") as archive:
            data = b'Text("nav")\n'
            info = tarfile.TarInfo("packages/A/Loom/nav.loom")
            info.size = len(data)
            archive.addfile(info, io.BytesIO(data))
        git.side_effect = [b"", b"R100\0packages/A/Loom/nav.loom\0packages/B/Loom/nav.loom\0", buffer.getvalue()]
        with tempfile.TemporaryDirectory() as folder:
            old = gate.previous(gate.ROOT / "packages/B/Loom/nav.loom", "base", Path(folder))
            self.assertEqual(old, Path(folder) / "packages/A/Loom/nav.loom")
            self.assertEqual(old.read_text(encoding="utf-8"), 'Text("nav")\n')

    def test_loom_binary_uses_bash_on_windows(self):
        script = str(gate.ROOT / "tools/loom/loom")
        clean_env = {k: v for k, v in os.environ.items() if k != "LOOM_BIN"}
        with patch.dict(os.environ, {**clean_env, "LOOM_BIN": "/custom/loomc"}, clear=True):
            self.assertEqual(gate.loom_binary(), "/custom/loomc")
        for platform, expected in (("win32", ["C:/Git/bin/bash.exe", script, "--print-bin-path"]), ("linux", [script, "--print-bin-path"]), ("darwin", [script, "--print-bin-path"])):
            with self.subTest(platform=platform), \
                    patch.dict(os.environ, clean_env, clear=True), \
                    patch("native_bash.sys.platform", platform), \
                    patch("native_bash.bridge_bash", return_value="C:/Git/bin/bash.exe"), \
                    patch("layout_gate.subprocess.check_output", return_value="/bin/loomc\n") as check:
                self.assertEqual(gate.loom_binary(), "/bin/loomc")
                self.assertEqual(check.call_args.args[0], expected)
                self.assertEqual(check.call_args.kwargs.get("encoding"), "utf-8")

    def test_missing_native_bash_reports_actionable_error(self):
        with patch.dict(os.environ, {"LOOM_BIN": ""}), patch("native_bash.sys.platform", "win32"), \
                patch("native_bash.bridge_bash", return_value=None), patch("layout_gate.subprocess.check_output") as check:
            with self.assertRaisesRegex(ValueError, "native Git Bash or MSYS2 Bash"):
                gate.loom_binary()
            check.assert_not_called()

    def test_is_module_decodes_utf8_output(self):
        run = subprocess.run

        def loom(command, **kwargs):
            kwargs.setdefault("encoding", "cp1252")
            output = '{"error":"0:0: no views (Привет)","ok":false}'
            script = f"import sys; sys.stdout.buffer.write({output.encode('utf-8')!r}); sys.exit(1)"
            return run([sys.executable, "-c", script], **kwargs)

        with tempfile.TemporaryDirectory() as folder, patch("layout_gate.subprocess.run", side_effect=loom):
            self.assertTrue(gate.is_module("loom", Path(folder) / "rules.loom"))

    def test_git_reference_cannot_expand_recorded_allowances(self):
        issue = {"element": "x", "rule": "spacing", "detail": "3"}
        self.assertFalse(gate.compare_shot("new", "builtin", "extra", [issue], [issue]))
        self.assertTrue(gate.compare_shot("new", "builtin", "extra", [issue], []))
        self.assertTrue(gate.compare_shot("input.text", "builtin", "input.text-default-dark", [issue], [issue]))

    @patch("layout_gate.subprocess.run")
    def test_only_viewless_documents_without_a_mock_are_modules(self, run):
        run.return_value.returncode = 1
        run.return_value.stdout = '{"error":"0:0: no views","ok":false}'
        run.return_value.stderr = ""
        with tempfile.TemporaryDirectory() as folder:
            file = Path(folder) / "rules.loom"
            self.assertTrue(gate.is_module("loomc-telegram", file))
            run.return_value.stdout = '{"error":"3:1: unknown function","ok":false}'
            self.assertFalse(gate.is_module("loomc-telegram", file))
            run.return_value.stdout = '{"error":"0:0: no views","ok":false}'
            file.with_suffix(".mock.json").write_text("{}")
            self.assertFalse(gate.is_module("loomc-telegram", file))
            file.with_suffix(".mock.json").unlink()
            for stdout, stderr in (
                ('{"ok":false,"error":"unknown key: no views"}', ""),
                ('{"ok":false,"error":"3:1: unknown function"}', "warning: helper has no views"),
                ("not json", "no views"),
            ):
                with self.subTest(stdout=stdout, stderr=stderr):
                    run.return_value.stdout = stdout
                    run.return_value.stderr = stderr
                    self.assertFalse(gate.is_module("loomc-telegram", file))

    def test_non_utf8_unrelated_path_does_not_abort_screen_discovery(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(gate, "ROOT", Path(folder)):
            screen = gate.ROOT / "packages/A/Sources/A/Loom/nav.loom"
            screen.parent.mkdir(parents=True)
            screen.write_text('Text("hi")\n', encoding="utf-8")
            screen.with_suffix(".mock.json").write_text("{}", encoding="utf-8")
            with patch.object(gate, "git", side_effect=[b"", b"notes/\xff\0packages/A/Sources/A/Loom/nav.loom\0"]):
                self.assertEqual(gate.changed_screens("HEAD"), [screen])

    def test_skin_and_theme_separation(self):
        issue = {"element": "@0.0.0.0.0", "rule": "contrast", "detail": "2.8"}
        for skin in ("builtin", "desktop-base", "tdesktop"):
            self.assertFalse(gate.compare_shot("input.text", skin, "input.text-default", [issue]))
            self.assertTrue(gate.compare_shot("input.text", skin, "input.text-default-dark", [issue]))

    def test_a_broken_baseline_is_named_before_anything_is_rendered(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder, "layout-baseline.json")
            name = "tools/loom/layout-baseline.json"
            for content, reason in (
                (None, "No such file or directory"),
                (b"", "not JSON: Expecting value: line 1 column 1 (char 0)"),
                (b"\xff\xfe", "not UTF-8 text"),
                (b"\xef\xbb\xbf{}", "not JSON: Unexpected UTF-8 BOM (decode using utf-8-sig): line 1 column 1 (char 0)"),
                (b"[]", "expected an object of finding counts for each shot"),
                (b"null", "expected an object of finding counts for each shot"),
                (b'{"builtin/a/a-default": 1}', "expected an object of finding counts for each shot"),
                (b'{"builtin/a/a-default": {"contrast/close": "1"}}', "expected an object of finding counts for each shot"),
            ):
                if content is None:
                    path.unlink(missing_ok=True)
                else:
                    path.write_bytes(content)
                with self.subTest(content=content), patch.object(gate, "BASELINE", path), patch.object(
                    gate, "loom_binary", return_value="loom"
                ), patch.object(gate, "is_module", side_effect=AssertionError("rendered")), patch.object(
                    sys, "argv", ["layout_gate.py", "--update-baseline", "sample.loom"]
                ):
                    with self.assertRaises(ValueError) as raised:
                        gate.main()
                    self.assertEqual(str(raised.exception), f"{name}: {reason}")
                    self.assertEqual(path.read_bytes() if content is not None else None, content)
            path.write_bytes(b'{"builtin/a/a-default": {"contrast/close": 1}}\r\n')
            with patch.object(gate, "BASELINE", path):
                self.assertEqual(gate.baseline(), {"builtin/a/a-default": {"contrast/close": 1}})


if __name__ == "__main__":
    unittest.main()
