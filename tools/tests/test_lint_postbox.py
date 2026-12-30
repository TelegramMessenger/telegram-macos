import contextlib
import importlib.machinery
import importlib.util
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

loader = importlib.machinery.SourceFileLoader("lint_postbox", str(Path(__file__).resolve().parents[1] / "lint-postbox"))
lint = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
loader.exec_module(lint)


class PostboxTests(unittest.TestCase):
    @unittest.skipUnless(sys.platform == "linux", "требуется ограничение размера файла Linux")
    def test_invalid_baseline_cannot_hide_a_new_import_or_be_rewritten(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            subprocess.run(["git", "init", "-q", name], check=True)
            source = root / "packages/A/Sources/A/a.swift"
            source.parent.mkdir(parents=True)
            source.write_text("import Postbox\n")
            baseline = root / "tools/lint-postbox.baseline.json"
            baseline.parent.mkdir()
            for payload in ('{"packages/A": NaN}', '{"packages/A": true}', '{"packages/A": 1.5}', '[]', '{"packages/A": -1}', '{"packages/A":'):
                for mode in ("--ci", "--update-baseline"):
                    with self.subTest(payload=payload, mode=mode):
                        baseline.write_text(payload)
                        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()) as errors:
                            self.assertEqual(lint.main([mode], root), 1)
                        self.assertIn(baseline.name, errors.getvalue())
                        self.assertEqual(baseline.read_text(), payload)

    def test_partial_baseline_write_preserves_previous_limits(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            subprocess.run(["git", "init", "-q", name], check=True)
            tools = root / "tools"
            tools.mkdir()
            for name in ("lint-postbox", "checkout_links.py", "swift_masking.py"):
                shutil.copyfile(Path(lint.__file__).parent / name, tools / name)
            expected = {}
            for index in range(24):
                unit = f"packages/PostboxAudit{index:02}"
                file = root / unit / "Sources/Demo.swift"
                file.parent.mkdir(parents=True)
                file.write_text("import Postbox\n", encoding="utf-8")
                expected[unit] = 1
            baseline = tools / "lint-postbox.baseline.json"
            baseline.write_text(json.dumps({unit: 2 for unit in expected}, indent=1) + "\n", encoding="utf-8")
            baseline.chmod(0o640)
            previous = baseline.read_bytes()
            files_before = set(tools.iterdir())
            command = [sys.executable, "-B", str(tools / "lint-postbox"), "--update-baseline"]
            result = subprocess.run(
                ["bash", "-c", 'ulimit -f 1 && exec "$@"', "bash", *command],
                cwd=root, env={**os.environ, "POSIXLY_CORRECT": "1"}, capture_output=True,
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(baseline.read_bytes(), previous)
            self.assertIn(b"cannot update", result.stderr)
            self.assertEqual(set(tools.iterdir()), files_before)

            subprocess.run(command, cwd=root, capture_output=True, check=True)
            self.assertEqual(json.loads(baseline.read_text()), expected)
            self.assertEqual(baseline.stat().st_mode & 0o777, 0o640)

    def test_directory_at_swift_path_cannot_lower_baseline(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            subprocess.run(["git", "init", "-q", name], check=True)
            tools = root / "tools"
            tools.mkdir()
            for name in ("lint-postbox", "checkout_links.py", "swift_masking.py"):
                shutil.copyfile(Path(lint.__file__).parent / name, tools / name)
            path = "packages/A/Sources/A/Example.swift"
            source = root / path
            source.parent.mkdir(parents=True)
            source.write_text("import Postbox\n", encoding="utf-8")
            subprocess.run(["git", "add", "--", path], cwd=root, check=True)
            baseline = tools / "lint-postbox.baseline.json"
            baseline.write_text('{"packages/A": 1}\n', encoding="utf-8")
            original = baseline.read_bytes()
            source.unlink()
            source.mkdir()

            command = [sys.executable, "-B", str(tools / "lint-postbox")]
            result = subprocess.run([*command, "--update-baseline"], cwd=root, capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stdout)
            self.assertIn(path, result.stderr)
            self.assertEqual(baseline.read_bytes(), original)
            subprocess.run([*command, "--ci", "packages/B"], cwd=root, capture_output=True, check=True)
            result = subprocess.run([*command, "--ci", "packages/A"], cwd=root, capture_output=True, text=True)
            self.assertEqual(result.returncode, 1)
            self.assertIn(path, result.stderr)

            source.rmdir()
            subprocess.run([*command, "--update-baseline"], cwd=root, capture_output=True, check=True)
            self.assertEqual(json.loads(baseline.read_bytes()), {})

    def test_only_real_imports_reach_the_unit_counts(self):
        imports = [
            "\ufeffimport Postbox",
            "/* license */ import Postbox",
            "import/* module */Postbox",
            "import // explanation\n  Postbox",
            "@_spi(Test) import struct\nPostbox.PeerId",
            "public import /* outer /* inner */ */ class `Postbox`.Peer",
            "import Foundation; import `Postbox`",
            "#if os(Windows)\nimport Postbox\n#endif",
            'let example = "import Postbox"\nimport Postbox',
            "import`Postbox`",
            "@_spi(Test)import Postbox",
        ]
        examples = [
            "// example; import Postbox",
            "/* outer /* nested */\nimport Postbox\n*/",
            'let example = "a; import Postbox"',
            'let example = #"""\nimport Postbox\n"""#',
            'let example = #/; import Postbox/#',
            'let pattern = /a; import Postbox users/',
            'let pattern = /a; import Postbox; rest/',
            "func pattern() -> Regex<Substring> { return /a; import Postbox; rest/ }",
            "let pattern = flag ? /a; import Postbox; rest/ : /b/",
            "import struct TelegramCore.Postbox",
            "import PostboxTests",
            "import `PostboxTests`",
            "importPostbox",
            "import classPostbox",
        ]
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            subprocess.run(["git", "init", "-q", name], check=True)
            folder = root / "packages/A/Tests/ATests"
            folder.mkdir(parents=True)
            for index, text in enumerate(imports + examples):
                (folder / f"case{index}.swift").write_text(text + "\n", encoding="utf-8")
            expected = sorted(f"packages/A/Tests/ATests/case{i}.swift" for i in range(len(imports)))
            self.assertEqual(lint.importing(root), {"packages/A:tests": expected})

    def test_swift_horizontal_whitespace_does_not_hide_imports(self):
        for space in ("\v", "\f", "\u00a0"):
            for text in (
                f"{space}import Postbox",
                f"@_exported{space}import Postbox",
                f"@_spi(Test){space}import struct Postbox.PeerId",
                f"public{space}import Postbox",
                f"import Postbox{space}; import Foundation",
            ) + ((f"import struct Postbox{space}.PeerId",) if space != "\u00a0" else ()):
                with self.subTest(text=repr(text)):
                    self.assertTrue(lint.imports_postbox(text))
            for text in (
                f"//{space}import Postbox",
                f'let example = "{space}import Postbox"',
                f"import PostboxTests{space}",
                f"{space}import TelegramCore",
            ):
                with self.subTest(text=repr(text)):
                    self.assertFalse(lint.imports_postbox(text))

    def test_ci_counts_swift_imports_with_nonstandard_horizontal_whitespace(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            subprocess.run(["git", "init", "-q", name], check=True)
            folder = root / "packages/A/Sources/A"
            folder.mkdir(parents=True)
            for name, text in (
                ("Vertical.swift", "\vimport Postbox\n"),
                ("Form.swift", "@_exported\fimport Postbox\n"),
                ("Space.swift", "import Postbox\u00a0;\n"),
            ):
                (folder / name).write_text(text, encoding="utf-8")
            baseline = root / "tools/lint-postbox.baseline.json"
            baseline.parent.mkdir()
            baseline.write_text("{}", encoding="utf-8")
            with contextlib.redirect_stdout(io.StringIO()) as output:
                self.assertEqual(lint.main(["--ci"], root), 1)
            self.assertIn("packages/A: 3 files import Postbox, 0 are recorded", output.getvalue())

    def test_every_form_of_the_import_counts_and_other_modules_do_not(self):
        for text in ("import Postbox", "import Foundation; import Postbox", "@testable import Postbox", "import struct Postbox.PeerId", "  internal import Postbox"):
            self.assertTrue(lint.imports_postbox("import A\n" + text + "\n"), text)
        for text in ("import PostboxRust", "// import Postbox", 'let a = "import Postbox"', "import TelegramCore"):
            self.assertFalse(lint.imports_postbox(text), text)

    def test_git_source_links_keep_the_same_units_without_native_symlinks(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            subprocess.run(["git", "init", "-q", name], check=True)

            def git(*args, data=None):
                return subprocess.run(["git", "-C", name, *args], input=data, capture_output=True, check=True).stdout

            git("config", "core.symlinks", "false")

            def write(path, text):
                file = root / path
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text(text, encoding="utf-8")

            def link(path, target):
                oid = git("hash-object", "-w", "--stdin", data=target.encode()).decode().strip()
                git("update-index", "--add", "--cacheinfo", f"120000,{oid},{path}")
                git("checkout-index", "-f", "--", path)
                self.assertFalse((root / path).is_symlink())
                self.assertEqual((root / path).read_text(encoding="utf-8"), target)

            real = "packages/A/Sources/A/Real.swift"
            linked = "packages/A/Sources/Shared/Link.swift"
            chain = "packages/A/Sources/Shared/Chain.swift"
            cross = "packages/B/Sources/B/Cross.swift"
            submodule = "packages/A/Tests/ATests/External.swift"
            write(real, "import Postbox\n")
            write("submodules/external/Source.swift", "import Postbox\n")
            write("unrelated/Source.swift", "import Postbox\n")
            link(linked, "../A/Real.swift")
            link(chain, "Link.swift")
            link(cross, "../../../A/Sources/A/Real.swift")
            link(submodule, "../../../../submodules/external/Source.swift")
            write("packages/A/Sources/Shared/Plain.swift", "../A/Real.swift")
            git("add", real)
            expected = {"packages/A": [real, chain, linked], "packages/A:tests": [submodule], "packages/B": [cross]}
            self.assertEqual(lint.importing(root), expected)

            baseline = root / "tools/lint-postbox.baseline.json"
            recorded = {"packages/A": 3, "packages/A:tests": 1, "packages/B": 1}
            write("tools/lint-postbox.baseline.json", json.dumps(recorded))
            with contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(lint.main(["--ci"], root), 0)
                self.assertEqual(lint.main(["--update-baseline"], root), 0)
            self.assertEqual(json.loads(baseline.read_text()), recorded)
            baseline.write_text(json.dumps({"packages/A": 1}), encoding="utf-8")
            with contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(lint.main(["--ci"], root), 1)

            (root / linked).write_text("import Postbox\n", encoding="utf-8")
            self.assertEqual(lint.importing(root), expected)

            (root / linked).write_text("import Postbox\nstruct TestAlias {}\n", encoding="utf-8")
            self.assertEqual(lint.importing(root), expected)
            default_links = lint.checkout_links(root, include_submodules=True, recognize_materialized=True)
            self.assertIsNone(default_links[str(root / linked)])
            self.assertIsNone(default_links[str(root / chain)])
            for materialized in ("import Postbox", "import Postbox // docs/source.swift", "import`Postbox`"):
                (root / linked).write_text(materialized, encoding="utf-8")
                self.assertEqual(lint.importing(root), expected)
            for materialized in ("// note", "import`Foundation`"):
                (root / linked).write_text(materialized, encoding="utf-8")
                unresolved = set()
                self.assertEqual(lint.importing(root, unresolved)["packages/A"], [real])
                self.assertFalse(unresolved)
            (root / linked).write_text("import Foundation\n", encoding="utf-8")
            self.assertEqual(lint.importing(root), {"packages/A": [real], "packages/A:tests": [submodule], "packages/B": [cross]})
            missing = "packages/A/Sources/Shared/Missing.swift"
            outside = "packages/A/Tests/ATests/Outside.swift"
            cycle_a, cycle_b = "packages/A/Sources/Shared/CycleA.swift", "packages/A/Sources/Shared/CycleB.swift"
            missing_submodule = "packages/A/Tests/ATests/MissingExternal.swift"
            changed_stub = "packages/A/Sources/Shared/Changed.swift"
            changed_absolute = "packages/A/Sources/Shared/ChangedAbsolute.swift"
            changed_directive = "packages/A/Sources/Shared/ChangedDirective.swift"
            changed_import = "packages/A/Sources/Shared/ChangedImport.swift"
            changed_struct = "packages/A/Sources/Shared/ChangedStruct.swift"
            changed_if = "packages/A/Sources/Shared/ChangedIf.swift"
            for path, target in ((changed_stub, "../A/Unavailable.swift"), (changed_absolute, "//outside/source.swift\n"),
                                 (changed_directive, "#if/Unavailable.swift"), (changed_import, "import Postbox/Unavailable.swift"),
                                 (changed_struct, "struct Foo/Unavailable.swift"), (changed_if, "#if /Unavailable.swift")):
                link(path, "../A/Real.swift")
                (root / path).write_text(target, encoding="utf-8")
            link(missing, "../A/Missing.swift")
            link(outside, "../../../../unrelated/Source.swift")
            link(cycle_a, "CycleB.swift")
            link(cycle_b, "CycleA.swift")
            link(missing_submodule, "../../../../submodules/external/Missing.swift")
            unresolved, missing_submodules = set(), set()
            self.assertEqual(lint.importing(root, unresolved, missing_submodules), {"packages/A": [real], "packages/A:tests": [submodule], "packages/B": [cross]})
            self.assertEqual(unresolved, {missing, outside, cycle_a, cycle_b, changed_stub, changed_absolute, changed_directive, changed_import, changed_struct, changed_if})
            self.assertEqual(missing_submodules, {missing_submodule})
            baseline.write_text(json.dumps({"packages/A": 5, "packages/A:tests": 2, "packages/B": 2}), encoding="utf-8")
            before = baseline.read_bytes()
            for arguments in (["--ci"], ["--update-baseline"], ["packages/A"], []):
                with self.subTest(arguments=arguments), contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()) as errors:
                    self.assertEqual(lint.main(arguments, root), 1)
                    self.assertIn("Incomplete Postbox import audit", errors.getvalue())
                    self.assertIn(missing, errors.getvalue())
                    self.assertEqual(baseline.read_bytes(), before)
            with contextlib.redirect_stdout(io.StringIO()) as output, contextlib.redirect_stderr(io.StringIO()) as errors:
                self.assertEqual(lint.main(["packages/B"], root), 0)
            self.assertEqual(output.getvalue(), cross + "\n")
            self.assertEqual(errors.getvalue(), "")

    def test_missing_submodule_is_partial_not_a_lower_baseline(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            subprocess.run(["git", "init", "-q", name], check=True)
            subprocess.run(["git", "-C", name, "config", "core.symlinks", "false"], check=True)
            path = "packages/A/Sources/A/External.swift"
            oid = subprocess.check_output(["git", "-C", name, "hash-object", "-w", "--stdin"],
                                          input=b"../../../../submodules/private/External.swift").decode().strip()
            subprocess.run(["git", "-C", name, "update-index", "--add", "--cacheinfo", f"120000,{oid},{path}"], check=True)
            subprocess.run(["git", "-C", name, "checkout-index", "-f", "--", path], check=True)
            baseline = root / "tools/lint-postbox.baseline.json"
            baseline.parent.mkdir()
            baseline.write_text('{"packages/A": 1}', encoding="utf-8")
            before = baseline.read_bytes()
            with contextlib.redirect_stdout(io.StringIO()) as output, contextlib.redirect_stderr(io.StringIO()) as errors:
                self.assertEqual(lint.main(["--ci"], root), 0)
            self.assertIn("Partial Postbox import audit", errors.getvalue())
            self.assertIn("0 known files import Postbox", output.getvalue())
            with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()) as errors:
                self.assertEqual(lint.main(["--update-baseline"], root), 0)
            self.assertIn(path, errors.getvalue())
            self.assertEqual(baseline.read_bytes(), before)
            real = root / "packages/B/Sources/B/Real.swift"
            real.parent.mkdir(parents=True)
            real.write_text("import Postbox\n", encoding="utf-8")
            baseline.write_text('{"packages/A": 1, "packages/B": 2}', encoding="utf-8")
            with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(lint.main(["--update-baseline"], root), 0)
            self.assertEqual(json.loads(baseline.read_text()), {"packages/A": 1, "packages/B": 1})

    def test_sparse_checkout_preserves_only_incomplete_units(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)

            def git(*args):
                subprocess.run(["git", "-C", name, *args], check=True, capture_output=True)

            git("init", "-q")
            visible = root / "packages/A/Sources/A/Visible.swift"
            skipped = root / "packages/A/Sources/A/Skipped.swift"
            removed = root / "packages/A/Tests/Old.swift"
            hidden = root / "packages/B/Hidden.swift"
            for file in (visible, skipped, removed, hidden):
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text("import Postbox\n", encoding="utf-8")
            git("add", "packages")
            git("update-index", "--skip-worktree", "packages/A/Sources/A/Skipped.swift", "packages/B/Hidden.swift")
            for file in (skipped, hidden, removed):
                file.unlink()
            baseline = root / "tools/lint-postbox.baseline.json"
            baseline.parent.mkdir()
            baseline.write_text('{"packages/A": 2, "packages/A:tests": 1, "packages/B": 1}', encoding="utf-8")

            with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()) as errors:
                self.assertEqual(lint.main(["--update-baseline"], root), 0)
            self.assertEqual(json.loads(baseline.read_text()), {"packages/A": 2, "packages/B": 1})
            self.assertIn("sparse", errors.getvalue())
            with contextlib.redirect_stdout(io.StringIO()) as output, contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(lint.main(["packages/A"], root), 1)
            self.assertEqual(output.getvalue(), "packages/A/Sources/A/Visible.swift\n")
            with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()) as errors:
                self.assertEqual(lint.main(["packages/A:tests"], root), 0)
            self.assertEqual(errors.getvalue(), "")
            for index in range(2):
                visible.with_name(f"New{index}.swift").write_text("import Postbox\n", encoding="utf-8")
            with contextlib.redirect_stdout(io.StringIO()) as output, contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(lint.main(["--ci"], root), 1)
            self.assertIn("packages/A: 3 files import Postbox, 2 are recorded", output.getvalue())

    def test_native_package_links_do_not_read_unrelated_paths(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            subprocess.run(["git", "init", "-q", name], check=True)
            folder = root / "packages/A/Sources/A"
            folder.mkdir(parents=True)
            outside = root / "Unrelated.swift"
            outside.write_text("import Postbox\n", encoding="utf-8")
            try:
                (folder / "Outside.swift").symlink_to(outside)
                (folder / "Missing.swift").symlink_to(folder / "Absent.swift")
            except OSError as error:
                self.skipTest(f"native symlinks are unavailable: {error}")
            unresolved = set()
            self.assertEqual(lint.importing(root), {})
            self.assertEqual(lint.importing(root, unresolved), {})
            self.assertEqual(unresolved, {"packages/A/Sources/A/Outside.swift", "packages/A/Sources/A/Missing.swift"})

    def test_a_unit_may_only_lose_imports(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            subprocess.run(["git", "init", "-q", name], check=True)
            files = [root / path for path in ("packages/A/Sources/A/a.swift", "packages/A/Tests/ATests/b.swift", "packages/B/Sources/B/c.swift")]
            for file in files:
                file.parent.mkdir(parents=True)
                file.write_text("import Postbox\n")
            baseline = root / "tools/lint-postbox.baseline.json"
            baseline.parent.mkdir()
            baseline.write_text(json.dumps({"packages/A": 2, "packages/A:tests": 1, "packages/C": 4}))

            def run(*arguments):
                with contextlib.redirect_stdout(io.StringIO()):
                    return lint.main(list(arguments), root)

            self.assertEqual(run("--ci"), 1)
            self.assertEqual(run("--ci", "packages/A"), 0)
            self.assertEqual(run("--ci", "packages/B"), 1)
            self.assertEqual(run("packages/B"), 0)
            files[2].write_text("import TelegramCore\n")
            self.assertEqual(run("--ci"), 0)
            self.assertEqual(run("--update-baseline"), 0)
            self.assertEqual(json.loads(baseline.read_text()), {"packages/A": 1, "packages/A:tests": 1})
            extra_test = files[1].with_name("extra.swift")
            extra_test.write_text("import Postbox\n")
            self.assertEqual(run("--ci", "packages/A"), 1)
            self.assertEqual(run("--ci", "packages/A:tests"), 1)
            self.assertEqual(run("--ci", "packages/B"), 0)


if __name__ == "__main__":
    unittest.main()
