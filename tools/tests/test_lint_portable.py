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
from unittest import mock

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

    def write_allowlist(self, entries):
        self.write(lint.ALLOWLIST, json.dumps({"allow": entries}))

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

    def test_import_boundaries_follow_swift_tokens(self):
        self.write(FEATURE, "import`AppKit`\n@_spi(SPI)import Cocoa\nimport struct`CoreGraphics`.CGPoint\nimport Metal\u0301\nimport WebKit🙂\n")
        self.assertEqual(lint.scan(self.root), {FEATURE: ["AppKit", "Cocoa"]})
        self.assertEqual(lint.scan_drawing(self.root), {FEATURE: {"CoreGraphics": 1}})
        self.write(FEATURE, "import Darwin\nimport`Glibc`\n")
        self.assertEqual(lint.scan(self.root), {})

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
            self.assertEqual(json.load(handle), {"frameworks": sorted(lint.FRAMEWORKS), "total": 1, "packages": {"Feature": 1}, "files": {FEATURE: ["Cocoa"]},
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

    def test_media_gpu_and_device_frameworks_count_and_portable_modules_do_not(self):
        self.write(FEATURE, "import AVFoundation\nimport struct IOSurface.IOSurfaceRef\nimport Metal\nimport XPC\nimport CoreFoundation\nimport ContentDigest\nimport SpeechCore\n")
        self.assertEqual(lint.scan(self.root), {FEATURE: ["AVFoundation", "IOSurface", "Metal", "XPC"]})

    def test_darwin_counts_unless_the_file_names_another_c_library(self):
        self.write(FEATURE, "import Darwin\n// import Glibc\n")
        self.assertEqual(lint.scan(self.root), {FEATURE: ["Darwin"]})
        self.write(FEATURE, "#if canImport(Darwin)\nimport Darwin\n#else\nimport Glibc\n#endif\nimport Metal\n")
        self.assertEqual(lint.scan(self.root), {FEATURE: ["Metal"]})

    def test_accept_new_records_a_newly_counted_framework_once(self):
        media, late = (f"packages/{name}/Sources/{name}/{name}.swift" for name in ("Media", "Late"))
        known = tuple(name for name in lint.FRAMEWORKS if name not in ("AVFoundation", "Metal"))
        with mock.patch.object(lint, "FRAMEWORKS", known), mock.patch.object(lint, "IMPORT", lint.import_pattern(known)):
            self.assertEqual(self.run_lint("--update-baseline")[0], 0)
            self.write(media, "import AVFoundation\n")
            self.write(FEATURE, SOURCE + "import Metal\n")
            self.assertEqual(self.run_lint("--ci")[0], 0)
        self.assertEqual(self.run_lint("--ci")[0], 1)
        self.run_lint("--update-baseline")
        self.assertEqual(lint.load_baseline(self.root)[0], {FEATURE: ["AppKit", "Cocoa", "QuartzCore"]})
        self.write(late, "import AVFoundation\nimport UIKit\n")
        code, output = self.run_lint("--update-baseline", "--accept-new")
        self.assertEqual(code, 1)
        self.assertIn("Late 0 -> 1", output)
        os.remove(os.path.join(self.root, late))
        self.assertEqual(self.run_lint("--update-baseline", "--accept-new")[0], 0)
        self.assertEqual(self.run_lint("--ci")[0], 0)
        self.assertEqual(lint.load_baseline(self.root)[0], {FEATURE: ["AppKit", "Cocoa", "Metal", "QuartzCore"], media: ["AVFoundation"]})
        self.write(late, "import AVFoundation\n")
        for flags in ([], ["--accept-new"]):
            self.run_lint("--update-baseline", *flags)
            self.assertNotIn(late, lint.load_baseline(self.root)[0])
        self.assertEqual(self.run_lint("--ci")[0], 1)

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
        self.write(FEATURE, "// CGImage\nlet a: CGImage? = nil, b: [CGColor] = [], c = \"NSView\", d: CGImageAlphaInfo, e: TextLine, f: Lib.CGColorSpace\n")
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

    def test_sees_accelerate_metal_metal_shaders_and_vision_but_not_longer_names(self):
        self.write(FEATURE, "import Metal\nimport MetalEngine\nimport MetalKit\nimport MetalPerformanceShaders\nimport Accelerate\n"
                            "import AccelerateKit\nimport Vision\nimport VisionKit\n")
        self.assertEqual(lint.scan(self.root), {FEATURE: ["Accelerate", "Metal", "MetalKit", "MetalPerformanceShaders", "Vision", "VisionKit"]})

    def test_allowlist_is_subtracted_before_the_baseline(self):
        self.write(FEATURE, "import Metal\nimport Vision\n")
        self.write_allowlist([{"path": FEATURE, "frameworks": ["Metal"], "reason": "the call renderer uploads camera frames to Metal textures"}])
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        with open(os.path.join(self.root, lint.BASELINE), encoding="utf-8") as handle:
            self.assertEqual(json.load(handle)["files"], {FEATURE: ["Vision"]})
        self.assertEqual(self.run_lint("--ci")[0], 0)
        os.remove(os.path.join(self.root, lint.ALLOWLIST))
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 1)
        self.assertIn(FEATURE + ": Metal", output)

    def test_an_entry_hides_only_the_frameworks_it_names(self):
        self.write(FEATURE, "import Metal\nimport Vision\nimport Cocoa\n")
        self.write_allowlist([{"path": FEATURE, "frameworks": ["Metal"], "reason": "the diamond effect needs Metal textures"}])
        entries = lint.load_allowlist(self.root)
        remaining, allowed = lint.apply_allowlist(lint.scan(self.root), entries)
        self.assertEqual(remaining, {FEATURE: ["Cocoa", "Vision"]})
        self.assertEqual(allowed, [{"path": FEATURE, "framework": "Metal", "reason": "the diamond effect needs Metal textures"}])
        self.assertEqual([entry.hits for entry in entries], [1])

    def test_a_folder_and_a_star_hide_whole_paths(self):
        os.remove(os.path.join(self.root, FEATURE))
        self.write("packages/Feature/Sources/Feature/One.swift", "import Metal\n")
        self.write("packages/Feature/Sources/Feature/Deep/Two.swift", "import Vision\n")
        self.write_allowlist([{"path": "packages/Feature/", "frameworks": ["Metal", "Vision"], "reason": "device-bound helpers of one package"}])
        self.assertEqual(lint.apply_allowlist(lint.scan(self.root), lint.load_allowlist(self.root))[0], {})
        self.write_allowlist([{"path": "packages/*/Sources/Feature/One.swift", "frameworks": ["Metal"], "reason": "the star matches one path segment only"}])
        remaining = lint.apply_allowlist(lint.scan(self.root), lint.load_allowlist(self.root))[0]
        self.assertEqual(remaining, {"packages/Feature/Sources/Feature/Deep/Two.swift": ["Vision"]})

    def test_the_allowlist_is_validated(self):
        cases = [({"path": FEATURE, "frameworks": ["Metal"], "reason": "r", "note": "x"}, "unknown keys note"),
                 ({"path": "Telegram-Mac/app/AppDelegate.swift", "reason": "r"}, "path must start with packages/"),
                 ({"path": FEATURE, "reason": "r"}, "frameworks must be a non-empty list"),
                 ({"path": FEATURE, "frameworks": ["AppKit"], "reason": "r"}, "frameworks must be a non-empty list"),
                 ({"path": FEATURE, "frameworks": ["OpenGL"], "reason": "r"}, "frameworks must be a non-empty list"),
                 ({"path": FEATURE, "frameworks": [], "reason": "r"}, "frameworks must be a non-empty list"),
                 ({"path": FEATURE, "frameworks": ["Metal", "Metal"], "reason": "r"}, "without repeats"),
                 ({"path": FEATURE, "frameworks": ["Metal"]}, "needs a one-line reason"),
                 ({"path": FEATURE, "frameworks": ["Metal"], "reason": "line\nbreak"}, "needs a one-line reason"),
                 ({"path": FEATURE, "frameworks": ["Metal"], "reason": "x" * 201}, "at most 200 characters")]
        for entry, message in cases:
            self.write_allowlist([entry])
            code, output = self.run_lint("--ci")
            self.assertEqual(code, 1)
            self.assertIn(message, output)
        self.write(lint.ALLOWLIST, '{"entries": []}')
        self.assertIn('expected {"allow": [entries]}', self.run_lint("--ci")[1])

    def test_stale_entries_are_warned_but_do_not_fail_ci(self):
        self.run_lint("--update-baseline")
        self.write_allowlist([{"path": "packages/Gone/", "frameworks": ["Metal"], "reason": "left behind by a deleted renderer"},
                              {"path": "packages/Feature/Sources/Feature/Moved.swift", "frameworks": ["Vision"], "reason": "left behind by a renamed file"}])
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 0)
        self.assertIn("2 allowlist entries match nothing", output)
        self.assertIn("packages/Gone/", output)
        self.assertIn("portable ok", output)
        code, output = self.run_lint("--json")
        self.assertEqual(code, 0)
        self.assertEqual(json.loads(output)["stale_allow_entries"], [1, 2])

    def test_allowed_lists_hidden_imports_with_their_reason_and_all_does_not(self):
        self.write(FEATURE, "import Metal\n")
        self.write_allowlist([{"path": FEATURE, "frameworks": ["Metal"], "reason": "the call video uploads frames to Metal textures"}])
        self.run_lint("--update-baseline")
        code, output = self.run_lint("--allowed")
        self.assertEqual(code, 0)
        self.assertIn(FEATURE + ": Metal  (the call video uploads frames to Metal textures)", output)
        self.assertNotIn(FEATURE, self.run_lint("--all")[1])

    def test_json_reports_allowed_imports_entries_and_the_allowlist(self):
        self.write(FEATURE, "import Vision\n")
        self.write_allowlist([{"path": FEATURE, "frameworks": ["Vision"], "reason": "OCR runs inside the XPC helper"}])
        self.run_lint("--update-baseline")
        code, output = self.run_lint("--json")
        data = json.loads(output)
        self.assertEqual(code, 0)
        self.assertEqual(data["allowlist"], lint.ALLOWLIST)
        self.assertEqual(data["allow_entries"], 1)
        self.assertEqual(data["allowed"], [{"path": FEATURE, "framework": "Vision", "reason": "OCR runs inside the XPC helper"}])
        self.assertEqual(data["stale_allow_entries"], [])
        self.assertEqual(data["files"], {})
        self.assertEqual(data["new"], {})

    def test_the_first_matching_entry_wins_and_a_duplicate_is_stale(self):
        self.write(FEATURE, "import Metal\n")
        self.write_allowlist([{"path": FEATURE, "frameworks": ["Metal"], "reason": "first"},
                              {"path": FEATURE, "frameworks": ["Metal"], "reason": "second"}])
        entries = lint.load_allowlist(self.root)
        remaining, allowed = lint.apply_allowlist(lint.scan(self.root), entries)
        self.assertEqual(remaining, {})
        self.assertEqual([item["reason"] for item in allowed], ["first"])
        self.assertEqual([entry.hits for entry in entries], [1, 0])
        self.assertEqual(lint.stale_entries(entries), [entries[1]])
        self.assertEqual(entries[1].describe(), "path " + FEATURE + "; frameworks Metal")

    def test_a_missing_allowlist_file_allows_nothing(self):
        self.assertFalse(os.path.exists(os.path.join(self.root, lint.ALLOWLIST)))
        self.assertEqual(lint.load_allowlist(self.root), [])
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        with open(os.path.join(self.root, lint.BASELINE), encoding="utf-8") as handle:
            self.assertEqual(json.load(handle)["files"], {FEATURE: ["AppKit", "Cocoa", "QuartzCore"]})

    def test_unreadable_matched_source_reports_error(self):
        with mock.patch.object(os, "stat", side_effect=PermissionError("denied")):
            with self.assertRaises(RuntimeError) as raised:
                list(lint.sources(self.root, ["AppKit"]))
        self.assertIn(FEATURE, str(raised.exception))

    def test_invalid_drawing_entry_reports_baseline_error(self):
        self.write(lint.BASELINE, json.dumps({
            "files": {},
            "total": 0,
            "packages": {},
            "drawing": {"a.swift": 1},
            "drawing_total": 1,
        }))
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 1)
        self.assertIn('"drawing"', output)

    def test_a_baseline_that_is_not_an_object_reports_baseline_error(self):
        for text in ("[]", "null", '"files"'):
            with self.subTest(text=text):
                self.write(lint.BASELINE, text)
                for args in (("--ci",), ("--update-baseline",)):
                    code, output = self.run_lint(*args)
                    self.assertEqual(code, 1)
                    self.assertEqual(output, f"error: {lint.BASELINE}: expected a JSON object\n")
                with open(os.path.join(self.root, lint.BASELINE), encoding="utf-8") as handle:
                    self.assertEqual(handle.read(), text)

    def test_a_count_that_is_not_a_number_reports_baseline_error(self):
        self.run_lint("--update-baseline")
        with open(os.path.join(self.root, lint.BASELINE), encoding="utf-8") as handle:
            good = json.load(handle)
        for key, kind in (("objc", "package"), ("apple", "path")):
            for value in ("a", [1], None, True, -1):
                with self.subTest(key=key, value=value):
                    text = json.dumps({**good, key: {"X": value}})
                    self.write(lint.BASELINE, text)
                    for args in (("--ci",), ("--update-baseline",)):
                        code, output = self.run_lint(*args)
                        self.assertEqual(code, 1)
                        self.assertEqual(output, f"error: {lint.BASELINE}: \"{key}\" must map a {kind} to a non-negative integer count\n")
                    with open(os.path.join(self.root, lint.BASELINE), encoding="utf-8") as handle:
                        self.assertEqual(handle.read(), text)


if __name__ == "__main__":
    unittest.main()
