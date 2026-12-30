import importlib.machinery
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "tools/loom/fixtures-to-test"
sys.path.insert(0, str(ROOT / "tools"))
from native_bash import bridge_bash
loader = importlib.machinery.SourceFileLoader("fixtures_to_test", str(SCRIPT))
spec = importlib.util.spec_from_loader("fixtures_to_test", loader)
converter = importlib.util.module_from_spec(spec)
loader.exec_module(converter)


class LiteralTests(unittest.TestCase):
    def value(self, value):
        return converter.loom_value(value, "case")

    def test_strings_escape_quotes_backslashes_and_interpolation(self):
        self.assertEqual(self.value('say "hi" \\ \\(x)'), '"say \\"hi\\" \\\\ \\\\(x)"')
        self.assertEqual(self.value("a\nb\tc"), '"a\\nb\\tc"')
        self.assertEqual(self.value("Привет 👍🏽"), '"Привет 👍🏽"')

    def test_strings_the_lexer_would_merge_go_through_json_parse(self):
        self.assertEqual(self.value("́x"), 'jsonParse("\\"\\\\u0301x\\"")')
        self.assertEqual(self.value("a\ń"), 'jsonParse("\\"a\\\\n\\\\u0301\\"")')
        self.assertTrue(self.value("cr\r").startswith("jsonParse("))
        self.assertTrue(self.value("\x01").startswith("jsonParse("))

    def test_prepend_does_not_swallow_escapes_or_the_closing_quote(self):
        for marker in ("\u0600", "\u06dd", "\u070f", "\u0d4e", "\U00011f02"):
            for suffix in ("\n", "\t", '"', "\\", ""):
                text = marker + suffix
                with self.subTest(text=text):
                    self.assertEqual(self.value(text), "jsonParse(" + json.dumps(json.dumps(text)) + ")")
        self.assertEqual(self.value("\u0600123"), '"\u0600123"')

    def test_marks_after_a_newline_or_tab_keep_the_control_character(self):
        for text in ("\n\u0e33", "\t\u0eb3", "\n\uff9e", "\t\U000e0020", "\n\u0897"):
            self.assertTrue(self.value(text).startswith("jsonParse("))
        self.assertEqual(self.value({"\U0001fae9": [3.0]}), '["\U0001fae9": [3.0]]')

    def test_record_keys_that_require_expressions_round_trip_as_json(self):
        for key in ("\u0600\n", "\u0301x", "line 1\r\nline 2", "\x00", "\u200d", "\ufeff\r"):
            record = {key: {"values": [True, None, 3.25, 2 ** 63 - 1]}}
            with self.subTest(key=key):
                expression = self.value(record)
                self.assertTrue(expression.startswith("jsonParse("), expression)
                self.assertEqual(json.loads(json.loads(expression.removeprefix("jsonParse(")[:-1])), record)

    def test_exceptional_keys_keep_sibling_literals_and_leading_bom(self):
        record = {"\r": 1, "\u0301": 2, "ordinary": [3.0]}
        self.assertEqual(self.value(record), r'[...jsonParse("{\"\\r\":1,\"\\u0301\":2}"), "ordinary": [3.0]]')
        for record in ({"\r": 1, "\ufeffa": 2}, {"\r": {"title": "\ufeffa"}, "ok": 2}):
            self.assertTrue(self.value(record).startswith("jsonParse("))

    def test_json_fallback_respects_loom_limits(self):
        for value in ({"\r": [0] * 8190}, "\r" + "a" * 65532):
            self.assertTrue(self.value(value).startswith("jsonParse("))
        nested = 1
        for _ in range(24):
            nested = [nested]
        for value in ({"\r": nested}, {"\r": [0] * 8191}, "\r" + "a" * 65533):
            with self.assertRaisesRegex(converter.FixtureError, "case:.*jsonParse"):
                self.value(value)
        wide = {"\r": 1, **{str(i): i for i in range(255)}}
        self.assertTrue(self.value(wide).startswith("[...jsonParse("))
        wide["extra"] = 2
        self.assertTrue(self.value(wide).startswith("jsonParse("))

    def test_numbers(self):
        self.assertEqual(self.value(3), "3")
        self.assertEqual(self.value(-7), "-7")
        self.assertEqual(self.value(3.0), "3.0")
        self.assertEqual(self.value(0.1), "0.1")
        self.assertEqual(self.value(1e-07), "0.0000001")
        self.assertEqual(self.value(-0.0), "-0.0")
        self.assertEqual(float(self.value(1.7976931348623157e308)), 1.7976931348623157e308)
        self.assertEqual(self.value(9007199254740993), "(9007199 * 1000000000 + 254740993)")
        self.assertEqual(self.value(-(2 ** 63)), "(-9223372036 * 1000000000 - 854775808)")
        with self.assertRaises(converter.FixtureError):
            self.value(2 ** 63)
        with self.assertRaises(converter.FixtureError):
            self.value(float("nan"))

    def test_other_values(self):
        self.assertEqual(self.value(None), "nil")
        self.assertEqual(self.value(True), "true")
        self.assertEqual(self.value([]), "[]")
        self.assertEqual(self.value({}), "[:]")
        self.assertEqual(self.value({"kind": "bot", "ids": [1, None]}), '["kind": "bot", "ids": [1, nil]]')


