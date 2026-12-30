import json
import os
import runpy
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock


SCRIPT = Path(__file__).resolve().parents[1] / "tgtest"
sys.path.insert(0, str(SCRIPT.parent))

DRIVER = '''
import pathlib, runpy, shutil, subprocess, sys
real_which = shutil.which
shutil.which = lambda command: "bash" if command == "bash" else real_which(command)
real = subprocess.Popen
fixture = pathlib.Path(sys.argv[1])
script = sys.argv[2]
sys.path.insert(0, str(pathlib.Path(script).parent))
class FixtureProcess(real):
    def __init__(self, args, *more, **options):
        if args == ["bash", str(pathlib.Path(script).resolve().parents[1] / "rust/app/build.sh")]:
            arguments = ["build-rust-bridge"]
        elif args[0] == "swift":
            arguments = args[1:]
        else:
            raise AssertionError(args)
        super().__init__([sys.executable, "-B", str(fixture), *arguments], *more, **options)
subprocess.Popen = FixtureProcess
sys.argv = sys.argv[2:]
runpy.run_path(script, run_name="__main__")
'''

SWIFT = '''
import json, os, pathlib, sys, xml.etree.ElementTree as ET
args = sys.argv[1:]
data = json.loads(pathlib.Path(os.environ["TGTEST_FIXTURE"]).read_text(encoding="utf-8"))
with open(os.environ["TGTEST_COMMANDS"], "a", encoding="utf-8") as handle:
    handle.write(json.dumps(args) + "\\n")
if args == ["build-rust-bridge"]:
    sys.exit(data.get("bridge_status", 0))
if args[-1] == "list":
    print("\\n".join(data["listing"]))
    sys.exit(0)
if "--skip-build" in args and "--parallel" not in args:
    for line in data["lines"]:
        print(line)
    if data["status"]:
        sys.exit(data["status"])
if "--xunit-output" not in args:
    sys.exit(0)
report = pathlib.Path(args[args.index("--xunit-output") + 1])
retry = "--num-workers" in args and args[args.index("--num-workers") + 1] == "1"
reports = data["reports"] if not retry else data["retry"]
if "--verbose" in args:
    for line in data["retry_lines" if retry else "lines"]:
        print(line)
for backend, records in reports.items():
    path = report if backend == "main" else report.with_name(report.stem + "-swift-testing.xml")
    suite = ET.Element("testsuite")
    for record in records:
        classname, name, state = record
        case = ET.SubElement(suite, "testcase", classname=classname, name=name)
        if state != "ok":
            ET.SubElement(case, state)
    ET.ElementTree(suite).write(path, encoding="utf-8")
if not retry and data["status"] < 0:
    os.kill(os.getpid(), -data["status"])
sys.exit(data.get("status", 0) if not retry else 0)
'''


class LinuxManifestDiscoveryTests(unittest.TestCase):
    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux manifest")
    def test_no_candidate_does_not_run_swift(self):
        tool = runpy.run_path(str(SCRIPT))
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(subprocess, "run", side_effect=AssertionError("unexpected Swift")):
            self.assertEqual(tool["package_matches"](folder, {"NeverFound"}), set())

    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux manifest")
    @mock.patch.dict(os.environ, LOOM_PORTABLE="1")
    def test_real_linux_targets_exclusions_and_missing_swift(self):
        import shutil
        swift = shutil.which("swift")
        if swift is None:
            self.skipTest("needs Swift")
        root = SCRIPT.parent.parent
        live = root / "packages/LiveCaptions"
        custom = root / "packages/ChatHistoryPosition"
        if not (live / "Package.swift").is_file() or not (custom / "Package.swift").is_file():
            self.skipTest("needs repository packages")
        manifest = json.loads(subprocess.check_output([swift, "package", "--package-path", str(live), "dump-package"], text=True))
        active = next(target for target in manifest["targets"] if target["name"] == "CaptionResamplerTests")
        if "CaptionRecognizerTests.swift" not in active.get("exclude", []):
            self.skipTest("full native captions build has different targets")
        tool = runpy.run_path(str(SCRIPT))
        names = {"CaptionRecognizerTests", "CaptionResamplerTests"}
        self.assertEqual(tool["package_matches"](str(live), names), {"CaptionResamplerTests"})
        self.assertIn("ChatHistoryPositionTests", tool["package_matches"](str(custom), {"ChatHistoryPositionTests"}))
        with mock.patch.dict(os.environ, {"PATH": ""}):
            self.assertIn("CaptionRecognizerTests", tool["package_matches"](str(live), names))


