import contextlib
import errno
import importlib.machinery
import importlib.util
import io
import json
import ntpath
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

TOOLS = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True

loader = importlib.machinery.SourceFileLoader("lint_platform", str(TOOLS / "lint-platform"))
spec = importlib.util.spec_from_loader("lint_platform", loader)
lint = importlib.util.module_from_spec(spec)
loader.exec_module(lint)

FEATURE = """import Cocoa
import PlatformServices
// NSWorkspace.shared.open(url)
let anchor = url.range(of: "#").map { String($0) }
let label = "NSPasteboard.general"
func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    Platform.current.pasteboard.copy(text)
    NSCursor.arrow.set()
    if NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
    let point = NSEvent.mouseLocation
    _ = NSApp.keyWindow
    _ = NSEvent.ModifierFlags.command
}
"""

PLATFORM = """import AppKit
final class MacWorkspace { func open(_ url: URL) -> Bool { NSWorkspace.shared.open(url) } }
"""

TEST = """import XCTest
final class FeatureTests: XCTestCase { func testCopy() { NSPasteboard.general.clearContents() } }
"""


class LintPlatformTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.root = self.directory.name
        subprocess.run(["git", "init", "-q", self.root], check=True)
        os.makedirs(os.path.join(self.root, "tools"))
        self.write("packages/Feature/Sources/Feature/Feature.swift", FEATURE)
        self.write("packages/PlatformMac/Sources/PlatformMac/MacWorkspace.swift", PLATFORM)
        self.write("packages/Feature/Tests/FeatureTests/FeatureTests.swift", TEST)

    def tearDown(self):
        self.directory.cleanup()

    def write(self, path, text):
        full = os.path.join(self.root, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "w", encoding="utf-8") as handle:
            handle.write(text)

    def run_lint(self, *args):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            code = lint.main(["--root", self.root, *args])
        return code, output.getvalue()

    def test_counts_calls_outside_the_platform_layer_and_skips_comments_strings_and_tests(self):
        found = lint.counts_of(lint.scan(self.root))
        self.assertEqual(found, {"packages/Feature/Sources/Feature/Feature.swift":
                                 {"application": 2, "cursor": 1, "input": 1, "pasteboard": 1}})

    def test_raw_string_ending_in_a_backslash_does_not_expose_service_names(self):
        source = r'let path = #"NSWorkspace\"#' + '\n// NSPasteboard.general\nNSCursor.arrow.set()'
        masked = lint.masked_source(source)
        self.assertNotIn("NSWorkspace", masked)
        self.assertNotIn("NSPasteboard", masked)
        self.assertEqual(masked.splitlines()[2], "NSCursor.arrow.set()")

    def test_a_regex_literal_does_not_hide_a_service_call_after_it(self):
        path = "packages/Feature/Sources/Feature/Regex.swift"
        self.write(path, "let pattern = #/https://example/#; NSWorkspace.shared.open(url)\n")
        self.assertEqual(lint.counts_of(lint.scan(self.root))[path], {"workspace": 1})

    def test_native_hosts_are_scanned_but_window_bindings_and_callback_types_are_allowed(self):
        path = "packages/LoomNative/Sources/LoomNative/Editor.swift"
        self.write(path, """override func readSelection(from board: NSPasteboard) -> Bool {
    return NSPasteboard.general.changeCount != 0
}
override func constrainFrameRect(_ rect: NSRect, to screen: NSScreen?) -> NSRect { NSScreen.main?.frame ?? rect }
func splitResizeCursor(at point: NSPoint) -> NSCursor? { NSCursor.arrow }
var dropTypes: [NSPasteboard.PasteboardType] { [] }
let key = NSApp?.keyWindow
let window = NSApplication.shared.window(withWindowNumber: 1)
""")
        self.assertEqual(lint.counts_of(lint.scan(self.root))[path], {"pasteboard": 1, "screens": 1, "cursor": 1})

    def test_application_notifications_and_monitors_in_window_hosts_fail(self):
        path = "packages/LoomAppKit/Sources/LoomAppKit/Events.swift"
        self.write(path, """let down = NSApp?.currentEvent
let token = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: read)
NSEvent.removeMonitor(token)
NSApplication.shared.postEvent(down, atStart: true)
let name = NSApplication.didBecomeActiveNotification
NSApp?.mainMenu = menu
let process = NSRunningApplication.current
let center = DistributedNotificationCenter.default()
let text = sender.draggingPasteboard.string(forType: .string)
""")
        self.assertEqual(lint.counts_of(lint.scan(self.root))[path], {"input": 4, "application": 2, "workspace": 1, "pasteboard": 1, "distributed-notifications": 1})

    def test_settings_of_packages_stay_out_of_user_defaults_standard(self):
        path = "packages/Feature/Sources/Feature/Store.swift"
        self.write(path, """UserDefaults.standard.set(1, forKey: "mode")
let defaults: UserDefaults = .standard
func open(store: UserDefaults? = .standard) {}
UserDefaults.settings.set(1, forKey: "mode")
let level = window.level == .standard
""")
        for outside in ("Telegram-Mac/app/Store.swift", "TelegramShare/Store.swift", "packages/PlatformServices/Sources/PlatformServices/Store.swift"):
            self.write(outside, "UserDefaults.standard.set(1, forKey: \"mode\")\n")
        found = lint.counts_of(lint.scan(self.root))
        self.assertEqual({name: counts for name, counts in found.items() if "settings" in counts}, {path: {"settings": 3}})

    def test_packages_leave_the_first_call_of_a_run_loop_timer_to_platform_timer(self):
        path = "packages/Feature/Sources/Feature/Clock.swift"
        source = """let first = Timer(timeInterval: 1, repeats: true) { _ in }
let second = Foundation.Timer.init(
    timeInterval: 1, repeats: false, block: tick)
let third = PlatformTimer.runLoop(after: 1, repeats: true) { _ in }
let fourth = Timer(fire: Date(), interval: 1, repeats: true) { _ in }
let fifth = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in }
"""
        for file in (path, "Telegram-Mac/app/Clock.swift", "packages/PlatformMac/Sources/PlatformMac/Clock.swift"):
            self.write(file, source)
        found = lint.counts_of(lint.scan(self.root))
        self.assertEqual({name: counts for name, counts in found.items() if "timers" in counts}, {path: {"timers": 2}})

    def test_growth_fails_and_the_baseline_only_shrinks(self):
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        self.assertEqual(self.run_lint("--ci")[0], 0)
        self.write("packages/Feature/Sources/Feature/Feature.swift", FEATURE + "func beep() { NSSound.beep() }\n")
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 1)
        self.assertIn("sounds 1 use, ceiling 0", output)
        self.run_lint("--update-baseline")
        self.assertEqual(self.run_lint("--ci")[0], 1)
        self.write("packages/Feature/Sources/Feature/Feature.swift", FEATURE.replace("    NSCursor.arrow.set()\n", ""))
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        with open(os.path.join(self.root, lint.BASELINE), encoding="utf-8") as handle:
            data = json.load(handle)
        self.assertEqual(data["services"]["cursor"], 0)
        self.assertEqual(data["total"], 4)

    def test_accept_new_records_a_moved_file_but_not_growth(self):
        self.run_lint("--update-baseline")
        os.rename(os.path.join(self.root, "packages/Feature/Sources/Feature/Feature.swift"),
                  os.path.join(self.root, "packages/Feature/Sources/Feature/Moved.swift"))
        self.assertEqual(self.run_lint("--ci")[0], 1)
        self.assertEqual(self.run_lint("--update-baseline", "--accept-new")[0], 0)
        self.assertEqual(self.run_lint("--ci")[0], 0)
        self.write("packages/Feature/Sources/Feature/Extra.swift", "func beep() { NSSound.beep() }\n")
        code, output = self.run_lint("--update-baseline", "--accept-new")
        self.assertEqual(code, 1)
        self.assertIn("sounds 0 -> 1", output)

    def test_sparse_sources_cannot_lower_platform_limits(self):
        source = "packages/Feature/Sources/Feature/Feature.swift"
        baseline = Path(self.root) / lint.BASELINE
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        original = baseline.read_bytes()
        subprocess.run(["git", "add", source], cwd=self.root, check=True)
        subprocess.run(["git", "update-index", "--skip-worktree", source], cwd=self.root, check=True)
        (Path(self.root) / source).unlink()

        for args in (("--update-baseline",), ("--update-baseline", "--accept-new"), ("--ci",)):
            with self.subTest(args=args):
                code, output = self.run_lint(*args)
                self.assertEqual(code, 1, output)
                self.assertIn("sparse checkout", output)
                self.assertIn(source, output)
                self.assertEqual(baseline.read_bytes(), original)

        self.write(source, FEATURE)
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        self.assertEqual(baseline.read_bytes(), original)

    def test_path_filter_treats_brackets_literally(self):
        selected = "packages/Feature/Sources/Feature/Item[1].swift"
        self.write(selected, FEATURE)
        self.write("packages/Feature/Sources/Feature/Item1.swift", FEATURE)
        self.assertEqual(lint.candidate_files(self.root, [selected]), [selected])

    def test_path_filter_matches_the_full_scan_subset(self):
        spaced = "packages/Feature/Sources/Feature/Has Space.swift"
        untracked = "packages/Feature/Sources/Feature/Untracked.swift"
        deleted = "packages/Feature/Sources/Feature/Deleted.swift"
        platform = "packages/PlatformMac/Sources/PlatformMac/MacWorkspace.swift"
        extra = "packages/Feature/Sources/Feature/Other.swift"
        feature = "packages/Feature/Sources/Feature/Feature.swift"
        self.write(spaced, FEATURE)
        self.write(untracked, "func beep() { NSSound.beep() }\n")
        self.write(deleted, "let cursor = NSCursor.arrow\n")
        self.write(extra, FEATURE)
        subprocess.run(["git", "-C", self.root, "add", "--", spaced, deleted, extra, platform, feature], check=True)
        os.remove(os.path.join(self.root, deleted))
        selected = [spaced, untracked, deleted, platform]
        full = lint.scan(self.root)
        filtered = lint.scan(self.root, selected)
        allowed = set(lint.selected_paths(self.root, selected))
        subset = [use for use in full if use["path"] in allowed]
        self.assertEqual(filtered, subset)
        self.assertEqual(filtered, sorted(filtered, key=lambda use: (use["path"], use["line"], use["service"])))
        self.assertTrue(any(use["path"] == spaced for use in filtered))
        self.assertTrue(any(use["path"] == untracked for use in filtered))
        self.assertFalse(any(use["path"] == deleted for use in filtered))
        self.assertFalse(any(use["path"] == platform for use in filtered))
        self.assertFalse(any(use["path"] == extra for use in filtered))
        self.assertFalse(any(use["path"] == feature for use in filtered))

    @unittest.skipUnless(os.name == "nt", "Windows path casing")
    def test_path_filter_uses_on_disk_casing_for_matches_and_ceilings(self):
        feature = "packages/Feature/Sources/Feature/Feature.swift"
        alias = feature.replace("Feature.swift", "feature.swift")
        if not os.path.isfile(os.path.join(self.root, alias)):
            self.skipTest("case-sensitive checkout")
        subprocess.run(["git", "-C", self.root, "add", "--", feature], check=True)
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        self.write(feature, FEATURE + "func beep() { NSSound.beep() }\n")
        code, output = self.run_lint("--json")
        self.assertEqual(code, 1)
        full = json.loads(output)
        platform = "packages/platformmac/Sources/PlatformMac/MacWorkspace.swift"
        for paths in ([alias], [feature.replace("Feature/", "feature/")], [feature.upper(), alias, platform]):
            with self.subTest(paths=paths):
                result, output = self.run_lint("--json", "--paths", *paths)
                self.assertEqual(result, code)
                selected = json.loads(output)
                for key in ("total", "ceiling", "new", "fixed"):
                    self.assertEqual(selected[key], full[key])

    def test_path_filter_skips_other_windows_drives(self):
        feature = "packages/Feature/Sources/Feature/Feature.swift"
        paths = [r"Z:\Outside.swift", feature, r"\\server\share\Other.swift"]
        with patch.object(lint, "os", path=ntpath, sep=ntpath.sep):
            selected = lint.selected_paths(r"C:\repo", paths)
        self.assertEqual(selected, [feature])
        self.assertEqual(lint.scan(self.root, selected), lint.scan(self.root))

    def test_path_filter_matches_windows_extended_drive_and_unc_paths(self):
        feature = "packages/Feature/Sources/Feature/Feature.swift"
        fake_os = SimpleNamespace(name="nt", path=ntpath, sep=ntpath.sep)
        for root in (r"C:\repo", r"\\server\share\repo"):
            absolute = ntpath.join(root, feature.replace("/", "\\"))
            extended_root = "\\\\?\\" + root if root[1:2] == ":" else "\\\\?\\UNC\\" + root[2:]
            extended = ntpath.join(extended_root, feature.replace("/", "\\"))
            with self.subTest(root=root), patch.object(lint, "os", fake_os):
                self.assertEqual(lint.selected_paths(root, [extended]), [feature])
                self.assertEqual(lint.selected_paths(extended_root, [absolute]), [feature])
                self.assertEqual(lint.selected_paths(root, [extended, absolute]), [feature])
                self.assertEqual(lint.selected_paths(extended_root, [absolute, extended]), [feature])
                self.assertEqual(lint.selected_paths(root, [r"\\?\Z:\Outside.swift", r"\\?\UNC\other\share\Outside.swift"]), [])

    @unittest.skipUnless(os.name == "nt", "Windows extended paths")
    def test_extended_windows_paths_preserve_findings_and_baseline(self):
        feature = "packages/Feature/Sources/Feature/Feature.swift"
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        self.write(feature, FEATURE + "NSSound.beep()\n")
        code, output = self.run_lint("--json")
        full = json.loads(output)
        self.assertEqual(code, 1)
        absolute = os.path.normpath(os.path.join(self.root, feature))
        extended = "\\\\?\\" + absolute
        self.assertTrue(os.path.isfile(extended))
        for root, path in ((self.root, extended), ("\\\\?\\" + self.root, absolute)):
            with self.subTest(root=root, path=path):
                result, output = self.run_lint("--root", root, "--json", "--paths", path)
                self.assertEqual(result, code)
                selected = json.loads(output)
                for key in ("total", "ceiling", "new", "fixed"):
                    self.assertEqual(selected[key], full[key])

    def test_path_filter_counts_only_selected_baseline_entries(self):
        deleted = "packages/Feature/Sources/Feature/Deleted.swift"
        added = "packages/Feature/Sources/Feature/Added.swift"
        self.write(deleted, "let cursor = NSCursor.arrow\n")
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        os.remove(os.path.join(self.root, deleted))
        self.write(added, "let cursor = NSCursor.arrow\n")
        code, output = self.run_lint("--json", "--paths", added, deleted, os.path.join(self.root, deleted))
        result = json.loads(output)
        self.assertEqual(code, 1)
        self.assertEqual(result["ceiling"], 1)
        self.assertEqual(result["fixed"], 1)
        self.assertEqual([entry["path"] for entry in result["new"]], [added])

    def test_path_filter_does_not_descend_into_a_replaced_file(self):
        path = "packages/Feature/Sources/Feature/Feature.swift"
        nested = path + "/Nested.swift"
        subprocess.run(["git", "-C", self.root, "add", "--", path], check=True)
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        os.remove(os.path.join(self.root, path))
        self.write(nested, FEATURE)
        self.assertEqual(lint.candidate_files(self.root), [nested])
        self.assertEqual(lint.candidate_files(self.root, [path]), [])
        self.assertEqual(lint.candidate_files(self.root, [path, nested]), [nested])
        code, output = self.run_lint("--json", "--paths", path)
        self.assertEqual(code, 0)
        self.assertEqual(json.loads(output)["fixed"], 5)

    def test_repo_path_uses_on_disk_casing_when_windows_root_expands(self):
        short_root = r"C:\Users\73B5~1\repo"
        real_root = r"C:\Users\Example\repo"
        expected = "packages/Feature/Sources/Feature/Feature.swift"
        alias = short_root + r"\packages\feature\Sources\feature\feature.swift"

        def fake_realpath(path):
            if path == short_root:
                return real_root
            if path == alias:
                return real_root + r"\packages\Feature\Sources\Feature\Feature.swift"
            return path

        fake_os = SimpleNamespace(name="nt", path=ntpath, sep=ntpath.sep)
        with patch.object(lint, "os", fake_os), patch.object(ntpath, "realpath", side_effect=fake_realpath):
            self.assertEqual(lint.repo_path(short_root, alias), expected)

    def test_path_filter_reads_only_the_selected_file(self):
        first = "packages/Feature/Sources/Feature/Feature.swift"
        second = "packages/Feature/Sources/Feature/Other.swift"
        self.write(second, FEATURE)

        def scanned_reads(paths=None):
            reads = []
            real_open = open

            def tracking_open(file, *args, **kwargs):
                name = os.fspath(file)
                if str(name).endswith(".swift"):
                    reads.append(os.path.relpath(name, self.root).replace(os.sep, "/"))
                return real_open(file, *args, **kwargs)

            with patch("builtins.open", tracking_open):
                lint.scan(self.root, paths)
            return reads

        full = scanned_reads()
        selected = scanned_reads([first])
        self.assertEqual(sorted(full), [first, second])
        self.assertEqual(sorted(path for path in full if path != first), [second])
        self.assertEqual(selected, [first])
        self.assertEqual([path for path in selected if path != first], [])

    def test_oversized_path_filter_matches_full_scan_subset(self):
        first = "packages/Feature/Sources/Feature/Feature.swift"
        last = "packages/Feature/Sources/Feature/Has Space.swift"
        missing = "packages/Feature/Sources/Feature/Deleted.swift"
        self.write(last, "let point = NSEvent.mouseLocation\n")
        self.write("packages/Feature/Sources/Feature/Other.swift", FEATURE)
        selected = [last, missing, first]
        expected = [use for use in lint.scan(self.root) if use["path"] in selected]
        run = subprocess.run
        windows_error = OSError(errno.ENOENT, "Command line too long")
        windows_error.winerror = 206
        for error in (windows_error, OSError(errno.E2BIG, "Argument list too long")):
            def limited_run(command, failure=error, **kwargs):
                if len(command[command.index("--") + 1:]) > 1:
                    raise failure
                return run(command, **kwargs)

            with self.subTest(error=error), patch("subprocess.run", limited_run):
                with patch("builtins.open", wraps=open) as reads:
                    self.assertEqual(lint.scan(self.root, selected), expected)
                self.assertCountEqual([call.args[0] for call in reads.call_args_list],
                                      [os.path.join(self.root, path) for path in (first, last)])

    def test_path_filter_does_not_retry_unrelated_or_unsplittable_errors(self):
        paths = ["packages/Feature/One.swift", "packages/Feature/Two.swift"]
        for selection, code in ((paths, errno.ENOENT), (paths[:1], errno.E2BIG), (None, errno.E2BIG)):
            error = OSError(code, "Cannot run git")
            with self.subTest(selection=selection), patch("subprocess.run", side_effect=error) as run:
                with self.assertRaises(OSError) as raised:
                    lint.scan(self.root, selection)
                self.assertIs(raised.exception, error)
                run.assert_called_once()

    def test_redirected_diagnostics_preserve_the_lint_result(self):
        path = "packages/Feature/Буфер.swift"
        source = 'let label = "📋"; NSPasteboard.general.clearContents()\n'
        self.write(path, source)
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)

        def run(*args):
            return subprocess.run([sys.executable, "-B", str(TOOLS / "lint-platform"), "--root", self.root, *args],
                                  env={**os.environ, "PYTHONIOENCODING": "cp1251:strict"},
                                  capture_output=True, encoding="cp1251")

        result = run("--paths", path, "--all")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f'{path}:1: [pasteboard] let label = "\\U0001f4cb"', result.stdout)
        self.assertIn("platform ok", result.stdout)

        self.write(path, source * 2)
        result = run("--ci")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stderr, "")
        self.assertIn(f"{path}:2:", result.stdout)
        self.assertIn(lint.HINT, result.stdout)

    def test_a_baseline_with_a_syntax_error_is_named(self):
        self.write(lint.BASELINE, '{"files": ')
        for args in (("--ci",), ("--update-baseline",)):
            with self.subTest(args=args):
                code, output = self.run_lint(*args)
                self.assertEqual(code, 1)
                self.assertTrue(output.startswith("error: "), output)
                self.assertIn(lint.BASELINE + " is not valid JSON: ", output)

    def test_path_filter_is_rejected_with_ci_and_baseline_writes(self):
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        path = "packages/Feature/Sources/Feature/Feature.swift"
        code, output = self.run_lint("--paths", path, "--ci")
        self.assertEqual(code, 1)
        self.assertIn("--paths is a local scan", output)
        code, output = self.run_lint("--paths", path, "--update-baseline")
        self.assertEqual(code, 1)
        self.assertIn("--paths is a local scan", output)
        self.assertEqual(self.run_lint("--ci")[0], 0)
        code, output = self.run_lint("--paths", path)
        self.assertEqual(code, 0)
        self.assertIn("platform ok", output)

    def test_capture_permissions_accepts_multiline_member_access(self):
        path = "packages/Feature/Sources/Feature/Capture.swift"
        self.write(path, "AVCaptureDevice\n    .requestAccess(for: .video)\n")
        self.assertEqual(lint.counts_of(lint.scan(self.root))[path], {"capture-permissions": 1})

    def test_multiline_read_selection_signature_is_exempt(self):
        path = "packages/LoomNative/Sources/LoomNative/Paste.swift"
        self.write(path, (
            "override func readSelection(\n"
            "    from p: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool { true }\n"
        ))
        self.assertNotIn(path, lint.counts_of(lint.scan(self.root)))


if __name__ == "__main__":
    unittest.main()