class RenderTests(unittest.TestCase):
    def cases(self, count, function="statusText"):
        return [{"fn": function, "args": [{"count": i}], "result": f"{i} bots", "name": f"case {i}", "where": "x"} for i in range(count)]

    def test_groups_expects_into_named_tests(self):
        text, lines = converter.render(self.cases(120), "statusText", 50, None)
        self.assertEqual(text.count("test \""), 3)
        self.assertIn('test "statusText fixtures 3" {', text)
        self.assertEqual(text.count("expect("), 120)
        self.assertEqual(lines['expect(statusText(["count": 7]) == "7 bots")'], ["case 7"])

    def test_tolerance_applies_to_a_double_result(self):
        case = {"fn": "ratio", "args": [1, 3], "result": 0.3333333333333333, "name": "r", "where": "x"}
        self.assertEqual(converter.expectation(case, 1e-09), "expect(abs(ratio(1, 3) - 0.3333333333333333) <= 0.000000001)")
        case["result"] = 2
        self.assertEqual(converter.expectation(case, 1e-09), "expect(ratio(1, 3) == 2)")

    def test_reserved_names_use_the_call_form(self):
        case = {"fn": "element", "args": ["row"], "result": "Row", "name": "e", "where": "x"}
        self.assertEqual(converter.expectation(case, None), 'expect(call("element", ["row"]) == "Row")')

    def test_rewrite_replaces_final_block_without_trailing_newline(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder).resolve() / "s.test.loom"
            before, _ = converter.render(self.cases(2), "statusText", 1, None)
            after, _ = converter.render(self.cases(1), "statusText", 1, None)
            path.write_text(before.rstrip("\n"), encoding="utf-8")
            converter.write(path, after, "statusText")
            self.assertEqual(path.read_text(encoding="utf-8"), after)

    def test_rewrite_keeps_commented_fixture_header(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "demo.test.loom"
            manual = 'test "keep" {\n    // test "f fixtures 1" {\n    expect(true)\n}\n'
            path.write_text(manual, encoding="utf-8")
            generated, _ = converter.render(self.cases(1, function="f"), "f", 50, None)
            converter.write(path, generated, "f")
            converter.write(path, generated, "f")
            result = path.read_text(encoding="utf-8")
            self.assertTrue(result.startswith(manual + "\n"))
            self.assertEqual(result.count('test "f fixtures 1" {'), 2)

    def test_rewriting_replaces_generated_blocks_and_keeps_other_tests(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "s.test.loom")
            with open(path, "w") as handle:
                handle.write('test "taps" {\n    tap("send")\n}\n')
            for count in (120, 30):
                text, _ = converter.render(self.cases(count), "statusText", 50, None)
                converter.write(path, text, "statusText")
            with open(path) as handle:
                result = handle.read()
            self.assertTrue(result.startswith('test "taps" {\n    tap("send")\n}\n\ntest "statusText fixtures 1" {'))
            self.assertEqual(result.count("expect("), 30)
            self.assertNotIn("fixtures 2", result)


class CommandTests(unittest.TestCase):
    def output_file(self, text=""):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        path = Path(folder.name, "demo.test.loom")
        path.write_text(text, encoding="utf-8")
        return str(path)

    def test_check_without_output_rejects_stale_tests(self):
        result = self.run_script("--check", "demo", "--loom", "false", stdin='{"fn":"f","result":999}\n')
        self.assertEqual(result.returncode, 2)
        self.assertIn("--out", result.stderr)

    def test_check_requires_matching_tests_and_a_successful_runner(self):
        path = self.output_file()

        def check():
            return converter.check("demo", path, "f", {"expect(f())": ["case"]}, "loom")

        for tests, code, message in [
            ([], 0, "no tests matched"),
            ([{"name": "other f fixtures 1"}], 0, "f fixtures 1"),
            ([{"name": "f fixtures 1"}], 1, "runner failed"),
            ([{"name": "f fixtures 1", "file": path}], 0, None),
        ]:
            with self.subTest(tests=tests, code=code):
                result = subprocess.CompletedProcess([], code, json.dumps({"tests": tests}), "runner failed" if code else "")
                with mock.patch.object(converter.subprocess, "run", return_value=result):
                    if message:
                        self.assertRaisesRegex(converter.FixtureError, message, check)
                    else:
                        self.assertEqual(check(), 0)

    def run_script(self, *arguments, stdin=""):
        return subprocess.run([sys.executable, "-I", "-B", str(SCRIPT), *arguments], input=stdin, capture_output=True, text=True)

    def test_check_requires_each_generated_batch(self):
        path = self.output_file()
        report = {"tests": [{"name": "f fixtures 1", "file": path}, {"name": "other f fixtures 2"}]}
        result = subprocess.CompletedProcess([], 0, json.dumps(report), "")
        with mock.patch.object(converter.subprocess, "run", return_value=result):
            with self.assertRaisesRegex(converter.FixtureError, "f fixtures 2"):
                converter.check("demo", path, "f", {"expect(f())": ["first", "second"]}, "loom", per_test=1)

    def test_check_decodes_the_loom_report_as_utf8(self):
        error = "expected 東京, got Привет"
        report = {"tests": [{"name": "f fixtures 1", "file": "demo.test.loom", "line": 2, "error": error}]}
        data = json.dumps(report, ensure_ascii=False).encode("utf-8")
        with tempfile.TemporaryDirectory() as folder:
            Path(folder, "test").write_text(
                f"import sys\nsys.stdout.buffer.write({data!r})\nsys.exit(1)\n", encoding="ascii")
            result = subprocess.run(
                [sys.executable, "-X", "utf8=0", "-B", str(SCRIPT), "--out", "demo.test.loom",
                 "--check", "demo", "--loom", sys.executable],
                cwd=folder, env=dict(os.environ, LC_ALL="C", PYTHONCOERCECLOCALE="0"),
                input=b'{"fn":"f","result":1,"name":"first"}\n', capture_output=True,
            )
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("FAIL first (demo.test.loom:2): " + error, result.stdout.decode("utf-8"))

    def test_check_requires_each_batch_to_come_from_the_output_file(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "old").mkdir()
            (root / "old/page.test.loom").touch()
            for path, code in [("old/page.test.loom", 2), ("missing.test.loom", 2), (None, 2),
                               ("old/../page.test.loom", 0)]:
                with self.subTest(path=path):
                    tests = [{"name": "f fixtures 1", "file": "page.test.loom"},
                             {"name": "f fixtures 2", "file": path}]
                    (root / "test").write_text(f"print({json.dumps({'tests': tests})!r})\n", encoding="utf-8")
                    result = subprocess.run(
                        [sys.executable, "-B", str(SCRIPT), "--out", "page.test.loom", "--check", "page",
                         "--per-test", "1", "--loom", sys.executable],
                        cwd=root, input='{"fn":"f","result":1}\n' * 2, capture_output=True, text=True,
                    )
                    self.assertEqual(result.returncode, code, result.stderr)
                    if code:
                        self.assertIn("f fixtures 2", result.stderr)
                        self.assertIn("page.test.loom", result.stderr)
                        self.assertNotIn("passed", result.stdout)

    def test_invalid_unicode_does_not_truncate_existing_tests(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder, "s.test.loom")
            original = b'test "handwritten" {\n    expect(true)\n}\n'
            for value in ("\ud800", {"\udfff": 1}, ["\ud800\n\u0301"]):
                with self.subTest(value=value):
                    path.write_bytes(original)
                    data = json.dumps({"fn": "f", "result": value})
                    result = self.run_script("--out", str(path), stdin=data)
                    self.assertEqual(path.read_bytes(), original)
                    self.assertEqual(result.returncode, 2)
                    self.assertIn("stdin:1", result.stderr)

            data = json.dumps({"fn": "f", "result": "\U0001f600"})
            result = self.run_script("--out", str(path), stdin=data)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("\U0001f600", path.read_text(encoding="utf-8"))

    def test_lossy_record_fallback_keeps_the_existing_tests(self):
        path = self.output_file("original\n")
        for record in ({"\r": [3.0]}, {"\r": -0.0}, {"\r": 2 ** 63}, {"\r": {"\ud800": 1}},
                       {"\r": "\udfff"}, {"\r": "\ufeffa", "ordinary": [3.0]}, {"é\r": 1, "e\u0301\r": 2}):
            with self.subTest(record=record):
                data = '{"fn":"f","result":1}\n' + json.dumps({"fn": "f", "result": record})
                result = self.run_script("--out", path, stdin=data)
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertIn("stdin:2", result.stderr)
                self.assertEqual(Path(path).read_text(encoding="utf-8"), "original\n")

    def test_equivalent_literal_keys_leave_existing_tests_untouched(self):
        path = Path(self.output_file('test "f fixtures 1" {\n    expect(f() == 0)\n}\n'))
        original = path.read_bytes()
        nested = [{"é": 1, "e\u0301": 2}]
        for case in ({"args": [nested], "result": 1}, {"result": nested}):
            with self.subTest(case=case):
                data = '{"fn":"f","result":1}\n' + json.dumps({"fn": "f", **case})
                result = self.run_script("--out", str(path), stdin=data)
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertIn("stdin:2: record keys", result.stderr)
                self.assertEqual(path.read_bytes(), original)

    def test_equivalent_keys_in_separate_records_keep_their_spelling(self):
        path = Path(self.output_file())
        data = json.dumps({"fn": "f", "result": [{"é": 1, "e": 2}, {"e\u0301": 3}]})
        result = self.run_script("--out", str(path), stdin=data)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('expect(f() == [["é": 1, "e": 2], ["e\u0301": 3]])', path.read_text(encoding="utf-8"))

    def test_reads_cases_among_other_lines(self):
        lines = "Test Case started\n" + json.dumps({"fn": "f", "args": [1], "result": "1"}) + "\n{\"other\": 1}\n"
        result = self.run_script("-", stdin=lines)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, 'test "f fixtures 1" {\n    expect(f(1) == "1")\n}\n')

    def test_utf8_bom_does_not_drop_the_first_case_in_each_input(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "cases.jsonl"
            path.write_text('{"fn":"f","result":1}\n{"fn":"f","result":2}\n', encoding="utf-8-sig")
            result = subprocess.run([sys.executable, "-B", str(SCRIPT), str(path), "-"],
                                    input='\ufeff{"fn":"f","result":3}\n', capture_output=True, encoding="utf-8")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.count("expect("), 3)
            for value in (1, 2, 3):
                self.assertIn(f"expect(f() == {value})", result.stdout)

    def test_piped_fixtures_use_utf8_even_with_a_legacy_code_page(self):
        case = {"fn": "label", "args": ["東京"], "result": "Привет 🐈"}
        result = subprocess.run(
            [sys.executable, "-B", str(SCRIPT), "-"],
            env=dict(os.environ, PYTHONIOENCODING="cp1252"),
            input=json.dumps(case, ensure_ascii=False).encode("utf-8"),
            capture_output=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('expect(label("東京") == "Привет 🐈")', result.stdout.decode("utf-8"))

    def test_a_cut_line_names_the_cause(self):
        result = self.run_script("-", stdin='{"fn": "f", "args": [1], "result": "1Test Case passed\n')
        self.assertEqual(result.returncode, 2)
        self.assertIn("stdin:1", result.stderr)
        self.assertIn("write the lines to a file", result.stderr)

    def test_rejects_cases_without_a_result_or_a_name(self):
        self.assertIn("needs a result", self.run_script("-", stdin='{"fn": "f", "args": []}\n').stderr)
        self.assertIn("fn must be a function name", self.run_script("-", stdin='{"fn": "a.b", "args": [], "result": 1}\n').stderr)

    def test_name_rejects_carriage_return(self):
        result = self.run_script("--name", "a\rb", stdin='{"fn":"f","result":1}\n')
        self.assertEqual(result.returncode, 2)
        self.assertIn("line breaks", result.stderr)

    def test_a_file_that_cannot_be_read_or_written_is_named_without_a_traceback(self):
        with tempfile.TemporaryDirectory() as folder:
            cases = Path(folder, "cases.jsonl")
            cases.write_text('{"fn":"f","result":1}\n', encoding="utf-8")
            binary = Path(folder, "binary.test.loom")
            binary.write_bytes(b"\xff\xfe")
            missing = str(Path(folder, "missing.jsonl"))
            nowhere = str(Path(folder, "nowhere", "f.test.loom"))
            for arguments, name in (
                ((missing,), missing),
                ((folder,), folder),
                ((str(binary),), str(binary)),
                ((str(cases), "--out", folder), folder),
                ((str(cases), "--out", str(binary)), str(binary)),
                ((str(cases), "--out", nowhere), nowhere),
            ):
                with self.subTest(arguments=arguments):
                    result = self.run_script(*arguments)
                    self.assertEqual(result.returncode, 2)
                    self.assertEqual(result.stdout, "")
                    self.assertEqual(result.stderr.count("\n"), 1, result.stderr)
                    self.assertTrue(result.stderr.startswith(f"fixtures-to-test: {name}: "), result.stderr)
            self.assertEqual(self.run_script(str(binary)).stderr, f"fixtures-to-test: {binary}: not UTF-8 text\n")
            self.assertEqual(binary.read_bytes(), b"\xff\xfe")
            self.assertEqual(sorted(os.listdir(folder)), ["binary.test.loom", "cases.jsonl"])

    def test_check_skips_braces_in_stdout_preamble(self):
        path = self.output_file()
        stdout = 'building {demo}\n' + json.dumps({"tests": [{"name": "f fixtures 1", "file": path}]})
        result = subprocess.CompletedProcess([], 0, stdout, "")
        with mock.patch.object(converter.subprocess, "run", return_value=result):
            self.assertEqual(converter.check("demo", path, "f", {"x": ["A"]}, "loom"), 0)

    def test_check_attributes_duplicate_expectations_to_the_failing_batch_only(self):
        import io
        cases = [{"fn": "f", "args": [], "result": 1, "name": n, "where": "x"} for n in "AB"]
        src, lines = converter.render(cases, "f", 1, None)
        path = self.output_file(src)
        report = {
            "tests": [
                {"name": "f fixtures 1", "file": path, "line": 2, "error": "oops"},
                {"name": "f fixtures 2", "file": path},
            ]
        }
        result = subprocess.CompletedProcess([], 1, json.dumps(report), "")
        out = io.StringIO()
        with mock.patch.object(converter.subprocess, "run", return_value=result), \
                mock.patch.object(sys, "stdout", out):
            self.assertEqual(converter.check("demo", path, "f", lines, "loom", 1), 1)
        self.assertIn("FAIL A (demo.test.loom:2): oops", out.getvalue())
        self.assertNotIn("A, B", out.getvalue())


class NativeWrapperTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix="fixture checkout ")
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.script = self.root / "tools/loom/fixtures-to-test"
        self.script.parent.mkdir(parents=True)
        shutil.copyfile(SCRIPT, self.script)
        shutil.copyfile(ROOT / "tools/native_bash.py", self.root / "tools/native_bash.py")
        self.wrapper = self.script.with_name("loom")
        self.wrapper.write_bytes(b'''#!/bin/bash
set -eu
[[ "$#" = 5 && "$1" = test && "$2" = demo && "$3" = --filter && "$4" = "f fixtures" && "$5" = --json ]]
grep -Fq 'expect(f(2) == 4)' "$FIXTURE_OUTPUT"
printf '%s\\n' "$FIXTURE_REPORT"
''')
        self.wrapper.chmod(0o755)
        self.output = self.root / "generated tests.test.loom"

    def check(self, *override, reported=None, **extra_env):
        env = dict(os.environ, FIXTURE_OUTPUT=self.output.as_posix(), FIXTURE_REPORT=json.dumps({
            "tests": [{"name": "f fixtures 1", "file": str(reported or self.output)}]}, ensure_ascii=True))
        env.update(extra_env)
        return subprocess.run([sys.executable, "-B", str(self.script), "--out", str(self.output),
                               "--check", "demo", *override], cwd=self.root, env=env,
                              input=b'{"fn":"f","args":[2],"result":4}\n', capture_output=True, timeout=30)

    def assert_passed(self, result):
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(b"1 passed, 0 failed (1 cases)", result.stdout)
        self.assertIn("expect(f(2) == 4)", self.output.read_text(encoding="utf-8"))

    def test_default_and_explicit_repository_wrapper(self):
        if not bridge_bash():
            self.skipTest("native Bash is needed for the shell fixture")
        stale = self.root / "other.test.loom"
        stale.touch()
        for override in ((), ("--loom", str(self.wrapper))):
            with self.subTest(override=override):
                self.assert_passed(self.check(*override))
                rejected = self.check(*override, reported=stale)
                self.assertEqual(rejected.returncode, 2, rejected.stderr)
                self.assertIn(b"other.test.loom", rejected.stderr)
                self.assertNotIn(b"passed", rejected.stdout)

    def test_explicit_native_binary_and_bash_overrides_remain_direct(self):
        entry = self.root / "test"
        entry.write_text('import os,sys\nassert sys.argv[1:] == ["demo", "--filter", "f fixtures", "--json"]\nprint(os.environ["FIXTURE_REPORT"])\n', encoding="utf-8")
        self.assert_passed(self.check("--loom", sys.executable))
        bash = bridge_bash()
        if bash:
            entry.write_bytes(b'''#!/bin/bash
set -eu
[[ "$#" = 4 && "$1" = demo && "$2" = --filter && "$3" = "f fixtures" && "$4" = --json ]]
printf '%s\\n' "$FIXTURE_REPORT"
''')
            self.assert_passed(self.check("--loom", bash))

    @unittest.skipUnless(sys.platform == "win32", "native Windows shell lookup")
    def test_missing_native_bash_reports_a_clear_error(self):
        empty = self.root / "empty PATH"
        empty.mkdir()
        result = self.check(PATH=str(empty))
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn(b"native Git Bash or MSYS2 Bash was not found", result.stderr)
        self.assertNotIn(b"Traceback", result.stderr)


if __name__ == "__main__":
    unittest.main()
