import json
import os
import runpy
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TOOL = Path(__file__).resolve().parents[1] / "lint-swift-size"
measure = runpy.run_path(str(TOOL))["measure"]


class LintSwiftSizeTests(unittest.TestCase):
    def test_invalid_swift_size_config_does_not_hide_growth_or_update_ceiling(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            sources = root / "packages/A/Sources"
            sources.mkdir(parents=True)
            (sources / "Demo.swift").write_text("let a = 1\n")
            (root / "tools").mkdir()
            baseline = root / "tools/lint-swift-size.baseline.json"
            allow = root / "tools/lint-swift-size.allow.json"
            valid = '{"total": 0, "units": {"packages/A:sources": 0}}'
            cases = [
                (baseline, '{"total": NaN, "units": {"packages/A:sources": NaN}}'),
                (baseline, '{"total": true, "units": {"packages/A:sources": true}}'),
                (baseline, '{"total": 1.5, "units": {"packages/A:sources": 1.5}}'),
                (baseline, '[]'),
                (baseline, '{"total": -1, "units": {}}'),
                (baseline, '{"total": 0, "units": []}'),
                (allow, '["packages/A:sources"]'),
                (allow, '{"packages/A:sources": ""}'),
                (allow, '{"packages/A:sources": true}'),
            ]
            for path, payload in cases:
                for mode in ("--ci", "--update-baseline"):
                    with self.subTest(path=path.name, payload=payload, mode=mode):
                        baseline.write_text(valid)
                        allow.write_text("{}")
                        path.write_text(payload)
                        before = baseline.read_bytes()
                        result = subprocess.run([sys.executable, "-B", str(TOOL), mode], cwd=root, capture_output=True, text=True)
                        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                        self.assertIn(path.name, result.stderr)
                        self.assertNotIn("Traceback", result.stderr)
                        self.assertEqual(baseline.read_bytes(), before)

    def test_redirected_report_keeps_non_ascii_unit_in_baseline(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            (root / "tools").mkdir()
            sources = root / "packages" / "\u732b" / "Sources"
            sources.mkdir(parents=True)
            (sources / "Demo.swift").write_bytes(b"let a = 1\n")
            for encoding in ("cp1252:strict", "cp1251:surrogateescape", "utf-8:strict"):
                with self.subTest(encoding=encoding):
                    result = subprocess.run([sys.executable, "-B", str(TOOL), "--update-baseline"],
                                            cwd=root, env=dict(os.environ, PYTHONIOENCODING=encoding),
                                            capture_output=True)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    expected = "packages/\u732b:sources".encode(encoding.split(":")[0], "backslashreplace")
                    self.assertIn(expected, result.stdout)
                    baseline = json.loads((root / "tools/lint-swift-size.baseline.json").read_text())
                    self.assertEqual(baseline["units"], {"packages/\u732b:sources": 1})

    def test_json_stays_parseable_when_updating_baseline(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            (root / "tools").mkdir()
            (root / "Demo.swift").write_bytes(b"let a = 1\n")
            result = subprocess.run([sys.executable, "-B", str(TOOL), "--json", "--update-baseline"],
                                    cwd=root, capture_output=True, text=True, check=True)
            report = json.loads(result.stdout)
            baseline = json.loads((root / "tools/lint-swift-size.baseline.json").read_text())
            self.assertEqual(report["total"], 1)
            self.assertEqual(report["units"], baseline["units"])

    @unittest.skipUnless(sys.platform == "linux", "требуется ограничение размера файла Linux")
    def test_write_failure_preserves_existing_baseline(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            (root / "tools").mkdir()
            (root / "Demo.swift").write_bytes(b"let a = 1\nlet b = 2\n")
            args = [sys.executable, "-B", str(TOOL), "--update-baseline"]
            subprocess.run(args, cwd=root, capture_output=True, check=True)
            baseline = root / "tools/lint-swift-size.baseline.json"
            original = baseline.read_bytes()
            (root / "Demo.swift").write_bytes(b"let a = 1\n")

            result = subprocess.run(
                ["bash", "-c", 'ulimit -f 1 && exec "$@"', "bash", *args],
                cwd=root, capture_output=True,
                env=dict(os.environ, POSIXLY_CORRECT="1"),
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(b"cannot update tools/lint-swift-size.baseline.json", result.stderr)
            self.assertEqual(baseline.read_bytes(), original)
            self.assertEqual(list(baseline.parent.iterdir()), [baseline])

            subprocess.run(args, cwd=root, capture_output=True, check=True)
            self.assertEqual(json.loads(baseline.read_bytes())["total"], 1)

    def test_non_ascii_checkout_root(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory) / "Проект"
            sources = root / "packages/Demo/Sources"
            sources.mkdir(parents=True)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            (sources / "Demo.swift").write_bytes(b"let a = 1\n")
            result = subprocess.run(
                [sys.executable, "-X", "utf8=0", TOOL, "--json"],
                cwd=sources, env=dict(os.environ, LC_ALL="C", PYTHONCOERCECLOCALE="0"),
                capture_output=True,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(json.loads(result.stdout)["units"], {"packages/Demo:sources": 1})

    def test_quoted_paths_in_tree_and_worktree(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.addCleanup(os.chdir, os.getcwd())
        os.chdir(directory.name)
        subprocess.run(["git", "init", "-q"], check=True)
        sources = Path("packages/Demo/Sources")
        sources.mkdir(parents=True)
        (sources / "Пример.swift").write_bytes(b"let a = 1\nlet b = 2\n")
        subprocess.run(["git", "add", "packages"], check=True)
        tree = subprocess.check_output(["git", "write-tree"], text=True).strip()
        (sources / "café.swift").write_bytes(b"let c = 3\n")
        for setting in ("true", "false"):
            with self.subTest(quotePath=setting):
                subprocess.run(["git", "config", "core.quotePath", setting], check=True)
                self.assertEqual(measure(tree), {"packages/Demo:sources": 2})
                self.assertEqual(measure(), {"packages/Demo:sources": 3})

    def test_line_terminators_in_tree_and_worktree(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.addCleanup(os.chdir, os.getcwd())
        os.chdir(directory.name)
        subprocess.run(["git", "init", "-q"], check=True)
        sources = Path("packages/Demo/Sources")
        sources.mkdir(parents=True)
        (sources / "LF.swift").write_bytes(b"let a = 1\nlet b = 2")
        (sources / "CRLF.swift").write_bytes(b"let c = 3\r\nlet d = 4\r\n")
        (sources / "Mixed.swift").write_bytes(b"let e = 5\rlet f = 6\nlet g = 7\r\nlet h = 8\r")
        subprocess.run(["git", "-c", "core.autocrlf=false", "add", "packages"], check=True)
        tree = subprocess.check_output(["git", "write-tree"], text=True).strip()
        self.assertEqual(measure(tree), {"packages/Demo:sources": 7})
        self.assertEqual(measure(), {"packages/Demo:sources": 7})

    def test_ci_rejects_growth_in_cr_terminated_source(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            (root / "tools").mkdir()
            source = root / "Demo.swift"
            source.write_bytes(b"let a = 1\rlet b = 2\rlet c = 3\r")
            args = [sys.executable, "-B", str(TOOL), "--json"]
            result = subprocess.run([*args, "--update-baseline"], cwd=root, capture_output=True, check=True)
            self.assertEqual(json.loads(result.stdout)["total"], 3)
            source.write_bytes(source.read_bytes() + b"let d = 4\r")
            result = subprocess.run([*args, "--ci"], cwd=root, capture_output=True)
            self.assertEqual(result.returncode, 1, result.stdout)
            self.assertEqual(json.loads(result.stdout)["total"], 4)

    def test_sparse_checkout_cannot_lower_or_certify_the_global_ceiling(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)

            def git(*args):
                return subprocess.run(["git", *args], cwd=root, check=True, capture_output=True)

            def lint(*args):
                return subprocess.run([sys.executable, "-B", str(TOOL), *args], cwd=root,
                                      capture_output=True, text=True)

            git("init", "-q")
            (root / "tools").mkdir()
            for path, lines in (("packages/A/Sources/A.swift", 2), ("packages/B/Sources/B.swift", 5),
                                ("third-party/vendor.swift", 9)):
                file = root / path
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_bytes(b"let value = 0\n" * lines)
            self.assertEqual(lint("--update-baseline").returncode, 0)
            baseline = root / "tools/lint-swift-size.baseline.json"
            full = baseline.read_bytes()
            self.assertEqual(json.loads(full)["total"], 7)
            git("add", ".")
            git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm", "fixture")
            git("sparse-checkout", "init", "--cone")
            git("sparse-checkout", "set", "packages/A", "tools")
            self.assertFalse((root / "packages/B/Sources/B.swift").exists())
            for args in (("--ci",), ("--update-baseline",), ("--json",)):
                with self.subTest(args=args):
                    result = lint(*args)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("sparse checkout", result.stderr)
                    self.assertEqual(baseline.read_bytes(), full)
            git("sparse-checkout", "set", "packages/A", "packages/B", "tools")
            self.assertFalse((root / "third-party/vendor.swift").exists())
            self.assertEqual(lint("--ci").returncode, 0)
            self.assertEqual(lint("--update-baseline").returncode, 0)
            self.assertEqual(baseline.read_bytes(), full)
            (root / "packages/B/Sources/B.swift").unlink()
            self.assertEqual(lint("--update-baseline").returncode, 0)
            updated = json.loads(baseline.read_text())
            self.assertEqual(updated["total"], 2)
            self.assertEqual(updated["units"], {"packages/A:sources": 2})

    def test_exact_materialized_links_do_not_add_swift_lines_or_new_units(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.addCleanup(os.chdir, os.getcwd())
        root = Path(directory.name)
        os.chdir(root)
        subprocess.run(["git", "init", "-q"], check=True)

        def git(*args, data=None):
            return subprocess.run(["git", *args], input=data, capture_output=True, check=True).stdout

        git("config", "core.symlinks", "false")
        body = b"let a = 1\nlet b = 2\n"
        source = "packages/A/Sources/A/Real.swift"
        same = "packages/A/Sources/A/Copy.swift"
        alias = "packages/A/Sources/Shared/Alias.swift"
        cross = "packages/B/Sources/B/Alias.swift"

        def write(path, data):
            file = root / path
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_bytes(data)

        def link(path, target):
            oid = git("hash-object", "-w", "--stdin", data=target.encode()).decode().strip()
            git("update-index", "--add", "--cacheinfo", f"120000,{oid},{path}")
            git("checkout-index", "-f", "--", path)
            self.assertFalse((root / path).is_symlink())
            self.assertEqual((root / path).read_text(), target)

        write(source, body)
        write(same, body)
        git("add", source)
        link(alias, "../A/Real.swift")
        link(cross, "../../../A/Sources/A/Real.swift")
        tree = git("write-tree").decode().strip()
        self.assertEqual(measure(tree), {"packages/A:sources": 2})
        write(alias, body)
        write(cross, body)
        self.assertEqual(measure(), {"packages/A:sources": 4})

        baseline = root / "tools/lint-swift-size.baseline.json"
        baseline.parent.mkdir()
        data = {"policy": runpy.run_path(str(TOOL))["POLICY"], "total": 4, "units": {"packages/A:sources": 4}}
        baseline.write_text(json.dumps(data, indent=1) + "\n")
        before = baseline.read_bytes()
        for flags in (["--ci"], ["--update-baseline"]):
            result = subprocess.run([sys.executable, "-B", str(TOOL), *flags], capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(baseline.read_bytes(), before)

        write(alias, body + b"let c = 3\n")
        self.assertEqual(measure(), {"packages/A:sources": 7})
        result = subprocess.run([sys.executable, "-B", str(TOOL), "--ci"], capture_output=True)
        self.assertEqual(result.returncode, 1, result.stdout)
        oid = git("hash-object", "-w", "--stdin", data=body).decode().strip()
        git("update-index", "--add", "--cacheinfo", f"100644,{oid},{cross}")
        self.assertEqual(measure(), {"packages/A:sources": 7, "packages/B:sources": 2})
        write(alias, body)
        self.assertEqual(measure(), {"packages/A:sources": 4, "packages/B:sources": 2})
        git("config", "core.symlinks", "true")
        self.assertEqual(measure(), {"packages/A:sources": 6, "packages/B:sources": 2})

    def test_materialized_link_targets_must_themselves_be_counted_tracked_swift(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.addCleanup(os.chdir, os.getcwd())
        root = Path(directory.name)
        os.chdir(root)
        subprocess.run(["git", "init", "-q"], check=True)

        def git(*args, data=None):
            return subprocess.run(["git", *args], input=data, capture_output=True, check=True).stdout

        git("config", "core.symlinks", "false")
        body = b"let a = 1\nlet b = 2\n"
        real = "packages/A/Sources/A/Real.swift"
        other = "packages/A/Sources/A/Other.swift"
        excluded = "packages/Loom/Sources/Excluded.swift"
        text = "packages/A/Sources/A/Text.txt"
        untracked = "packages/A/Sources/A/Untracked.swift"
        external = "submodules/private/External.swift"

        def write(path, data):
            file = root / path
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_bytes(data)

        def link(path, target):
            oid = git("hash-object", "-w", "--stdin", data=target.encode()).decode().strip()
            git("update-index", "--add", "--cacheinfo", f"120000,{oid},{path}")
            git("checkout-index", "-f", "--", path)
            self.assertFalse((root / path).is_symlink())
            write(path, body)

        for path in (real, other, excluded, text, untracked, external):
            write(path, body)
        git("add", real, other, excluded, text, external)
        link("packages/A/Sources/Shared/Direct.swift", "../A/Real.swift")
        link("packages/A/Sources/Shared/Retargeted.swift", "../A/Real.swift")
        oid = git("hash-object", "-w", "--stdin", data=b"../A/Other.swift").decode().strip()
        git("update-index", "--add", "--cacheinfo", f"120000,{oid},packages/A/Sources/Shared/Retargeted.swift")
        self.assertEqual(measure(), {"packages/A:sources": 6})
        link("packages/A/Sources/Shared/Chain.swift", "Direct.swift")
        link("packages/A/Sources/Shared/Excluded.swift", "../../../Loom/Sources/Excluded.swift")
        link("packages/A/Sources/Shared/Text.swift", "../A/Text.txt")
        link("packages/A/Sources/Shared/Untracked.swift", "../A/Untracked.swift")
        link("packages/A/Sources/Shared/External.swift", "../../../../submodules/private/External.swift")
        self.assertEqual(measure(), {"packages/A:sources": 16})

    def test_failed_revision_blob_read_is_not_counted_as_empty(self):
        from unittest.mock import patch

        listing = subprocess.CompletedProcess([], 0, stdout=b"100644 blob 0\tpackages/P/A.swift\0")
        with patch.object(subprocess, "run", side_effect=[
            listing,
            subprocess.CalledProcessError(128, ["git", "show"]),
        ]):
            with self.assertRaises(SystemExit) as ctx:
                measure("HEAD")
        self.assertEqual(ctx.exception.code, 1)

    def test_revision_skips_swift_symlinks_like_worktree(self):
        from unittest.mock import patch

        tree_listing = subprocess.CompletedProcess([], 0, stdout=b"120000 blob 0\tpackages/P/A.swift\0")
        worktree_listing = subprocess.CompletedProcess([], 0, stdout=b"packages/P/A.swift\0")
        with patch.object(subprocess, "run", side_effect=[tree_listing, worktree_listing]), \
                patch("os.path.isfile", return_value=True), \
                patch("os.path.islink", return_value=True):
            self.assertEqual(measure("HEAD"), {})
            self.assertEqual(measure(), {})


if __name__ == "__main__":
    unittest.main()
