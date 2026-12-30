import contextlib
import importlib.machinery
import importlib.util
import io
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

TOOLS = Path(__file__).resolve().parents[1]
loader = importlib.machinery.SourceFileLoader("dead_code", str(TOOLS / "dead-code"))
spec = importlib.util.spec_from_loader("dead_code", loader)
tool = importlib.util.module_from_spec(spec)
loader.exec_module(tool)

RAW_ITEMS = [{
    "location": "packages/Demo/Sources/Demo/Demo.swift:1:15",
    "kind": "struct",
    "name": "UsedOutside",
    "hints": ["unused"],
    "accessibility": "public",
    "modules": ["Demo"],
}]


class RipgrepTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.write("packages/Demo/Sources/Demo/Demo.swift", "public struct UsedOutside {}\n")
        self.write("submodules/client/Use.swift", "import Demo\nlet value = UsedOutside()\n")
        for patch in (mock.patch.object(tool, "ROOT", str(self.root)), mock.patch.dict(os.environ, {"PATH": str(self.bin)})):
            patch.start()
            self.addCleanup(patch.stop)

    def write(self, path, text):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text, encoding="utf-8")

    def install_rg(self, script):
        rg = self.bin / "rg"
        rg.write_text("#!/bin/sh\n" + script, encoding="utf-8")
        rg.chmod(0o755)

    def assert_stops(self, action, message):
        errors = io.StringIO()
        with contextlib.redirect_stderr(errors), self.assertRaises(SystemExit) as stopped:
            action()
        self.assertEqual(stopped.exception.code, 2)
        self.assertIn(message, errors.getvalue())

    def test_missing_rg_stops_instead_of_reporting_used_code(self):
        self.assert_stops(lambda: tool.collect_findings(RAW_ITEMS, [], False), "needs ripgrep")

    def test_failed_rg_stops_instead_of_reporting_used_code(self):
        self.install_rg("echo broken search >&2\nexit 2\n")
        self.assert_stops(lambda: tool.collect_findings(RAW_ITEMS, [], False), "broken search")

    def test_missing_rg_is_reported_before_the_build(self):
        with mock.patch.object(tool, "build_indexes") as build, mock.patch.object(tool, "run_periphery", return_value=[]):
            self.assert_stops(lambda: tool.main([]), "needs ripgrep")
        build.assert_not_called()

    def test_externally_used_declaration_is_kept(self):
        self.install_rg('case "$*" in *.swift*) echo submodules/client/Use.swift;; esac\n')
        self.assertEqual(tool.collect_findings(RAW_ITEMS, [], False), [])

    def test_search_without_matches_reports_the_declaration(self):
        self.install_rg("exit 1\n")
        findings = tool.collect_findings(RAW_ITEMS, [], False)
        self.assertEqual([entry["name"] for entry in findings], ["UsedOutside"])


class DeadCodeHeuristicTests(unittest.TestCase):
    def test_enclosing_struct_ignores_braces_in_string_literals(self):
        cache = tool.SourceCache()
        cache.lines_cache["x"] = [
            "struct A {",
            'let s = "}"',
            "var value: Int",
            "}",
        ]
        self.assertEqual(cache.enclosing_struct("x", 3), "A")

    def test_app_intents_import_after_first_thirty_lines(self):
        cache = tool.SourceCache()
        cache.lines_cache["i"] = [""] * 30 + ["import AppIntents"]
        self.assertTrue(cache.is_app_intents_file("i"))

    def test_inactive_branch_comments_do_not_retain_identifiers(self):
        source = "#if RELEASE\n// ghost\n#endif"
        with mock.patch.object(tool, "run_rg", return_value=["x"]), \
                mock.patch("os.path.isdir", return_value=True), \
                mock.patch("builtins.open", mock.mock_open(read_data=source)):
            self.assertEqual(tool.collect_inactive_conditional_idents(), set())

    def test_external_importer_prefilter_accepts_scoped_imports(self):
        import re

        source = "import struct Foo.Bar\nlet x = Bar()"

        class Buffer(io.StringIO):
            name = "buf"

            def close(self):
                pass

        buf = Buffer()

        def fake_rg(cmd):
            return ["x"] if any(re.search(pat, source) for pat in buf.getvalue().splitlines()) else []

        with mock.patch("os.path.isdir", return_value=True), \
                mock.patch.object(tool.tempfile, "NamedTemporaryFile", return_value=buf), \
                mock.patch("os.unlink"), \
                mock.patch.object(tool, "run_rg", fake_rg):
            self.assertEqual(tool.find_external_swift_importers({"Foo"}), ["x"])


class BaselineTests(unittest.TestCase):
    FINDING = {"package": "Demo", "file": "Sources/Demo/Demo.swift", "kind": "struct", "name": "Unused",
               "location": "packages/Demo/Sources/Demo/Demo.swift:1", "hints": ["unused"]}

    def run_ci(self, baseline):
        output, errors = io.StringIO(), io.StringIO()
        with mock.patch.object(tool, "require_rg"), mock.patch.object(tool, "build_indexes"), mock.patch.object(
            tool, "run_periphery", return_value=[]
        ), mock.patch.object(tool, "collect_findings", return_value=[dict(self.FINDING)]), contextlib.redirect_stdout(
            output
        ), contextlib.redirect_stderr(errors):
            status = tool.main(["--ci", "--baseline", str(baseline)])
        return status, output.getvalue(), errors.getvalue()

    def test_a_broken_baseline_is_named_without_a_traceback(self):
        with tempfile.TemporaryDirectory() as folder:
            baseline = Path(folder, "baseline.json")
            for content, reason in (
                (b"", "not JSON: Expecting value: line 1 column 1 (char 0)"),
                (b"\xff\xfe", "not UTF-8 text"),
                (b"\xef\xbb\xbf{}", "not JSON: Unexpected UTF-8 BOM (decode using utf-8-sig): line 1 column 1 (char 0)"),
                (b"[]", "expected an object with a list of entries"),
                (b"null", "expected an object with a list of entries"),
                (b'{"entries": 1}', "expected an object with a list of entries"),
                (b'{"entries": "Demo"}', "expected an object with a list of entries"),
                (b'{"entries": [1]}', "expected an object with a list of entries"),
            ):
                baseline.write_bytes(content)
                with self.subTest(content=content):
                    self.assertEqual(self.run_ci(baseline), (2, "", f"Invalid baseline file: {baseline}: {reason}\n"))
            self.assertEqual(self.run_ci(folder), (2, "", f"Missing baseline file: {folder}\n"))
            baseline.write_bytes(('{"entries": ["%s"]}\r\n' % tool.fingerprint(self.FINDING)).encode("utf-8"))
            self.assertEqual(self.run_ci(baseline), (0, "", ""))
            baseline.write_bytes(b"{}")
            status, output, errors = self.run_ci(baseline)
            self.assertEqual((status, errors), (1, ""))
            self.assertIn("Unused", output)


if __name__ == "__main__":
    unittest.main()
