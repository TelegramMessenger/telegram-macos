import contextlib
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


if __name__ == "__main__":
    unittest.main()
