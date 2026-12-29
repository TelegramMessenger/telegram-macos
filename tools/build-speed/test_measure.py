import io
import json
import os
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import measure

sys.path.insert(0, os.path.join(measure.REPO, "packages", "TelegramHost"))
import unchanged

LOG = """[0/2] Write swift-version.txt
[1/9] Emitting module SettingsUI
[2/9] Compiling SettingsUI Privacy.swift
[3/9] Compiling SettingsUI Sessions.swift
[3/9] Compiling SettingsUI Sessions.swift
[4/9] Compiling AppWiring Links.swift
[5/9] Compiling SettingsUI resource_bundle_accessor.swift
[6/9] Wrapping AST for Telegram for debugging
[9/9] Linking Telegram
"""


def open_in_cp1251(path, mode="r", **kwargs):
    kwargs.setdefault("encoding", "cp1251")
    return open(path, mode, **kwargs)


class MeasureTests(unittest.TestCase):
    def test_every_probe_has_its_place_once(self):
        for module, (path, anchor) in measure.PROBE_SITES.items():
            text = measure.read(path).decode("utf-8").replace("\r\n", "\n")
            self.assertEqual(text.count(anchor), 1, module)
        self.assertTrue(measure.read(measure.LOOM_PROBE))

    def test_swift_edits_preserve_line_endings(self):
        anchor = measure.PROBE_SITES["TelegramTheme"][1]
        source = f"func refresh() {{\n{anchor}\n}}\n"
        edits = {
            "body": source.replace(anchor, anchor + "\n        _ = 0"),
            "public": source + "\npublic let buildSpeedProbeTelegramTheme = 0\n",
            "internal": source + "\nlet buildSpeedProbeTelegramTheme = 0\n",
        }
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "Probe.swift")
            for newline in ("\n", "\r\n"):
                before = source.replace("\n", newline).encode()
                for scenario, expected in edits.items():
                    with self.subTest(newline=newline, scenario=scenario):
                        measure.write(path, before)
                        saved = measure.apply_edit(scenario, "TelegramTheme", (path, anchor))
                        self.assertEqual(measure.read(path), expected.replace("\n", newline).encode())
                        measure.restore(*saved)
                        self.assertEqual(measure.read(path), before)

    def test_an_edit_changes_the_file_and_is_taken_back(self):
        path, _ = measure.PROBE_SITES["SettingsUI"]
        before = measure.read(path)
        for scenario in ("body", "public", "internal"):
            saved = measure.apply_edit(scenario, "SettingsUI", None)
            try:
                self.assertNotEqual(measure.read(path), before)
            finally:
                measure.restore(*saved)
            self.assertEqual(measure.read(path), before)

    def test_undo_leaves_a_new_save_or_a_deletion_alone(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "Probe.swift")
            measure.write(path, b"let x = 1\n")
            saved = measure.apply_edit("public", "Test", (path, ""))
            measure.write(path, b"let x = 2\n")
            with self.assertRaisesRegex(SystemExit, "Probe.swift changed"):
                measure.restore(*saved)
            self.assertEqual(measure.read(path), b"let x = 2\n")
            os.remove(path)
            with self.assertRaisesRegex(SystemExit, "Probe.swift disappeared"):
                measure.restore(*saved)
            self.assertFalse(os.path.exists(path))

    @patch.object(measure, "MAC", True)
    @patch.object(measure.subprocess, "call", return_value=0)
    def test_package_build_resolves_derived_data_before_changing_directory(self, call):
        with open(os.devnull, "w") as log:
            measure.build("dd", log, [], "LoomWidgets")
        command = call.call_args.args[0]
        self.assertEqual(call.call_args.kwargs["cwd"], os.path.join(measure.REPO, "packages", "LoomWidgets"))
        self.assertEqual(command[command.index("-scheme") + 1], "LoomWidgets")
        self.assertEqual(command[command.index("-derivedDataPath") + 1], os.path.abspath("dd"))
        self.assertNotIn("-workspace", command)

    @patch.object(measure.subprocess, "call", return_value=0)
    def test_only_mac_package_builds_drop_the_tool_call_id(self, call):
        settings = {"LOOM_PORTABLE": "1", "SWIFT_DETERMINISTIC_HASHING": "0"}
        parent = dict(settings, CODEX_TOOL_CALL_ID="synthetic")
        with patch.dict(os.environ, parent, clear=True):
            for mac, package in ((True, "LoomWidgets"), (True, None), (False, None)):
                with self.subTest(mac=mac, package=package), patch.object(measure, "MAC", mac):
                    measure.build("dd", io.StringIO(), [], package)
                    self.assertEqual(call.call_args.kwargs.get("env"), settings if package else None)
                    self.assertEqual(dict(os.environ), parent)

    @patch.object(measure, "MAC", True)
    def test_timing_summary_does_not_add_a_link(self):
        with tempfile.TemporaryDirectory() as folder:
            log = os.path.join(folder, "build.log")
            with open(log, "w") as f:
                f.write("Ld /tmp/LoomCore.o normal (in target 'LoomCore')\n")
                f.write("Build Timing Summary\nLd (1 task) | 0.027 seconds\n")
            self.assertEqual(measure.count(log)["relinked"], ["LoomCore.o"])

    def test_timing_summary_mention_does_not_truncate_link_steps(self):
        for newline in ("\n", "\r\n"):
            with self.subTest(newline=newline):
                log = newline.join((
                    "note: Build Timing Summary log follows",
                    "Ld /tmp/B normal (in target 'B')",
                    "  Build Timing Summary  ",
                    "Ld (1 task) | 0.123 seconds",
                ))
                counted = measure.count_xcode(log)
                self.assertEqual(counted["targets_relinked"], 1)
                self.assertEqual(counted["relinked"], ["B"])
                self.assertEqual(counted["timing"], {"Ld": [1, 0.123]})
        no_summary = "note: Build Timing Summary log follows\nLd /tmp/C normal (in target 'C')\n"
        self.assertEqual(measure.count_xcode(no_summary)["relinked"], ["C"])

    def test_swiftpm_counts_source_names_with_spaces(self):
        log = (
            "[1/4] Compiling ChatUI Chat Row.swift\n"
            "[2/4] Compiling ChatUI Chat Row.swift\n"
            "[3/4] Compiling ChatUI Plain.swift\n"
            "[4/4] Emitting module ChatUI\n"
        )
        counted = measure.count_swiftpm(log)
        self.assertEqual(counted["swift_files"], 2)
        self.assertEqual(counted["modules_rebuilt"], 1)
        self.assertEqual(counted["compiled_per_target"], {"ChatUI": 2})

    def test_xcode_paths_with_spaces(self):
        log = r"""SwiftCompile normal arm64 Compiling\ One.swift /My\ App/One.swift (in target 'ChatUI')
SwiftCompile normal arm64 /My\ App/One.swift (in target 'ChatUI')
SwiftCompile normal arm64 /Other/Two.swift (in target 'SettingsUI')
Ld /Derived\ Data/My\ App normal (in target 'My App')
"""
        counted = measure.count_xcode(log)
        self.assertEqual(counted["swift_files"], 2)
        self.assertEqual(counted["compiled_per_target"], {"ChatUI": 1, "SettingsUI": 1})
        self.assertEqual(counted["relinked"], ["My App"])

    def test_xcode_counts_each_source_once_per_target_across_architectures(self):
        log = r"""SwiftCompile normal arm64 /My\ App/Shared.swift (in target 'ChatUI')
SwiftCompile normal arm64 /My\ App/Shared.swift (in target 'ChatUI')
SwiftCompile normal x86_64 /My\ App/Shared.swift (in target 'ChatUI')
SwiftCompile normal arm64 /My\ App/Chat.swift (in target 'ChatUI')
SwiftCompile normal arm64 /My\ App/Shared.swift (in target 'SettingsUI')
"""
        counted = measure.count_xcode(log)
        self.assertEqual(counted["swift_files"], 2)
        self.assertEqual(counted["compiled_per_target"], {"ChatUI": 2, "SettingsUI": 1})

    def test_the_steps_of_swiftpm_are_counted(self):
        counted = measure.count_swiftpm(LOG)
        self.assertEqual((counted["swift_files"], counted["modules_rebuilt"], counted["relinked"]), (4, 1, ["Telegram"]))
        self.assertEqual(counted["compiled_per_target"], {"SettingsUI": 3, "AppWiring": 1})

    def test_ninja_steps_do_not_hide_swiftpm_targets(self) -> None:
        ninja = (
            "[2/101] Compiling C object src/libdav1d_bitdepth_8.a.p/ipred_prepare_tmpl.c.o\n"
            "[1514/1519] Linking CXX executable probe\n"
        )
        swiftpm = "[5852\u2009/\u20096010] SettingsUI\n[6051\u2009/\u20096051] Telegram-product\n"
        self.assertEqual(measure.count_swiftpm(ninja), measure.count_swiftpm(""))
        self.assertEqual(
            measure.count_swiftpm(ninja + swiftpm), measure.count_swiftpm(swiftpm)
        )

    def test_swiftpm_progress_does_not_identify_build_steps(self) -> None:
        log = (
            "[4784\u2009/\u20095753] ChatUI_ChatUI\n"
            "[6010\u2009/\u20096043] ChatUI\n"
            "[6011\u2009/\u20096044] ChatUI\n"
            "[6048\u2009/\u20096051] Telegram-product\n"
            "[6051\u2009/\u20096051] Telegram-product\n"
            "Build complete! (1,669.79 secs)\n"
        )
        counted = measure.count_swiftpm(log)
        self.assertIsNone(counted["swift_files"])
        self.assertIsNone(counted["modules_rebuilt"])
        self.assertIsNone(counted["targets_relinked"])
        self.assertEqual(counted["relinked"], [])
        self.assertEqual(counted["progress_target_count"], 1)
        self.assertEqual(counted["progress_products"], ["Telegram"])

    def test_swiftpm_product_progress_keeps_first_seen_order_without_implying_links(self) -> None:
        log = (
            "[4637\u2009/\u20095751] loom-plans-product\n"
            "[4644\u2009/\u20095753] loom-screens-product\n"
            "[4647\u2009/\u20095753] loom-plans-product\n"
            "[4648\u2009/\u20095753] loom-screens-product\n"
            "[5424\u2009/\u20095907] MessageTypes-product\n"
            "[5680\u2009/\u20095965] MessageTypes-product\n"
        )
        counted = measure.count_swiftpm(log)
        self.assertIsNone(counted["modules_rebuilt"])
        self.assertIsNone(counted["targets_relinked"])
        self.assertEqual(counted["relinked"], [])
        self.assertEqual(counted["progress_target_count"], 0)
        self.assertEqual(counted["progress_products"], ["loom-plans", "loom-screens", "MessageTypes"])

    @patch.object(measure, "MAC", False)
    def test_utf8_log_is_counted_in_a_non_utf8_locale(self):
        log_text = "[1\u2009/\u20092] SettingsUI\r\n[2\u2009/\u20092] Telegram-product\r\n"
        with tempfile.TemporaryDirectory() as folder:
            log = Path(folder) / "swift.log"
            log.write_bytes(log_text.encode("utf-8"))
            with patch.object(measure, "open", side_effect=open_in_cp1251, create=True):
                counted = measure.count(log)
            self.assertEqual((counted["swift_files"], counted["progress_target_count"], counted["progress_products"]),
                             (None, 1, ["Telegram"]))

    @patch.object(measure, "MAC", False)
    def test_failure_excerpt_preserves_utf8_log_and_handles_locale_stdout(self):
        log_text = "[1\u2009/\u20091] Telegram-product\nerror: \u2603\n"

        def failed_build(folder, output, extra, package, cancellation=None):
            output.buffer.write(log_text.encode("utf-8"))
            return 5, 1.0

        with tempfile.TemporaryDirectory() as folder:
            terminal = io.BytesIO()
            with io.TextIOWrapper(terminal, encoding="cp1251") as stdout:
                with patch.object(measure, "open", side_effect=open_in_cp1251, create=True), \
                        patch.object(measure, "build", side_effect=failed_build), redirect_stdout(stdout):
                    result = measure.run("failure", folder, folder, [], None)
                stdout.flush()
                rendered = terminal.getvalue().decode("cp1251")
            self.assertEqual(Path(result["log"]).read_bytes(), log_text.encode("utf-8"))
            self.assertEqual(result["progress_products"], ["Telegram"])
            self.assertIn(r"error: \u2603", rendered)

    def test_a_build_that_did_nothing_counts_nothing(self):
        counted = measure.count_swiftpm("Build complete! (0.52s)\n")
        self.assertEqual((counted["swift_files"], counted["modules_rebuilt"], counted["relinked"]), (0, 0, []))


class LogHistoryTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.out = self.root / "output logs"
        self.out.mkdir()
        self.script = self.root / "tools/build-speed/measure.py"
        self.script.parent.mkdir(parents=True)
        shutil.copyfile(measure.__file__, self.script)
        driver = self.root / "packages/TelegramHost/build.py"
        driver.parent.mkdir(parents=True)
        driver.write_text("""import os
import sys
from pathlib import Path

target = os.environ["MEASURE_TEST_TARGET"]
statuses = os.environ["MEASURE_TEST_STATUS"].split(",")
status = statuses[0]
probe = Path("Probe.swift")
if probe.exists():
    edited = "_ = 0" in probe.read_text()
    target += "Edited" if edited else "Restored"
    if not edited:
        status = statuses[-1]
if sys.platform == "darwin":
    print(f"Ld /tmp/{target}.o normal (in target '{target}')")
else:
    print(f"[1/1] Linking {target}")
sys.exit(int(status))
""", encoding="utf-8")
        if sys.platform == "darwin":
            wrapper = self.root / "scripts/xcodebuild-debug.sh"
            wrapper.parent.mkdir()
            wrapper.write_text("#!/bin/sh\nexec " + shlex.quote(sys.executable) + " " +
                               shlex.quote(str(driver)) + ' "$@"\n')
            wrapper.chmod(0o755)

    def measure_cli(self, target, *args, status=0, default_output=False):
        folder_arg = "--dd" if sys.platform == "darwin" else "--engine"
        output = [] if default_output else ["--out", str(self.out)]
        process = subprocess.run(
            [sys.executable, "-B", str(self.script), *args, folder_arg, str(self.root), *output], cwd=self.root,
            env=dict(os.environ, MEASURE_TEST_TARGET=target, MEASURE_TEST_STATUS=str(status)),
            capture_output=True, text=True,
        )
        self.assertEqual(process.returncode, 1 if status else 0, process.stdout + process.stderr)
        return process

    def test_custom_probe_cannot_edit_outside_checkout(self):
        with tempfile.TemporaryDirectory() as external:
            outside = Path(external) / "Outside.swift"
            original = b"func probe() {\n}\n"
            outside.write_bytes(original)
            sites = [str(outside), os.path.relpath(outside, self.root)]
            if os.name == "posix":
                link = self.root / "OutsideLink.swift"
                link.symlink_to(outside)
                sites.append(link.name)
            flag = "--dd" if sys.platform == "darwin" else "--engine"
            for site in sites:
                with self.subTest(site=site):
                    result = subprocess.run([sys.executable, "-B", str(self.script), "body", "--site", site,
                                             "func probe() {", flag, str(self.root), "--out", str(self.out)],
                                            cwd=self.root, env=dict(os.environ, MEASURE_TEST_TARGET="Outside", MEASURE_TEST_STATUS="0"),
                                            capture_output=True, text=True)
                    self.assertNotEqual(result.returncode, 0, result.stdout)
                    self.assertIn("--site must", result.stderr)
                    self.assertEqual(outside.read_bytes(), original)
                    self.assertFalse((self.out / "results.jsonl").exists())

    @unittest.skipUnless(os.name == "posix", "symlink fixture")
    def test_custom_probe_undo_uses_original_in_checkout_target(self):
        original = b"func probe() {\n}\n"
        source = self.root / "Original.swift"
        other = self.root / "Other.swift"
        link = self.root / "Probe.swift"
        source.write_bytes(original)
        other.write_bytes(original)
        link.symlink_to(source)
        driver = self.root / "packages/TelegramHost/build.py"
        driver.write_text("""from pathlib import Path
source = Path("Original.swift")
link = Path("Probe.swift")
if "_ = 0" in source.read_text():
    link.unlink()
    link.symlink_to("Other.swift")
print("[1/1] Linking Telegram")
""", encoding="utf-8")
        self.measure_cli("Telegram", "body", "--site", "Probe.swift", "func probe() {")
        self.assertEqual(source.read_bytes(), original)
        self.assertEqual(other.read_bytes(), original)
        self.assertEqual(link.resolve(), other)
        self.assertEqual(len(self.rows()), 2)

    @unittest.skipUnless(os.name == "posix", "symlink fixture")
    def test_restore_refuses_a_replaced_probe_target(self):
        original = b"func probe() {\n}\n"
        probe = self.root / "Probe.swift"
        moved = self.root / "Moved.swift"
        probe.write_bytes(original)
        driver = self.root / "packages/TelegramHost/build.py"
        driver.write_text("""from pathlib import Path
probe = Path("Probe.swift")
probe.rename("Moved.swift")
probe.symlink_to("Moved.swift")
""", encoding="utf-8")
        flag = "--dd" if sys.platform == "darwin" else "--engine"
        result = subprocess.run([sys.executable, "-B", str(self.script), "body", "--site", "Probe.swift",
                                 "func probe() {", flag, str(self.root), "--out", str(self.out)],
                                cwd=self.root, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("now resolves to another file", result.stderr)
        self.assertIn(b"_ = 0", moved.read_bytes())
        self.assertTrue(probe.is_symlink())

    def test_build_folder_is_relative_to_the_caller(self):
        caller = self.script.parent
        folder = "warm folder"
        (caller / folder).mkdir()
        (self.root / folder).mkdir()
        driver = self.root / "packages/TelegramHost/build.py"
        driver.write_text("""import sys
from pathlib import Path
flag = "--engine" if "--engine" in sys.argv else "-derivedDataPath"
print(Path(sys.argv[sys.argv.index(flag) + 1]).resolve())
""", encoding="utf-8")
        flag = "--dd" if sys.platform == "darwin" else "--engine"
        options = [[flag, folder]]
        if flag == "--engine":
            options.append([])
        if os.name == "posix":
            (caller / "link").symlink_to(self.root / folder)
            through_link = Path("link") / ".." / folder
            options.extend([[flag, str(through_link)], [flag, str(caller / through_link)]])
        for args in options:
            with self.subTest(args=args):
                env = dict(os.environ, TELEGRAM_ENGINE=str(self.root) if args else folder)
                subprocess.run([sys.executable, "-B", str(self.script), "noop", *args, "--out", str(self.out)],
                               cwd=caller, env=env, capture_output=True, check=True)
                log = Path(self.rows()[-1]["log"])
                expected = caller / (args[-1] if args else folder)
                self.assertEqual(Path(log.read_text().strip()), expected.resolve())

    def test_default_logs_do_not_change_the_inputs_of_the_next_host_build(self):
        scratch = self.root / "packages/TelegramHost/.build"
        scratch.mkdir()
        before = unchanged.footprint([self.root])
        self.measure_cli("Telegram", "noop", "--runs", "3", default_output=True)
        self.out = self.root if sys.platform == "darwin" else scratch / "measurements"
        if sys.platform != "darwin":
            self.assertEqual(unchanged.footprint([self.root]), before)
        self.assert_history([f"noop edit {i}" for i in range(1, 4)], ["Telegram"] * 3)

    def rows(self):
        return [json.loads(line) for line in (self.out / "results.jsonl").read_text().splitlines()]

    def assert_history(self, labels, targets, statuses=None):
        rows = self.rows()
        self.assertEqual([row["label"] for row in rows], labels)
        self.assertEqual([row["status"] for row in rows], statuses or [0] * len(labels))
        self.assertEqual(len({row["log"] for row in rows}), len(rows))
        for row, target in zip(rows, targets):
            expected = (f"Ld /tmp/{target}.o normal (in target '{target}')\n"
                        if sys.platform == "darwin" else f"[1/1] Linking {target}\n")
            self.assertEqual((self.root / row["log"]).read_text(), expected)
            self.assertEqual(row["relinked"], [target + ".o" if sys.platform == "darwin" else target])

    def test_repeated_runs_keep_original_log(self):
        self.measure_cli("First", "noop")
        first_log = Path(self.rows()[0]["log"])
        self.assertEqual(first_log.name, "log-noop-edit-1.txt")
        first_bytes = first_log.read_bytes()
        self.measure_cli("Second", "noop")
        self.measure_cli("Third", "noop")
        self.assertEqual(first_log.read_bytes(), first_bytes)
        self.assert_history(["noop edit 1"] * 3, ["First", "Second", "Third"])

    def test_colliding_normalized_labels_keep_both_logs(self):
        self.measure_cli("First", "noop", "--label", "two words")
        self.measure_cli("Second", "noop", "--label", "two-words")
        self.assert_history(["noop two words edit 1", "noop two-words edit 1"], ["First", "Second"])

    def test_preexisting_log_is_not_overwritten(self):
        old_log = self.out / "log-noop-edit-1.txt"
        old_log.write_bytes(b"existing raw log\n")
        numbered = self.out / "log-noop-edit-1-2.txt"
        numbered.write_bytes(b"another saved log\n")
        self.measure_cli("New", "noop")
        self.assertEqual(old_log.read_bytes(), b"existing raw log\n")
        self.assertEqual(numbered.read_bytes(), b"another saved log\n")
        self.assert_history(["noop edit 1"], ["New"])

    def test_another_measurement_cannot_edit_during_either_build(self):
        probe = self.root / "Probe.swift"
        original = b"func probe() {\n}\n"
        probe.write_bytes(original)
        driver = self.root / "packages/TelegramHost/build.py"
        driver.write_text("""import os
import subprocess
import sys

if os.environ["MEASURE_TEST_TARGET"] == "outer":
    command = [sys.executable, "-B", "tools/build-speed/measure.py", "body", "--site", "Probe.swift", "func probe() {",
               "--dd", "other", "--engine", "other", "--out", "other"]
    result = subprocess.run(command, env=dict(os.environ, MEASURE_TEST_TARGET="inner"),
                            capture_output=True, text=True, timeout=10)
    print(result.returncode, result.stderr)
""")
        self.measure_cli("outer", "body", "--site", "Probe.swift", "func probe() {")
        self.assertEqual(len(self.rows()), 2)
        for row in self.rows():
            self.assertIn("1 Cannot lock this checkout", Path(row["log"]).read_text())
        self.assertFalse((self.root / "other").exists())
        self.assertEqual(probe.read_bytes(), original)
        self.measure_cli("inner", "noop")

    def test_edit_and_undo_logs_are_retained_when_repeated(self):
        probe = self.root / "Probe.swift"
        original = b"func probe() {\r\n}\r\n"
        probe.write_bytes(original)
        for target in ("First", "Second"):
            self.measure_cli(target, "body", "--site", "Probe.swift", "func probe() {")
            self.assertEqual(probe.read_bytes(), original)
        self.assert_history(["body edit 1", "body undo 1"] * 2,
                            ["FirstEdited", "FirstRestored", "SecondEdited", "SecondRestored"])

    def test_unsuccessful_build_log_is_retained_after_retry(self):
        self.measure_cli("Failed", "noop", status=5)
        self.measure_cli("Retry", "noop")
        self.assert_history(["noop edit 1"] * 2, ["Failed", "Retry"], [5, 0])

    def test_a_failed_edit_or_undo_keeps_all_logs_but_no_median(self):
        probe = self.root / "Probe.swift"
        original = b"func probe() {\n}\n"
        probe.write_bytes(original)
        for status in ("5,0", "0,5"):
            with self.subTest(status=status):
                process = self.measure_cli("Pair", "body", "--site", "Probe.swift", "func probe() {",
                                           "--runs", "3", status=status)
                self.assertEqual(probe.read_bytes(), original)
                self.assertNotIn("median", process.stdout)
                self.assertIn("failed", process.stderr)
        labels = [f"body {step} {i}" for i in range(1, 4) for step in ("edit", "undo")]
        self.assert_history(labels * 2, ["PairEdited", "PairRestored"] * 6, [5, 0] * 3 + [0, 5] * 3)

    def test_runs_must_be_positive(self):
        for count in ("0", "-1"):
            process = subprocess.run([sys.executable, "-B", str(self.script), "noop", "--runs", count,
                                      "--out", str(self.out), "--dd", ".", "--engine", "."],
                                     capture_output=True, text=True)
            self.assertEqual(process.returncode, 2)
            self.assertIn("--runs must be positive", process.stderr)
        self.assertEqual(list(self.out.iterdir()), [])

    def wait_for_marker(self, path, timeout=5):
        deadline = time.monotonic() + timeout
        while not path.exists():
            if time.monotonic() >= deadline:
                self.fail(f"Timed out while waiting for {path.name}")
            time.sleep(0.01)

    def windows_break(self, original, external=None):
        import _winapi

        probe = self.root / "Probe.swift"
        probe.write_bytes(original)
        driver = self.root / "packages/TelegramHost/build.py"
        driver.write_text("""import os
import signal
import subprocess
import sys
import time
from pathlib import Path

signal.signal(signal.SIGBREAK, signal.SIG_IGN)
if "worker" in sys.argv:
    import msvcrt

    with open("Probe.swift", "rb") as probe:
        if not Path("external").exists():
            msvcrt.locking(probe.fileno(), msvcrt.LK_NBLCK, 1)
        Path("pids").write_text(f"{os.getppid()} {os.getpid()}")
        Path("ready").touch()
        deadline = time.monotonic() + 12
        while not Path("release").exists() and time.monotonic() < deadline:
            time.sleep(0.02)
else:
    subprocess.run([sys.executable, __file__, "worker"], timeout=15)
""", encoding="utf-8")
        command = [sys.executable, "-B", str(self.script), "body", "--site", "Probe.swift",
                   "func probe() {", "--engine", str(self.root), "--out", str(self.out)]
        if external is not None:
            (self.root / "external").touch()
        process = subprocess.Popen(command, cwd=self.root, creationflags=subprocess.CREATE_NEW_PROCESS_GROUP,
                                   stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        handles = []
        try:
            self.wait_for_marker(self.root / "ready")
            with probe.open("rb") as source:
                source.seek(1)
                self.assertIn(b"_ = 0", source.read())
            synchronize = 0x100000
            for pid in (self.root / "pids").read_text().split():
                handles.append(_winapi.OpenProcess(synchronize, False, int(pid)))
            self.assertEqual(len(handles), 2)
            if external is not None:
                probe.write_bytes(external)
            process.send_signal(signal.CTRL_BREAK_EVENT)
            stdout, stderr = process.communicate(timeout=6)
            with self.subTest("builder and worker exited"):
                self.assertEqual([_winapi.WaitForSingleObject(h, 0) for h in handles],
                                 [_winapi.WAIT_OBJECT_0] * 2)
        finally:
            if process.poll() is None:
                process.kill()
                process.communicate(timeout=3)
            (self.root / "release").touch()
            for handle in handles:
                _winapi.WaitForSingleObject(handle, 3000)
                _winapi.CloseHandle(handle)
            (self.root / "release").unlink()

        self.assertEqual(probe.read_bytes(), original if external is None else external)
        self.assertFalse((self.out / "results.jsonl").exists())
        if external is None:
            self.assertEqual(process.returncode, 128 + signal.SIGBREAK, stdout + stderr)
        else:
            self.assertEqual(process.returncode, 1, stderr)
            self.assertIn("Skipping undo", stderr)

    @unittest.skipUnless(os.name == "nt", "uses Windows console process groups")
    def test_break_stops_build_tree_and_restores(self):
        for original in (b"func probe() {\r\n}\r\n", b"func probe() {\n}\n"):
            with self.subTest(original=original):
                self.windows_break(original)
            (self.root / "ready").unlink(missing_ok=True)

    @unittest.skipUnless(os.name == "nt", "uses Windows console process groups")
    def test_break_keeps_external_save(self):
        self.windows_break(b"func probe() {\r\n}\r\n", b"// external save\r\n")

    def start_cancellable_measurement(self, ignore_sigterm=False, with_worker=False):
        probe = self.root / "Probe.swift"
        original = b"func probe() {\r\n}\r\n"
        probe.write_bytes(original)
        driver = self.root / "packages/TelegramHost/build.py"
        driver.write_text("""import os
import signal
import subprocess
import sys
import time
from pathlib import Path

def wait_for_release():
    deadline = time.monotonic() + 10
    while not Path("release").exists() and time.monotonic() < deadline:
        time.sleep(0.01)

def stopped(signum, frame):
    Path("stopping").write_text(str(signum))
    if "--test-worker" not in sys.argv:
        wait_for_release()
    Path("observed-at-stop").write_bytes(Path("Probe.swift").read_bytes())
    Path("builder-done").touch()
    sys.exit(128 + signum)

signal.signal(signal.SIGTERM, signal.SIG_IGN if "--ignore-test-term" in sys.argv else stopped)
signal.signal(signal.SIGINT, stopped)
if "--test-worker" in sys.argv:
    subprocess.Popen([sys.executable, "-B", "worker.py"])
Path("builder-ready.tmp").write_text(str(os.getpid()))
Path("builder-ready.tmp").replace("builder-ready")
wait_for_release()
Path("builder-done").touch()
""", encoding="utf-8")
        folder_arg = "--dd" if sys.platform == "darwin" else "--engine"
        command = [sys.executable, "-B", str(self.script), "body", "--site", "Probe.swift", "func probe() {",
                   folder_arg, str(self.root), "--out", str(self.out)]
        if ignore_sigterm:
            command.append("--build-arg=--ignore-test-term")
        if with_worker:
            command.append("--build-arg=--test-worker")
            (self.root / "worker.py").write_text("""import signal
import time
from pathlib import Path

signal.signal(signal.SIGTERM, signal.SIG_IGN)
deadline = time.monotonic() + 10
while not Path("release").exists() and time.monotonic() < deadline:
    with Path("worker-heartbeat").open("ab") as output:
        output.write(b"x")
    if b"_ = 0" not in Path("Probe.swift").read_bytes():
        Path("worker-saw-restored").touch()
    Path("worker-ready").touch()
    time.sleep(0.01)
""", encoding="utf-8")
        process = subprocess.Popen(command, cwd=self.root, start_new_session=True,
                                   stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        self.addCleanup(self.cleanup_cancellable_measurement, process)
        self.wait_for_marker(self.root / "builder-ready")
        self.assertIn(b"_ = 0", probe.read_bytes())
        return process, command, probe, original

    def cleanup_cancellable_measurement(self, process):
        (self.root / "release").touch()
        try:
            process.communicate(timeout=6)
        except subprocess.TimeoutExpired:
            process.kill()
            process.communicate(timeout=3)
        if (self.root / "builder-ready").exists():
            if not (self.root / "builder-done").exists():
                try:
                    os.kill(int((self.root / "builder-ready").read_text()), 0)
                except ProcessLookupError:
                    return
            self.wait_for_marker(self.root / "builder-done")
        if (self.root / "worker-ready").exists():
            time.sleep(0.05)

    def assert_cancelled_build(self, signum, group=False, concurrent=False, external_edit=None):
        process, command, probe, original = self.start_cancellable_measurement()
        edited = probe.read_bytes()
        if external_edit is not None:
            probe.write_bytes(external_edit)
        if group:
            os.killpg(process.pid, signum)
        else:
            process.send_signal(signum)
        self.wait_for_marker(self.root / "stopping")
        self.assertIsNone(process.poll(), "runner must wait for its builder before restoring sources")
        expected = edited if external_edit is None else external_edit
        self.assertEqual(probe.read_bytes(), expected)
        if concurrent:
            process.send_signal(signum)
            second = subprocess.run(command[:-2] + ["--out", str(self.root / "other")],
                                    cwd=self.root, capture_output=True, text=True, timeout=3)
            self.assertEqual(second.returncode, 1, second.stdout + second.stderr)
            self.assertIn("Cannot lock", second.stderr)
            self.assertFalse((self.root / "other").exists())
            self.assertIsNone(process.poll())
            self.assertEqual(probe.read_bytes(), expected)
        (self.root / "release").touch()
        stdout, stderr = process.communicate(timeout=6)
        self.assertEqual((self.root / "stopping").read_text(), str(int(signum)))
        self.assertTrue((self.root / "builder-done").exists())
        self.assertEqual((self.root / "observed-at-stop").read_bytes(), expected)
        self.assertEqual(probe.read_bytes(), original if external_edit is None else external_edit)
        self.assertNotIn("median", stdout)
        self.assertFalse((self.out / "results.jsonl").exists())
        self.assertEqual(len(list(self.out.glob("log-*.txt"))), 1)
        if external_edit is not None:
            self.assertEqual(process.returncode, 1, stdout + stderr)
            self.assertIn("Probe.swift changed during the build", stderr)
        else:
            expected_code = -signal.SIGINT if signum == signal.SIGINT else 128 + signal.SIGTERM
            self.assertEqual(process.returncode, expected_code, stdout + stderr)

    @unittest.skipUnless(os.name == "posix", "uses catchable POSIX signals")
    def test_direct_sigterm_stops_builder_restores_and_holds_lock(self):
        self.assert_cancelled_build(signal.SIGTERM, concurrent=True)

    @unittest.skipUnless(os.name == "posix", "uses catchable POSIX signals")
    def test_group_sigterm_stops_builder_before_restoring(self):
        self.assert_cancelled_build(signal.SIGTERM, group=True)

    @unittest.skipUnless(os.name == "posix", "uses catchable POSIX signals")
    def test_group_sigint_still_stops_builder_before_restoring(self):
        self.assert_cancelled_build(signal.SIGINT, group=True)

    @unittest.skipUnless(os.name == "posix", "uses catchable POSIX signals")
    def test_direct_sigterm_escalates_when_builder_ignores_it(self):
        process, _, probe, original = self.start_cancellable_measurement(ignore_sigterm=True)
        child_pid = int((self.root / "builder-ready").read_text())
        process.send_signal(signal.SIGTERM)
        stdout, stderr = process.communicate(timeout=8)
        self.assertEqual(probe.read_bytes(), original)
        self.assertEqual(process.returncode, 128 + signal.SIGTERM, stdout + stderr)
        with self.assertRaises(ProcessLookupError):
            os.kill(child_pid, 0)
        self.assertFalse((self.root / "builder-done").exists(), "stand-in must be stopped before natural exit")
        self.assertFalse((self.out / "results.jsonl").exists())
        self.assertNotIn("median", stdout)


    @unittest.skipUnless(os.name == "posix", "uses catchable POSIX signals")
    def test_sigterm_stops_same_group_worker_even_if_builder_exits_first(self):
        process, _, probe, original = self.start_cancellable_measurement(with_worker=True)
        self.wait_for_marker(self.root / "worker-ready")
        process.send_signal(signal.SIGTERM)
        stdout, stderr = process.communicate(timeout=6)
        self.assertEqual(probe.read_bytes(), original)
        self.assertEqual(process.returncode, 128 + signal.SIGTERM, stdout + stderr)
        self.assertTrue((self.root / "builder-done").exists())
        heartbeat = self.root / "worker-heartbeat"
        final = heartbeat.read_bytes()
        time.sleep(0.15)
        self.assertEqual(heartbeat.read_bytes(), final, "worker still running after source restoration")
        self.assertFalse((self.root / "worker-saw-restored").exists())
        self.assertFalse((self.out / "results.jsonl").exists())
        self.assertNotIn("median", stdout)

    @unittest.skipUnless(os.name == "posix", "uses catchable POSIX signals")
    def test_sigterm_keeps_external_save(self):
        self.assert_cancelled_build(signal.SIGTERM, external_edit=b"func updated() {}\r\n")

    @unittest.skipUnless(os.name == "posix", "uses catchable POSIX signals")
    def test_sigterm_after_writing_probe_before_restore_token(self):
        probe = self.root / "Probe.swift"
        original = b"func probe() {\r\n}\r\n"
        probe.write_bytes(original)
        wrapper = self.script.parent / "interrupt.py"
        wrapper.write_text("""import os
import signal
import measure

write = measure.write

def interrupt_after_write(path, data):
    write(path, data)
    if path == "Probe.swift" and b"_ = 0" in data:
        os.kill(os.getpid(), signal.SIGTERM)

measure.write = interrupt_after_write
measure.main()
""", encoding="utf-8")
        folder_arg = "--dd" if sys.platform == "darwin" else "--engine"
        process = subprocess.run([sys.executable, "-B", str(wrapper), "body", "--site", "Probe.swift",
                                  "func probe() {", folder_arg, str(self.root), "--out", str(self.out)],
                                 cwd=self.root, capture_output=True, text=True, timeout=5)
        self.assertEqual(probe.read_bytes(), original, process.stdout + process.stderr)
        self.assertEqual(process.returncode, 128 + signal.SIGTERM, process.stdout + process.stderr)
        self.assertEqual(list(self.out.iterdir()), [])

    def test_successful_repetitions_still_print_the_median(self):
        process = self.measure_cli("Done", "noop", "--runs", "2")
        self.assertIn("noop edit: median", process.stdout)


if __name__ == "__main__":
    unittest.main()
