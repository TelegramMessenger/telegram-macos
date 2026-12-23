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

loader = importlib.machinery.SourceFileLoader("lint_portable", str(TOOLS / "lint-portable"))
spec = importlib.util.spec_from_loader("lint_portable", loader)
lint = importlib.util.module_from_spec(spec)
loader.exec_module(lint)

FEATURE = "packages/Feature/Sources/Feature/Feature.swift"
SOURCE = """import Foundation
import Cocoa
// import WebKit
let text = "import UIKit"
let page = \"\"\"
import AVKit
\"\"\"
@preconcurrency import QuartzCore
import class AppKit.NSColor
"""


class LintPortableTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.root = self.directory.name
        subprocess.run(["git", "init", "-q", self.root], check=True)
        os.makedirs(os.path.join(self.root, "tools"))
        self.write(FEATURE, SOURCE)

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

    def test_reads_every_import_form_and_skips_comments_and_strings(self):
        self.assertEqual(lint.scan(self.root), {FEATURE: ["AppKit", "Cocoa", "QuartzCore"]})

    def test_sees_an_import_in_the_middle_of_a_line(self):
        self.write(FEATURE, "import Foundation; import AppKit\nimport Colors;@preconcurrency import WebKit // ; import UIKit\n")
        self.assertEqual(lint.scan(self.root), {FEATURE: ["AppKit", "WebKit"]})

    def test_multiline_imports(self):
        self.write(FEATURE, "import\n  AppKit\nimport class\n  Cocoa.NSView\nimport /* a\nb */ CoreText\n")
        self.assertEqual(lint.scan(self.root), {FEATURE: ["AppKit", "Cocoa"]})
        self.assertEqual(lint.scan_drawing(self.root), {FEATURE: {"CoreText": 1}})

    def test_escaped_module_names(self):
        self.write(FEATURE, "import `WebKit`\nimport struct `CoreGraphics`.CGPoint\nimport `AppKitExtras`\n")
        self.assertEqual(lint.scan(self.root), {FEATURE: ["WebKit"]})
        self.assertEqual(lint.scan_drawing(self.root), {FEATURE: {"CoreGraphics": 1}})

    def test_platform_layers_tests_manifests_the_engine_and_the_app_are_exempt(self):
        for path in ("packages/PlatformMac/Sources/PlatformMac/A.swift", "packages/PlatformIOS/Sources/PlatformIOS/A.swift",
                     "packages/LoomAppKit/Sources/LoomAppKit/A.swift", "packages/Loom/Sources/LoomUI/A.swift",
                     "packages/Feature/Tests/FeatureTests/A.swift", "Telegram-Mac/ImageService/main.swift"):
            self.write(path, "import AppKit\n")
        self.assertEqual(list(lint.scan(self.root)), [FEATURE])

    def test_new_files_packages_and_frameworks_fail_and_the_baseline_only_shrinks(self):
        self.assertEqual(self.run_lint("--ci")[0], 1)
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        self.assertEqual(self.run_lint("--ci")[0], 0)
        self.write("packages/Fresh/Sources/Fresh/Fresh.swift", "import UIKit\n")
        self.write(FEATURE, "import Cocoa\nimport IOKit\n")
        self.run_lint("--update-baseline")
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 1)
        self.assertIn("packages/Fresh/Sources/Fresh/Fresh.swift: UIKit", output)
        self.assertIn(FEATURE + ": IOKit", output)
        with open(os.path.join(self.root, lint.BASELINE), encoding="utf-8") as handle:
            self.assertEqual(json.load(handle), {"total": 1, "packages": {"Feature": 1}, "files": {FEATURE: ["Cocoa"]},
                                                 "drawing_total": 0, "drawing": {}, "objc_total": 0, "objc": {},
                                                 "apple_total": 0, "apple": {}})

    def test_accept_new_records_a_renamed_file_but_not_growth(self):
        self.run_lint("--update-baseline")
        moved = "packages/Feature/Sources/Feature/Moved.swift"
        os.rename(os.path.join(self.root, FEATURE), os.path.join(self.root, moved))
        self.assertEqual(self.run_lint("--ci")[0], 1)
        self.assertEqual(self.run_lint("--update-baseline", "--accept-new")[0], 0)
        self.assertEqual(self.run_lint("--ci")[0], 0)
        self.write(FEATURE, SOURCE)
        code, output = self.run_lint("--update-baseline", "--accept-new")
        self.assertEqual(code, 1)
        self.assertIn("Feature 1 -> 2", output)

    def test_drawing_counts_graphics_imports_and_types_but_not_comments_or_images(self):
        self.write(FEATURE, "import Foundation; import CoreGraphics\n// CGContext\nlet a: CGContext, b: CTLine, c: CALayer, d: CGImage, e: CIImage\n")
        self.assertEqual(lint.scan_drawing(self.root), {FEATURE: {"CoreGraphics": 1, "types": 4}})

    def test_drawing_only_shrinks_per_file(self):
        self.write(FEATURE, "import CoreText\nlet a: CTLine\n")
        self.run_lint("--update-baseline")
        self.assertEqual(self.run_lint("--ci")[0], 0)
        self.write(FEATURE, "import CoreText\nlet a: CTLine, b: CTRun\n")
        self.run_lint("--update-baseline")
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 1)
        self.assertIn(FEATURE + ": 2 drawing types, ceiling 1", output)
        self.write(FEATURE, "let a = 1\n")
        self.run_lint("--update-baseline")
        self.write(FEATURE, "import CoreText\n")
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 1)
        self.assertIn(FEATURE + ": CoreText", output)

    def test_apple_types_without_an_import_are_counted_but_not_comments_strings_or_longer_names(self):
        self.write(FEATURE, "// CGImage\nlet a: CGImage? = nil, b: [CGColor] = [], c = \"NSView\", d: CGImageAlphaInfo, e: TextRun, f: Lib.CGColorSpace\n")
        self.write("packages/LoomAppKit/Sources/LoomAppKit/A.swift", "let a: CGImage\n")
        self.assertEqual(lint.scan_apple(self.root), {FEATURE: 3})

    def test_apple_types_only_shrink_per_file(self):
        self.write(FEATURE, "let a: CGImage, b: CGColor\n")
        self.run_lint("--update-baseline")
        self.assertEqual(self.run_lint("--ci")[0], 0)
        self.write(FEATURE, "let a: CGImage, b: CGColor, c: NSView\n")
        self.run_lint("--update-baseline")
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 1)
        self.assertIn(FEATURE + ": 3 Apple types, ceiling 2", output)
        self.write(FEATURE, "let a: CGImage\n")
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        self.assertEqual(lint.load_baseline(self.root)[3], {FEATURE: 1})
        self.write("packages/Fresh/Sources/Fresh/Fresh.swift", "let a: CGImage\n")
        code, output = self.run_lint("--update-baseline", "--accept-new")
        self.assertEqual(code, 1)
        self.assertIn("Fresh 0 -> 1", output)

    def test_objective_c_uses_are_counted_per_package_and_only_go_down(self):
        bridge = "packages/Bridge/Sources/Bridge/Bridge.swift"
        self.write(bridge, "// NSObject\nlet name = \"@objc\"\n@objcMembers final class A: NSObject, NSObjectProtocol {\n    @objc func run() {}\n}\n")
        self.write("packages/Bridge/Tests/BridgeTests/A.swift", "final class B: NSObject {}\n")
        self.write("packages/PlatformMac/Sources/PlatformMac/A.swift", "final class C: NSObject {}\n")
        self.assertEqual(lint.scan_objc(self.root), {"Bridge": 3})
        self.run_lint("--update-baseline")
        self.assertEqual(self.run_lint("--ci")[0], 0)
        self.write(FEATURE, "import Cocoa\nfinal class D: NSObject {}\n")
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 1)
        self.assertIn("packages/Feature: 1, ceiling 0", output)
        self.write(bridge, "final class A: NSObject {}\n")
        for flags in ([], ["--accept-new"]):
            self.run_lint("--update-baseline", *flags)
            self.assertEqual(lint.load_baseline(self.root)[2], {"Bridge": 1})
        self.assertEqual(self.run_lint("--ci")[0], 1)

    def test_a_baseline_without_objective_c_counts_asks_for_an_update(self):
        self.write(lint.BASELINE, json.dumps({"total": 1, "packages": {"Feature": 1}, "files": {FEATURE: ["AppKit", "Cocoa", "QuartzCore"]}}))
        self.assertIn("--update-baseline", self.run_lint("--ci")[1])
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        self.assertEqual(self.run_lint("--ci")[0], 0)

    def test_an_edited_baseline_is_refused(self):
        self.run_lint("--update-baseline")
        path = os.path.join(self.root, lint.BASELINE)
        with open(path, encoding="utf-8") as handle:
            text = handle.read()
        self.write(lint.BASELINE, text.replace('"total": 1', '"total": 2'))
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 1)
        self.assertIn("change it only with --update-baseline", output)


if __name__ == "__main__":
    unittest.main()
