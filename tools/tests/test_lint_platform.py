import contextlib
import errno
import importlib.machinery
import importlib.util
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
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
let text = sender.draggingPasteboard.string(forType: .string)
""")
        self.assertEqual(lint.counts_of(lint.scan(self.root))[path], {"input": 4, "application": 2, "workspace": 1, "pasteboard": 1})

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


if __name__ == "__main__":
    unittest.main()