class SelectorModuleTests(unittest.TestCase):
    def test_listing_distinguishes_class_from_directory_name(self):
        tool = runpy.run_path(str(SCRIPT))
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder) / "Tests" / "EmptyTests").mkdir(parents=True)
            self.assertEqual(tool["selector"](folder, "EmptyTests", {"DifferentTests"}), r"[./]EmptyTests(/|$)")
            self.assertEqual(tool["selector"](folder, "DifferentTests", {"DifferentTests"}), r"^DifferentTests\.")
            self.assertEqual(tool["selector"](folder, "EmptyTests"), r"^EmptyTests\.")


class BridgeBashTests(unittest.TestCase):
    resolve = staticmethod(runpy.run_path(str(SCRIPT))["bridge_bash"])

    def test_native_bash_is_used_on_posix(self):
        with mock.patch.object(sys, "platform", "linux"), mock.patch("shutil.which", return_value="/bin/bash"):
            self.assertEqual(self.resolve(), "/bin/bash")

    def test_windows_uses_git_bash_when_wsl_launcher_is_first(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            wsl = root / "Windows/System32/bash.exe"
            native = root / "Git/bin/bash.exe"
            native.parent.mkdir(parents=True)
            native.touch()
            for git_path in ("Git/cmd/git.exe", "Git/bin/git.exe", "Git/mingw64/bin/git.exe"):
                with self.subTest(git=git_path):
                    git = root / git_path
                    with mock.patch.object(sys, "platform", "win32"), mock.patch.dict(os.environ, PATH=str(wsl.parent)), \
                            mock.patch("shutil.which", side_effect=lambda name: str(wsl if name == "bash" else git)):
                        self.assertEqual(self.resolve(), str(native))

    def test_windows_uses_native_bash_later_on_path(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            wsl = root / "WindowsApps/bash.exe"
            native = root / "MSYS2/usr/bin/bash.exe"
            native.parent.mkdir(parents=True)
            native.touch()
            path = os.pathsep.join((str(wsl.parent), str(native.parent)))
            with mock.patch.object(sys, "platform", "win32"), mock.patch.dict(os.environ, PATH=path), \
                    mock.patch("shutil.which", side_effect=lambda name: str(wsl) if name == "bash" else None):
                self.assertEqual(self.resolve(), str(native))

    def test_windows_does_not_use_wsl_without_native_bash(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            for alias in ("System32", "SysWOW64", "WindowsApps"):
                with self.subTest(alias=alias):
                    wsl = root / alias / "bash.exe"
                    with mock.patch.object(sys, "platform", "win32"), mock.patch.dict(os.environ, PATH=str(wsl.parent)), \
                            mock.patch("shutil.which", side_effect=lambda name: str(wsl) if name == "bash" else None):
                        self.assertIsNone(self.resolve())


class ExplicitPackageTests(unittest.TestCase):
    def test_missing_manifest_is_reported_before_building(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work).resolve()
            missing = root / "Missing Package"
            empty = root / "Empty Package"
            directory = root / "Directory Manifest"
            empty.mkdir()
            (directory / "Package.swift").mkdir(parents=True)
            for package in (missing, empty, directory):
                with self.subTest(package=package.name):
                    result = subprocess.run([sys.executable, "-B", str(SCRIPT), "--package", str(package)],
                                            cwd=root, capture_output=True, text=True, timeout=20)
                    self.assertEqual(result.returncode, 2)
                    self.assertEqual(result.stderr, f"tgtest: --package requires a directory with a Package.swift file: {package / 'Package.swift'}\n")


class ParallelReportTests(unittest.TestCase):
    panel = ("ExampleTests.PanelTests", "testOpen", "ok")
    other = ("ExampleTests.OtherTests", "testOther", "ok")
    listing = ["ExampleTests.PanelTests/testOpen", "ExampleTests.OtherTests/testOther"]

    def run_tool(self, reports, *, names=("PanelTests", "OtherTests"), listing=None, serial=False, status=0, retry=None, bridge_status=0, lines=(), retry_lines=()):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            fixture = root / "swift.py"
            fixture.write_text(SWIFT, encoding="utf-8")
            driver = root / "driver.py"
            driver.write_text(DRIVER, encoding="utf-8")
            data = root / "fixture.json"
            data.write_text(json.dumps({"listing": self.listing if listing is None else listing, "reports": reports,
                                        "status": status, "retry": retry, "bridge_status": bridge_status,
                                        "lines": lines, "retry_lines": retry_lines}), encoding="utf-8")
            commands = root / "commands.jsonl"
            commands.touch()
            package = root / "Example"
            (package / "Tests/ExampleTests").mkdir(parents=True)
            (package / "Package.swift").write_text('// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: "Example")\n', encoding="utf-8")
            scratch = root / "scratch"
            scratch.mkdir()
            env = dict(os.environ, TGTEST_FIXTURE=str(data), TGTEST_COMMANDS=str(commands),
                       TMPDIR=str(scratch), TEMP=str(scratch), TMP=str(scratch))
            args = [sys.executable, "-B", str(driver), str(fixture), str(SCRIPT),
                    "--package", str(package), "--workers", "2", *names]
            if serial:
                args.append("--serial")
            result = subprocess.run(args, env=env, capture_output=True, text=True, timeout=20)
            calls = [json.loads(line) for line in commands.read_text(encoding="utf-8").splitlines()]
            self.assertEqual(calls[:1], [["build-rust-bridge"]], "Swift must not build or list tests before the bridge")
            self.assertNotIn(["build-rust-bridge"], calls[1:], "a test run or retry must not rebuild the bridge")
            return result, calls[1:]

    def test_failed_bridge_stops_before_swift(self):
        result, calls = self.run_tool({}, bridge_status=1)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(calls, [])

    def assert_rejected(self, reports, message):
        result, commands = self.run_tool(reports)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn(message, result.stdout)
        self.assertNotIn("All tests passed", result.stdout)
        self.assertEqual(len(commands), 2)

    def test_no_report_or_empty_report_is_not_success(self):
        for reports in ({}, {"main": []}):
            with self.subTest(reports=reports):
                self.assert_rejected(reports, "no reported tests for PanelTests, OtherTests")

    def test_missing_requested_suite_is_not_success(self):
        self.assert_rejected({"main": [self.panel]}, "no reported tests for OtherTests")

    def test_a_partial_report_cannot_cover_all_selected_xctest_methods(self):
        listing = [*self.listing, "ExampleTests.PanelTests/testClose"]
        result, calls = self.run_tool({"main": [self.panel, self.other]}, listing=listing)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("no reported XCTest results for ExampleTests.PanelTests/testClose", result.stdout)
        self.assertNotIn("All tests passed", result.stdout)
        self.assertEqual(len(calls), 2)

    def test_xctest_completeness_accepts_explicit_skips_and_ignores_unselected_methods(self):
        listing = [*self.listing, "ExampleTests.PanelTests/testClose", "ExampleTests.UnrelatedTests/testMissing"]
        result, _ = self.run_tool({"main": [self.panel, self.other, ("ExampleTests.PanelTests", "testClose", "skipped")]},
                                  listing=listing)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("3 tests (2 executed, 1 skipped)", result.stdout)

    def test_custom_target_uses_the_listed_module_in_an_explicit_package(self):
        listing = ["LayoutTests.SizingTests/testWidth", "OtherTests.LayoutTests/testHeight"]
        result, calls = self.run_tool({"main": [("LayoutTests.SizingTests", "testWidth", "ok")]},
                                      names=("LayoutTests",), listing=listing)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(calls[-1][calls[-1].index("--filter") + 1], r"^LayoutTests\.")

    def test_unrelated_or_wrong_method_cannot_cover_discovered_suite(self):
        for record in (("UnlistedTests.OtherTests", "testOther", "ok"),
                       ("ExampleTests.OtherTests", "testUnlisted", "ok"),
                       ("ExampleTests.OtherTests", "", "ok"), ("", "testOther", "ok")):
            with self.subTest(record=record):
                self.assert_rejected({"main": [self.panel, record]}, "no reported tests for OtherTests")

    def test_single_xctest_report_covers_both(self):
        result, commands = self.run_tool({"main": [self.panel, self.other]})
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("2 tests", result.stdout)
        self.assertEqual(len(commands), 2)

    def test_swift_testing_nested_classname_and_source_suffix(self):
        listing = ["ExampleTests.Outer/Inner/check()/ExampleTests/Panel.swift:12:3"]
        for backend in ("main", "swift"):
            with self.subTest(backend=backend):
                result, _ = self.run_tool({backend: [("ExampleTests.Outer.Inner", "check()", "ok")]},
                                          names=("Outer",), listing=listing)
                self.assertEqual(result.returncode, 0, result.stdout)

    def test_swift_testing_root_function_matches_target(self):
        result, _ = self.run_tool({"swift": [("ExampleTests", "check()", "ok")]},
                                  names=("ExampleTests",),
                                  listing=["ExampleTests.check()/ExampleTests/Panel.swift:12:3"])
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_selected_module_requires_swift_testing_results_alongside_xctest(self):
        listing = [self.listing[0], "ExampleTests.check()", "ExampleTests.Outer/Inner/check(_:)"]
        result, calls = self.run_tool({"main": [self.panel]}, names=("ExampleTests",), listing=listing)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("no reported Swift Testing results for ExampleTests.Outer/Inner/check(_:), ExampleTests.check()", result.stdout)
        self.assertNotIn("All tests passed", result.stdout)
        self.assertEqual(len(calls), 2)

    def test_selected_swift_testing_suite_requires_each_distinct_function(self):
        listing = ["ExampleTests.Outer/Inner/check(_:)", "ExampleTests.Outer/Inner/check(value:)/ExampleTests/T.swift:2:1",
                   "ExampleTests.Outer/Inner/plain()", "ExampleTests.Outer/other()"]
        check = ("ExampleTests.Outer.Inner", "check(_:)", "ok")
        for missing, present in (("plain()", "check(value:)"), ("check(value:)", "plain()")):
            with self.subTest(missing=missing):
                result, _ = self.run_tool({"swift": [check, check, (check[0], present, "ok")]},
                                          names=("Inner",), listing=listing)
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn("no reported Swift Testing results for ExampleTests.Outer/Inner/" + missing, result.stdout)
                self.assertNotIn("other()", result.stdout)
        result, _ = self.run_tool({"swift": [check, (check[0], "plain()", "skipped"), (check[0], "check(value:)", "ok")]},
                                  names=("Inner",), listing=listing)
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_swift_testing_overloads_share_the_name_visible_in_xunit(self):
        listing = ["ExampleTests.Outer/check(_:)/T.swift:2:1", "ExampleTests.Outer/check(_:)/T.swift:3:1"]
        check = ("ExampleTests.Outer", "check(_:)", "ok")
        for records in ([check], [check, check]):
            with self.subTest(records=records):
                result, _ = self.run_tool({"swift": records}, names=("Outer",), listing=listing)
                self.assertEqual(result.returncode, 0, result.stdout)

    def test_swift_testing_class_filter_distinguishes_matching_suites_in_different_modules(self):
        listing = ["ExampleTests.Outer/`two words`()", "MoreTests.Outer/`two words`()"]
        first = ("ExampleTests.Outer", "`two words`()", "ok")
        skipped = ("MoreTests.Outer", "`two words`()", "skipped")
        result, _ = self.run_tool({"swift": [first]}, names=("Outer",), listing=listing)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("no reported Swift Testing results for MoreTests.Outer/`two words`()", result.stdout)
        result, _ = self.run_tool({"swift": [first, skipped]}, names=("Outer",), listing=listing)
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_nested_swift_testing_report_cannot_cover_unlisted_suite(self):
        result, _ = self.run_tool({"swift": [("ExampleTests.Outer.Inner", "wrong()", "ok")]},
                                  names=("Outer",), listing=["ExampleTests.Outer/Inner/check()"])
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("no reported tests for Outer", result.stdout)

    def test_mixed_reports_distinguish_skipped_suite(self):
        result, _ = self.run_tool({"main": [self.panel],
                                   "swift": [("ExampleTests.OtherTests", "testOther", "skipped")]})
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("2 tests (1 executed, 1 skipped)", result.stdout)
        self.assertIn("only skipped records for OtherTests", result.stdout)

    def test_all_requested_records_skipped_is_not_execution(self):
        result, _ = self.run_tool({"main": [(c, n, "skipped") for c, n, _ in (self.panel, self.other)]})
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("2 tests (0 executed, 2 skipped)", result.stdout)
        self.assertIn("no requested tests executed", result.stdout)
        self.assertNotIn("All tests passed", result.stdout)

    def test_unrelated_executed_case_does_not_make_skipped_selection_green(self):
        result, _ = self.run_tool({"main": [("ExampleTests.PanelTests", "testOpen", "skipped"),
                                           ("UnlistedTests.Other", "testA", "ok")]}, names=("PanelTests",))
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("no requested tests executed", result.stdout)

    def test_complete_report_retains_timing_sensitive_retry(self):
        result, commands = self.run_tool({"main": [("ExampleTests.PanelTests", "testOpen", "failure"), self.other]},
                                         status=1, retry={"main": [self.panel]})
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("timing-sensitive ExampleTests.PanelTests/testOpen", result.stdout)
        self.assertEqual(len(commands), 3)

    def test_native_runtime_skips_do_not_cover_a_requested_class(self):
        for name in ("PanelTests.testOpen", "ExampleTests.PanelTests.testOpen", "-[ExampleTests.PanelTests testOpen]"):
            with self.subTest(name=name):
                result, _ = self.run_tool({"main": [self.panel]}, names=("PanelTests",),
                                          lines=[f"Test Case '{name}' skipped (0.001 seconds)."])
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn("1 tests (0 executed, 1 skipped)", result.stdout)
                self.assertIn("no requested tests executed", result.stdout)

    def test_runtime_skip_counts_once_and_only_for_its_xctest_case(self):
        other = ("ExampleTests.OtherTests", "testOpen", "ok")
        skip = "Test Case 'PanelTests.testOpen' skipped (0.001 seconds)"
        noise = ["not a receipt: " + skip, "Test Case 'OtherTests.testOpen' skipped by a fixture",
                 "Test Case 'OtherTests.testOpen' skipped (1..5 seconds).",
                 "Test Case 'OtherModule.OtherTests.testOpen' skipped (0.001 seconds)"]
        for state in ("ok", "skipped"):
            with self.subTest(state=state):
                result, _ = self.run_tool({"main": [(*self.panel[:2], state), other], "swift": [self.panel]},
                                          listing=[self.listing[0], "ExampleTests.OtherTests/testOpen"], lines=[*noise, skip, skip])
                self.assertEqual(result.returncode, 0, result.stdout)
                self.assertIn("3 tests (2 executed, 1 skipped)", result.stdout)
                self.assertNotIn("only skipped records", result.stdout)

    def test_qualified_runtime_skip_disambiguates_identical_class_and_method_names(self):
        reports = {"main": [self.panel, ("More.PanelTests", "testOpen", "ok")]}
        listing = [self.listing[0], "More.PanelTests/testOpen"]
        for suite, code, message in [("ExampleTests.PanelTests", 0, "1 executed, 1 skipped"),
                                     ("PanelTests", 1, "ambiguous runtime XCTest skip")]:
            with self.subTest(suite=suite):
                result, _ = self.run_tool(reports, names=("PanelTests",), listing=listing,
                                          lines=[f"Test Case '{suite}.testOpen' skipped (0.001 seconds)"])
                self.assertEqual(result.returncode, code, result.stdout)
                self.assertIn(message, result.stdout)

    def test_colliding_bare_xctest_outcomes_follow_parallel_report_order(self):
        other = ("More.PanelTests", "testOpen", "ok")
        skip = "Test Case 'PanelTests.testOpen' skipped (0.001 seconds)"
        passed = "Test Case 'PanelTests.testOpen' passed (0.001 seconds)"
        listing = [self.listing[0], "More.PanelTests/testOpen"]
        for rows, events, count, skipped_target in (
                ([self.panel, other], [skip, passed], "1 executed, 1 skipped", True),
                ([other, self.panel], [skip, passed], "1 executed, 1 skipped", False),
                ([self.panel, other], [skip, skip], "0 executed, 2 skipped", True)):
            for names in ((), ("ExampleTests", "PanelTests")):
                with self.subTest(rows=rows, events=events, names=names):
                    result, _ = self.run_tool({"main": rows}, names=names, listing=listing, lines=events)
                    self.assertEqual(result.returncode, int(bool(names) and events == [skip, skip]), result.stdout)
                    self.assertIn(count, result.stdout)
                    self.assertEqual("only skipped records for ExampleTests" in result.stdout, bool(names) and skipped_target)

    def test_incomplete_collision_does_not_invent_a_whole_package_skip_count(self):
        result, _ = self.run_tool({"main": [self.panel, ("More.PanelTests", "testOpen", "ok")]}, names=(),
                                  lines=["Test Case 'PanelTests.testOpen' skipped (0.001 seconds)"])
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("ambiguous runtime XCTest skip; exact counts unavailable", result.stdout)

    def test_whole_package_accepts_runtime_skips_without_counting_them_as_executed(self):
        result, _ = self.run_tool({"main": [self.panel]}, names=(), lines=["Test Case 'PanelTests.testOpen' skipped (0.001 seconds)"])
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("0 executed, 1 skipped", result.stdout)

    def test_runtime_skip_cannot_turn_a_failed_xctest_into_a_successful_retry(self):
        skip = "Test Case 'PanelTests.testOpen' skipped (0.001 seconds)"
        result, commands = self.run_tool({"main": [(*self.panel[:2], "error")]}, names=("PanelTests",),
                                         status=1, retry={"main": [self.panel]}, lines=[skip], retry_lines=[skip])
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertEqual(len(commands), 3)
        self.assertIn("FAILED ExampleTests.PanelTests/testOpen (did not pass alone)", result.stdout)
        self.assertNotIn("timing-sensitive", result.stdout)

    def test_whole_package_without_reported_cases_is_not_success(self):
        for reports in ({}, {"main": []}, {"swift": []}, {"main": [], "swift": []}):
            with self.subTest(reports=reports):
                result, commands = self.run_tool(reports, names=())
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn("0 tests", result.stdout)
                self.assertIn("no reported test cases", result.stdout)
                self.assertNotIn("All tests passed", result.stdout)
                self.assertEqual(len(commands), 2)

    def test_whole_package_accepts_records_from_either_report(self):
        skipped = ("ExampleTests.OtherTests", "testOther", "skipped")
        for reports, count in (({"main": [self.panel]}, 1),
                               ({"swift": [self.other]}, 1),
                               ({"main": [], "swift": [self.other]}, 1),
                               ({"main": [self.panel], "swift": []}, 1),
                               ({"main": [self.panel], "swift": [skipped]}, 2),
                               ({"swift": [skipped]}, 1)):
            with self.subTest(reports=reports):
                result, commands = self.run_tool(reports, names=())
                self.assertEqual(result.returncode, 0, result.stdout)
                self.assertIn(f"{count} tests", result.stdout)
                self.assertIn("All tests passed", result.stdout)
                if reports.get("swift") == [skipped] and not reports.get("main"):
                    self.assertIn("0 executed, 1 skipped", result.stdout)
                self.assertEqual(len(commands), 2)

    def test_whole_package_nonzero_exit_keeps_its_diagnostic(self):
        result, commands = self.run_tool({}, names=(), status=1)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("swift test exited 1 without a failed test in its report", result.stdout)
        self.assertNotIn("All tests passed", result.stdout)
        self.assertEqual(len(commands), 2)

    def test_whole_package_serial_does_not_require_a_report(self):
        result, commands = self.run_tool({}, names=(), serial=True)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("serial", result.stdout)
        self.assertEqual(len(commands), 2)
        self.assertNotIn("--xunit-output", commands[-1])

    def test_a_passing_retry_cannot_clear_a_crash_after_a_reported_failure(self):
        failed = ("ExampleTests.PanelTests", "testOpen", "failure")
        cases = [(1, ["error: Exited with unexpected signal code 4"], 4)]
        if os.name == "posix":
            cases.append((-15, [], 15))
        for status, lines, signal in cases:
            with self.subTest(status=status):
                result, commands = self.run_tool({"main": [failed]}, names=(), status=status,
                                                 lines=lines, retry={"main": [self.panel]})
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn(f"signal {signal}", result.stdout)
                self.assertNotIn("timing-sensitive", result.stdout)
                self.assertEqual(len(commands), 2)

    def test_whole_package_preserves_timing_sensitive_retry(self):
        result, commands = self.run_tool({"main": [("ExampleTests.PanelTests", "testOpen", "failure")]},
                                         names=(), status=1, retry={"main": [self.panel]})
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("timing-sensitive ExampleTests.PanelTests/testOpen", result.stdout)
        self.assertEqual(len(commands), 3)

    def test_serial_path_does_not_require_parallel_report(self):
        result, commands = self.run_tool({}, serial=True)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("serial", result.stdout)
        self.assertEqual(len(commands), 2)
        self.assertNotIn("--xunit-output", commands[-1])

    def test_serial_rejects_only_confirmed_xctest_skips(self):
        for name in ("PanelTests.testOpen", "-[ExampleTests.PanelTests testOpen]"):
            with self.subTest(name=name):
                skip = f"Test Case '{name}' skipped (0.001 seconds)."
                result, commands = self.run_tool({}, names=("PanelTests",), serial=True, lines=[skip])
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn("no requested tests executed", result.stdout)
                self.assertNotIn("--xunit-output", commands[-1])
                self.assertNotIn("--parallel", commands[-1])
        skip = "Test Case 'PanelTests.testOpen' skipped (0.001 seconds)."
        passed = "Test Case 'PanelTests.testOpen' passed (0.001 seconds)."
        for names, lines in [((), [skip]), (("PanelTests",), [skip, passed]), (("PanelTests", "OtherTests"), [skip])]:
            with self.subTest(names=names):
                result, _ = self.run_tool({}, serial=True, names=names, lines=lines)
                self.assertEqual(result.returncode, 0, result.stdout)

    def test_serial_preserves_a_failure_alongside_a_skip(self):
        lines = ["Test Case 'PanelTests.testOpen' skipped (0.001 seconds)", "Other.swift:1: error: expected 42"]
        result, commands = self.run_tool({}, serial=True, status=1, lines=lines)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("expected 42", result.stdout)
        self.assertNotIn("no requested tests executed", result.stdout)
        self.assertEqual(len(commands), 2)

    def test_serial_keeps_success_for_ambiguous_xctest_names(self):
        listing = ["ExampleTests.PanelTests/testOpen", "OtherTests.PanelTests/testOpen"]
        skip = "Test Case 'PanelTests.testOpen' skipped (0.001 seconds)"
        result, _ = self.run_tool({}, serial=True, names=("PanelTests",), listing=listing, lines=[skip, skip])
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_serial_swift_testing_uses_function_names_for_skipped_tests(self):
        listing = ["ExampleTests.Outer/Inner/check(_:)/ExampleTests/Panel.swift:12:3", "ExampleTests.проверка()"]
        skipped = [("ExampleTests.Outer.Inner", "check(_:)", "skipped"), ("ExampleTests", "проверка()", "skipped")]
        result, commands = self.run_tool({"swift": skipped}, names=("ExampleTests",), listing=listing, serial=True)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("no requested tests executed", result.stdout)
        self.assertIn("--xunit-output", commands[-1])
        self.assertNotIn("--parallel", commands[-1])

    def test_serial_mixed_selection_requires_evidence_for_every_test(self):
        listing = [self.listing[0], "ExampleTests.OtherTests/check()"]
        skip = "Test Case 'PanelTests.testOpen' skipped (0.001 seconds)"
        swift = ("ExampleTests.OtherTests", "check()", "skipped")
        other = ("ExampleTests.OtherTests", "other()", "skipped")
        for lines, records, code in (([skip], [swift], 1), ([], [swift], 0), ([skip], [other], 0),
                                     ([skip], [], 0), ([skip], [(*swift[:2], "ok")], 0)):
            with self.subTest(lines=lines, records=records):
                result, _ = self.run_tool({"swift": records}, listing=listing, serial=True, lines=lines)
                self.assertEqual(result.returncode, code, result.stdout)

    def test_commented_class_is_not_discovered(self):
        tool = runpy.run_path(str(SCRIPT))
        source = "/*\nfinal class Ghost: XCTestCase {}\n*/\nfinal class RealTests: XCTestCase {}"
        self.assertEqual(list(tool["defined_tests"](source, ["Ghost", "RealTests"])), ["RealTests"])

    def test_selector_matches_nested_swift_testing_suite(self):
        tool = runpy.run_path(str(SCRIPT))
        specifier = "M.Outer/Inner/check()/M/F.swift:1:1"
        with mock.patch("os.path.isdir", return_value=False):
            self.assertRegex(specifier, tool["selector"]("/p", "Inner"))

    def test_retry_normalizes_nested_swift_testing_classname(self):
        tool = runpy.run_path(str(SCRIPT))
        specifier = "M.Outer/Inner/check()/M/F.swift:1:1"
        passes_alone = tool["passes_alone"]
        with mock.patch("os.remove"), mock.patch.dict(passes_alone.__globals__, {"run_swift_test": mock.Mock(return_value=(1, 0))}) as g:
            passes_alone("/p", "M.Outer.Inner", "check()", True, "retry")
            self.assertRegex(specifier, g["run_swift_test"].call_args.args[1][2])


if __name__ == "__main__":
    unittest.main()
