import contextlib
import importlib.machinery
import importlib.util
import io
import json
import os
import runpy
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

TOOLS = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True

loader = importlib.machinery.SourceFileLoader("lint_native_ui", str(TOOLS / "lint-native-ui"))
spec = importlib.util.spec_from_loader("lint_native_ui", loader)
lint = importlib.util.module_from_spec(spec)
loader.exec_module(lint)

TGUIKIT = """import Cocoa
open class View: NSView {}
open class Control: View {}
open class ViewController: NSResponder {}
open class SimpleLayer: CALayer {}
"""

HOSTS = """import Cocoa
import TGUIKit
open class LoomScreenController: ViewController {}
"""

FEATURE = """import Cocoa
import TGUIKit
// class Commented: View {}
final class BadgeView: Control {
    override func draw(_ dirtyRect: NSRect) {}
}
final class SettingsController: ViewController {}
final class SettingsScreen: LoomScreenController {}
final class PlainModel: NSObject {}
func animate(layer: CALayer) {
    let animation = CABasicAnimation(keyPath: "opacity")
    layer.add(animation, forKey: "opacity")
    layer.animateAlpha(from: 0, to: 1, duration: 0.2)
    let menu = NSMenu()
    let color = NSColor.red
}
"""

ICONS = """import Foundation
func tinted(_ image: CGImage, color: NSColor) -> CGImage {
    return generateImage(image.size, contextGenerator: { size, ctx in
        ctx.clear(size.bounds)
        ctx.clip(to: size.bounds, mask: image)
        ctx.setFillColor(color.cgColor)
        ctx.fill(size.bounds)
    })!
}
func dot(_ color: NSColor) -> CGImage {
    return generateImage(NSMakeSize(8, 8), contextGenerator: { size, ctx in
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: size.bounds)
    })!
}
func draw(in context: CGContext) {}
"""

LIBRARY = """import Foundation
final class SettingsLoomLibrary {
    func color() -> NSColor { NSColor.red }
    func text() -> NSAttributedString { NSAttributedString(string: "") }
}
"""


class Repo:
    def __init__(self, test):
        temporary = tempfile.TemporaryDirectory()
        test.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        subprocess.run(["git", "init", "-q", str(self.root)], check=True)
        (self.root / "tools").mkdir()
        self.write("packages/TGUIKit/Sources/TGUIKit/Base.swift", TGUIKIT)
        self.write("packages/TGUIKit/Sources/TGUIKit/Hosts.swift", HOSTS)

    def write(self, relative, text):
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text if isinstance(text, str) else json.dumps(text))

    def allow(self, *entries):
        self.write(lint.ALLOWLIST, {"allow": list(entries)})

    def git(self, *args):
        return subprocess.check_output(["git", "-c", "user.name=tmacos", "-c", "user.email=", *args],
                                       cwd=self.root, text=True, env=dict(os.environ, TZ="Asia/Dubai"))

    def commit(self):
        self.git("add", ".")
        self.git("commit", "-qm", "fixture")

    def run(self, *args):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = lint.main(["--root", str(self.root), "--base", "HEAD", *args])
        return code, out.getvalue()

    def counts(self):
        self.commit()
        code, out = self.run("--update-baseline", "--json")
        self.test_code = code
        return json.loads(out)

    def baseline(self):
        return json.loads((self.root / lint.BASELINE).read_text())


def totals(data):
    return {name: value["uses"] for name, value in data["patterns"].items() if value["uses"]}


class ScanTests(unittest.TestCase):
    def test_git_column_setting_does_not_change_findings_or_source_text(self):
        repo = Repo(self)
        path = "packages/FeatureUI/Sources/FeatureUI/Settings.swift"
        repo.write(path, FEATURE + "    showModalProgress()\n")
        modal = runpy.run_path(str(TOOLS / "lint-modal-progress"))["scan"]
        repo.git("config", "grep.column", "false")
        expected = lint.scan(repo.root)
        self.assertTrue(any(use.get("class") == "BadgeView" for use in expected))
        repo.git("config", "grep.column", "true")
        self.assertEqual(lint.scan(repo.root), expected)
        self.assertEqual(modal(repo.root)[path]["showModalProgress"][0][1], "showModalProgress()")

    def test_counts_every_pattern_through_the_superclass_chain(self):
        repo = Repo(self)
        repo.write("packages/FeatureUI/Sources/FeatureUI/Settings.swift", FEATURE)
        self.assertEqual(totals(repo.counts()), {
            "view-subclass": 1, "legacy-controller": 1, "draw-override": 1, "ca-animation": 1, "layer-animation": 2,
            "menu-alert-popover": 1, "appkit-import": 2,
        })

    def test_package_access_level_is_counted_as_a_view_subclass(self):
        repo = Repo(self)
        repo.write("packages/FeatureUI/Sources/FeatureUI/PackageView.swift", "package final class Foo: NSView {}\n")
        self.assertEqual(totals(repo.counts()), {"view-subclass": 1})

    def test_loom_native_imports_count_like_tguikit(self):
        repo = Repo(self)
        repo.write("packages/FeatureUI/Sources/FeatureUI/Moved.swift", "import Foundation\nimport LoomNative\n@testable import TGUIKit\nimport protocol LoomNative.Identifiable\nimport LoomNativeHelpers\n")
        self.assertEqual(totals(repo.counts()), {"appkit-import": 3})

    def test_platform_patterns_and_library_scope(self):
        repo = Repo(self)
        repo.write("packages/FeatureUI/Sources/FeatureUI/Icons.swift", ICONS)
        repo.write("packages/FeatureUI/Sources/FeatureUI/SettingsLoomLibrary.swift", LIBRARY)
        data = repo.counts()
        self.assertEqual(totals(data), {"generateImage": 2, "appkit-value": 4, "cg-drawing": 1})
        self.assertEqual(data["tinting_generate_image"], 1)
        self.assertEqual(data["groups"], {"ui": 2, "platform": 5})

    def test_hierarchy_only_tests_and_labs_are_not_counted(self):
        repo = Repo(self)
        repo.write("packages/FeatureUI/Tests/FeatureUITests/SettingsTests.swift", FEATURE)
        repo.write("packages/FeatureUI/Sources/FeatureLab/Settings.swift", FEATURE)
        repo.write("packages/Loom/Sources/LoomCore/Settings.swift", FEATURE)
        self.assertEqual(totals(repo.counts()), {})

    def test_raw_string_ending_in_a_backslash_keeps_the_next_view_visible(self):
        source = r'let path = ##"NSView()\"##' + '\nlet real = NSView()\n' + r'let other = ##"text"##'
        masked = lint.swift_source(source)
        self.assertEqual(len(masked), len(source))
        self.assertEqual(masked.count("NSView"), 1)
        self.assertIn("let real = NSView()", masked)

    def test_a_hash_inside_a_plain_string_ends_with_the_string(self):
        source = 'let a = "#" + hex(1)\nlet b = NSView()\nlet c = #"a "b" c"#\nlet d = NSView()\nlet e = "x#"\nlet f = NSView()'
        masked = lint.swift_source(source)
        self.assertEqual(len(masked), len(source))
        self.assertEqual(masked.count("NSView"), 3)
        self.assertIn("hex(1)", masked)
        self.assertNotIn('"b"', masked)

    def test_a_regex_literal_does_not_hide_a_menu_after_it(self):
        repo = Repo(self)
        repo.write("packages/FeatureUI/Sources/FeatureUI/Regex.swift", "let pattern = #/https://example/#; let menu = NSMenu()\n")
        self.assertEqual(totals(repo.counts()), {"menu-alert-popover": 1})

    def test_tints_needs_only_mask_and_image_calls(self):
        lines = ICONS.split("\n")
        tinted = next(i for i, line in enumerate(lines) if "image.size" in line)
        drawn = next(i for i, line in enumerate(lines) if "NSMakeSize(8, 8)" in line)
        self.assertTrue(lint.tints(lines, tinted))
        self.assertFalse(lint.tints(lines, drawn))
        text = ["generateImage(size, rotatedContext: { size, ctx in", "    ctx.draw(icon, in: size.bounds)",
                "    layout.draw(size.bounds, in: ctx)", "})"]
        self.assertFalse(lint.tints(text, 0))


class AllowlistTests(unittest.TestCase):
    def test_selectors_move_uses_to_native_by_design(self):
        repo = Repo(self)
        repo.write("packages/FeatureUI/Sources/FeatureUI/Settings.swift", FEATURE)
        repo.write("packages/ThemeKit/Sources/ThemeKit/Icons.swift", ICONS)
        repo.allow(
            {"extends": "Control", "patterns": ["view-subclass"], "reason": "slot"},
            {"class": "SettingsController", "patterns": ["legacy-controller"], "reason": "host"},
            {"path": "packages/*UI/", "patterns": ["appkit-import"], "reason": "platform layer"},
            {"path": "packages/ThemeKit/", "patterns": ["generateImage"], "tints": True, "reason": "theme icon"},
        )
        data = repo.counts()
        self.assertEqual(data["allowed"], 5)
        self.assertNotIn("view-subclass", totals(data))
        self.assertNotIn("legacy-controller", totals(data))
        self.assertNotIn("appkit-import", totals(data))
        self.assertEqual(totals(data)["generateImage"], 1)
        self.assertEqual(data["stale_allow_entries"], [])

    def test_glob_stays_inside_one_folder(self):
        self.assertTrue(lint.path_matcher("packages/*XPC/").match("packages/ImageDecodeXPC/Sources/A.swift"))
        self.assertFalse(lint.path_matcher("packages/*XPC/").match("packages/Feature/Sources/ImageXPC/A.swift"))
        self.assertTrue(lint.path_matcher("packages/A/Sources/A/Loom*").match("packages/A/Sources/A/LoomHost.swift"))
        self.assertFalse(lint.path_matcher("packages/A/Sources/A/Loom*").match("packages/A/Sources/A/Loom/x.swift"))

    def test_stale_entries_are_reported(self):
        repo = Repo(self)
        repo.write("packages/FeatureUI/Sources/FeatureUI/Settings.swift", FEATURE)
        repo.allow({"path": "packages/Gone/", "reason": "removed since"})
        self.assertEqual(repo.counts()["stale_allow_entries"], [1])

    def test_rejects_entries_without_a_reason_or_with_a_wrong_scope(self):
        repo = Repo(self)
        for entry in ({"path": "packages/A/"}, {"path": "packages/A/", "reason": "two\nlines"},
                      {"class": "A", "reason": "no patterns"}, {"class": "A", "patterns": ["generateImage"], "reason": "x"},
                      {"path": "packages/A/", "tints": True, "reason": "x"}, {"path": "Other/", "reason": "x"},
                      {"path": "packages/A/", "patterns": ["unknown"], "reason": "x"}, {"reason": "no selector"}):
            repo.allow(entry)
            code, out = repo.run("--ci")
            self.assertEqual(code, 1, entry)
            self.assertIn("error:", out, entry)


UI_GROWTH = (
    ("view-subclass", "final class MoreLayer: CALayer {}\n"),
    ("legacy-controller", "final class MoreController: ViewController {}\n"),
    ("generateImage", "let dot = generateImage(size, contextGenerator: { size, ctx in ctx.fillEllipse(in: size.bounds) })\n"),
    ("draw-override", "final class Plain: NSObject {\n    override func draw(_ rect: NSRect) {}\n}\n"),
    ("ca-animation", "let fade = CABasicAnimation(keyPath: \"opacity\")\n"),
    ("layer-animation", "func fade(layer: CALayer) { layer.animateAlpha(from: 0, to: 1, duration: 0.2) }\n"),
    ("menu-alert-popover", "let menu = NSMenu()\n"),
)

PLATFORM_GROWTH = """import AppKit
import TGUIKit
func paint(context: CGContext) {}
"""

PLATFORM_LIBRARY = """import Foundation
func accent() -> NSColor { .red }
"""


class BaselineTests(unittest.TestCase):
    def test_ci_fails_on_growth_and_passes_at_the_ceiling(self):
        repo = Repo(self)
        repo.write("packages/FeatureUI/Sources/FeatureUI/Settings.swift", FEATURE)
        repo.commit()
        self.assertEqual(repo.run("--update-baseline")[0], 0)
        self.assertEqual(repo.run("--ci")[0], 0)
        repo.write("packages/FeatureUI/Sources/FeatureUI/More.swift", "final class More: View {}\n")
        code, out = repo.run("--ci")
        self.assertEqual(code, 1)
        self.assertIn("More.swift: view-subclass 1 use, ceiling 0", out)
        self.assertIn(lint.DOC, out)

    def test_native_ui_group_growth_still_fails(self):
        self.assertEqual({name for name, _ in UI_GROWTH}, {p.name for p in lint.PATTERNS if p.group == "ui"})
        for pattern, source in UI_GROWTH:
            with self.subTest(pattern=pattern):
                repo = Repo(self)
                repo.write("packages/FeatureUI/Sources/FeatureUI/Settings.swift", "import Foundation\n")
                repo.commit()
                repo.run("--update-baseline")
                repo.write("packages/FeatureUI/Sources/FeatureUI/More.swift", "import Foundation\n" + source)
                code, out = repo.run("--ci", "--json")
                data = json.loads(out)
                self.assertEqual(code, 1, out)
                self.assertEqual(data["new_nsviews"], [])
                self.assertEqual([e["pattern"] for e in data["new"]], [pattern])
                self.assertEqual(data["growth_warnings"], [])
                code, out = repo.run("--ci")
                self.assertEqual(code, 1)
                self.assertIn(f"New native UI (not in {lint.BASELINE}):", out)
                self.assertIn(f"More.swift: {pattern} 1 use, ceiling 0", out)
                self.assertNotIn("native ui ok", out)

    def test_redirected_platform_warning_preserves_exit_status(self):
        repo = Repo(self)
        repo.commit()
        repo.run("--update-baseline")
        path = "packages/FeatureUI/Sources/FeatureUI/\u732b.swift"
        repo.write(path, "import AppKit\n")
        for encoding in ("cp1252", "utf-8"):
            with self.subTest(encoding=encoding):
                result = subprocess.run(
                    [sys.executable, "-B", str(TOOLS / "lint-native-ui"), "--root", str(repo.root), "--base", "HEAD", "--ci"],
                    env=dict(os.environ, PYTHONIOENCODING=encoding + ":strict"), capture_output=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn((path + ":1: import AppKit").encode(encoding, "backslashreplace"), result.stdout)
                self.assertIn(b"native ui ok", result.stdout)

    def test_platform_group_growth_warns_and_passes(self):
        repo = Repo(self)
        repo.write("packages/FeatureUI/Sources/FeatureUI/Settings.swift", FEATURE)
        repo.commit()
        repo.run("--update-baseline")
        repo.write("packages/FeatureUI/Sources/FeatureUI/SettingsSplit.swift", PLATFORM_GROWTH)
        repo.write("packages/FeatureUI/Sources/FeatureUI/SplitLoomLibrary.swift", PLATFORM_LIBRARY)
        code, out = repo.run("--ci")
        self.assertEqual(code, 0, out)
        self.assertIn("Warning: platform dependency grew", out)
        self.assertIn("SettingsSplit.swift: appkit-import 2 uses, ceiling 0", out)
        self.assertIn("SettingsSplit.swift:1: import AppKit", out)
        self.assertIn("SettingsSplit.swift: cg-drawing 1 use, ceiling 0", out)
        self.assertIn("SplitLoomLibrary.swift: appkit-value 1 use, ceiling 0", out)
        self.assertNotIn("New native UI", out)
        self.assertIn("--accept-growth", out)
        self.assertIn("native ui ok (3 growth warnings)", out)
        code, out = repo.run("--ci", "--json")
        self.assertEqual(code, 0)
        data = json.loads(out)
        self.assertEqual(sorted(e["pattern"] for e in data["growth_warnings"]), ["appkit-import", "appkit-value", "cg-drawing"])
        self.assertEqual(data["new"], data["growth_warnings"])
        repo.write("packages/FeatureUI/Sources/FeatureUI/More.swift", "final class MoreLayer: CALayer {}\n")
        code, out = repo.run("--ci")
        self.assertEqual(code, 1)
        self.assertIn("More.swift: view-subclass 1 use, ceiling 0", out)
        self.assertIn("Warning: platform dependency grew", out)

    def test_accept_growth_raises_ceilings_and_prints_them(self):
        repo = Repo(self)
        repo.write("packages/FeatureUI/Sources/FeatureUI/Settings.swift", FEATURE)
        repo.commit()
        repo.run("--update-baseline")
        repo.write("packages/FeatureUI/Sources/FeatureUI/SettingsSplit.swift", PLATFORM_GROWTH)
        repo.write("packages/FeatureUI/Sources/FeatureUI/More.swift", "final class MoreLayer: CALayer {}\n")
        repo.write("packages/FeatureUI/Sources/FeatureUI/Settings.swift", FEATURE.replace("    let menu = NSMenu()\n", ""))
        self.assertEqual(repo.run("--update-baseline")[0], 1)
        self.assertNotIn("packages/FeatureUI/Sources/FeatureUI/More.swift", repo.baseline()["files"])
        self.assertNotIn("packages/FeatureUI/Sources/FeatureUI/SettingsSplit.swift", repo.baseline()["files"])
        self.assertEqual(repo.run("--ci")[0], 1)
        code, out = repo.run("--accept-growth")
        self.assertEqual(code, 0, out)
        self.assertIn("--accept-growth raised 3 ceilings", out)
        self.assertIn("More.swift: view-subclass (ui) 0 -> 1", out)
        self.assertIn("SettingsSplit.swift: appkit-import (platform) 0 -> 2", out)
        self.assertIn("SettingsSplit.swift: cg-drawing (platform) 0 -> 1", out)
        self.assertIn("totals: view-subclass 1 -> 2, appkit-import 2 -> 4, cg-drawing 0 -> 1", out)
        self.assertNotIn("menu-alert-popover", repo.baseline()["files"]["packages/FeatureUI/Sources/FeatureUI/Settings.swift"])
        code, out = repo.run("--ci")
        self.assertEqual(code, 0)
        self.assertIn("native ui ok\n", out)
        self.assertNotIn("Warning", out)
        repo.write("packages/FeatureUI/Sources/FeatureUI/More.swift", "final class MoreLayer: CALayer {}\nlet menu = NSMenu()\n")
        code, out = repo.run("--accept-growth", "--json")
        self.assertEqual(code, 0)
        self.assertEqual([(e["pattern"], e["ceiling"], e["uses"]) for e in json.loads(out)["raised"]], [("menu-alert-popover", 0, 1)])

    def test_update_only_lowers_and_accept_new_never_grows(self):
        repo = Repo(self)
        repo.write("packages/FeatureUI/Sources/FeatureUI/Settings.swift", FEATURE.replace("BadgeView: Control", "BadgeView: CALayer"))
        repo.commit()
        repo.run("--update-baseline")
        repo.write("packages/FeatureUI/Sources/FeatureUI/More.swift", "final class More: CALayer {}\n")
        repo.run("--update-baseline")
        self.assertNotIn("packages/FeatureUI/Sources/FeatureUI/More.swift", repo.baseline()["files"])
        code, out = repo.run("--update-baseline", "--accept-new")
        self.assertEqual(code, 1)
        self.assertIn("view-subclass 1 -> 2", out)
        self.assertIn("--accept-growth", out)
        self.assertNotIn("packages/FeatureUI/Sources/FeatureUI/More.swift", repo.baseline()["files"])
        (repo.root / "packages/FeatureUI/Sources/FeatureUI/More.swift").unlink()
        (repo.root / "packages/FeatureUI/Sources/FeatureUI/Settings.swift").rename(repo.root / "packages/FeatureUI/Sources/FeatureUI/Renamed.swift")
        self.assertEqual(repo.run("--ci")[0], 1)
        self.assertEqual(repo.run("--update-baseline", "--accept-new")[0], 0)
        self.assertEqual(repo.run("--ci")[0], 0)

    def test_hand_edited_totals_are_rejected(self):
        repo = Repo(self)
        repo.write("packages/FeatureUI/Sources/FeatureUI/Settings.swift", FEATURE)
        repo.commit()
        repo.run("--update-baseline")
        data = repo.baseline()
        data["files"]["packages/FeatureUI/Sources/FeatureUI/Settings.swift"]["view-subclass"] = 5
        repo.write(lint.BASELINE, data)
        code, out = repo.run("--ci")
        self.assertEqual(code, 1)
        self.assertIn("don't add up", out)

    def test_missing_baseline_is_an_error(self):
        repo = Repo(self)
        repo.commit()
        code, out = repo.run("--ci")
        self.assertEqual(code, 1)
        self.assertIn("is missing", out)


class NSViewTests(unittest.TestCase):
    path = "packages/TGUIKit/Sources/Base.swift"

    def setUp(self):
        self.repo = Repo(self)
        self.repo.write(self.path, """typealias Platform = AppKit.NSView
typealias Other = Platform
class Container<T>: TGUIKit.Control {}
class Derived:
    Container<Int> {}
func source(view: NSView) { let old = NSView() }
""")
        self.repo.allow({"path": "packages/FeatureUI/", "patterns": ["view-subclass"], "reason": "platform"})
        self.repo.commit()
        self.assertEqual(self.repo.run("--update-baseline")[0], 0)

    def added(self, *args):
        code, out = self.repo.run("--ci", "--json", *args)
        data = json.loads(out)
        self.assertEqual(code, int(bool(data["new_nsviews"])), out)
        return [item["type"] for item in data["new_nsviews"]]

    def test_aliases_signatures_and_indirect_constructors_in_all_sources(self):
        self.repo.write("Telegram-Mac/New.swift", "func receive(_ arg: Other) -> [AppKit.NSView] { [] }")
        self.repo.write("TelegramShare/New.swift", "let a = Derived.init(frame: .zero)")
        self.repo.write("packages/LoomNative/Sources/Native.swift", "let b = Container<Int>()")
        self.repo.write("packages/TGUIKit/Sources/New.swift", "let c = AppKit.NSView(); let d = Other()")
        self.assertCountEqual(self.added(), ["Other", "NSView", "Derived", "Container", "NSView", "Other"])

    def test_allowlist_and_updates_cannot_accept_subclasses(self):
        self.repo.write("packages/FeatureUI/Sources/Child.swift", """typealias Parent = Derived
class Custom:
    Parent {}
final class Button: AppKit.NSButton {}
""")
        original = self.repo.baseline()
        for options in ((), ("--update-baseline",), ("--update-baseline", "--accept-new"), ("--accept-growth",)):
            self.assertEqual(self.added(*options), ["Derived", "Parent", "NSButton"])
            self.assertEqual(self.repo.baseline(), original)
        code, out = self.repo.run("--accept-growth")
        self.assertEqual(code, 1)
        self.assertIn("--accept-growth recorded nothing", out)
        self.assertEqual(self.repo.baseline(), original)

    def test_rebasing_after_deleting_the_parent_is_not_new(self):
        bar = "packages/TGUIKit/Sources/Bar.swift"
        child = "packages/FeatureUI/Sources/Title.swift"
        self.repo.write(bar, "class Bar: Derived {}")
        self.repo.write(child, "final class Title: Bar {}\nlet title = Title()")
        self.repo.commit()
        (self.repo.root / bar).unlink()
        self.repo.write(child, "final class Title: Derived {}\nlet title = Title()")
        self.assertEqual(self.added(), [])
        self.repo.write(child, "final class Title: Derived {}\nlet title = Title()\nlet other = Title()")
        self.assertEqual(self.added(), ["Title"])

    def test_replacement_even_at_the_same_count(self):
        self.repo.write(self.path, "func source(other: NSView) { let new = NSView() }\n")
        self.assertEqual(self.added(), ["NSView", "NSView"])
        self.repo.write(self.path, "class Different: Control {}\n")
        self.assertEqual(self.added(), ["Control"])

    def test_implicit_initializers_and_constructor_references(self):
        self.repo.write("Telegram-Mac/New.swift", """let first: Derived = .init()
let make = AppKit.NSButton.init
let build = Derived.self.init
""")
        self.assertEqual(self.added(), ["Derived", "NSButton", "Derived"])

    def test_edit_move_and_reduction(self):
        self.repo.write(self.path, """func source(view: AppKit.NSView) { let old = NSView(frame: .zero) }
final class Derived: NSView {}
""")
        self.assertEqual(self.added(), [])
        self.repo.write(self.path, "func source(view: NSView) {}")
        self.assertEqual(self.added(), [])

    def test_comments_literals_layers_tests_and_external_engine(self):
        self.repo.write("packages/Foo/Tests/Test.swift", "class A: View {}")
        self.repo.write("packages/Loom/Sources/View.swift", "let node = NSView()")
        self.repo.write(self.path, '''/* outer /* nested */ class X: Control {} */
// let node = NSView()
class Shadow: CALayer {}
let layer = Shadow()
let a = "NSView()"
let b = #"NSView()"#
let c = """
class Child: NSView {}
"""
let d: NSViewController?
// NSView()''')
        self.assertEqual(self.added(), [])
        self.repo.write(self.path, 'let text = "prefix \\(NSView())"')
        self.assertEqual(self.added(), ["NSView"])

    def test_replacing_a_constructor_in_the_same_method(self):
        self.repo.write(self.path, "func run() { self.first = NSView() }")
        self.repo.commit()
        self.repo.write(self.path, "func run() { self.second = NSView() }")
        self.assertEqual(self.added(), ["NSView"])

    def test_sites_moved_out_of_a_changed_file_keep_their_owners(self):
        self.repo.write(self.path, """typealias Platform = AppKit.NSView
typealias Other = Platform
class Container<T>: TGUIKit.Control {}
class Derived:
    Container<Int> {}
""")
        moved = "packages/LoomNative/Sources/Moved.swift"
        self.repo.write(moved, "func source(view: NSView) { let old = NSView() }\n")
        self.assertEqual(self.added(), [])
        self.repo.write(moved, "func source(view: NSView) { let old = NSView(); let extra = NSView() }\n")
        self.assertEqual(self.added(), ["NSView"])
        self.repo.write(moved, "func renamed(view: NSView) { let old = NSView() }\n")
        self.assertEqual(self.added(), ["NSView", "NSView"])

    @unittest.skipIf(os.name == "nt", "Windows filenames cannot contain newlines")
    def test_newlines_in_paths_survive_grep_and_git_snapshots(self):
        path = "packages/FeatureUI/Sources/First\nSecond.swift"
        self.repo.write(path, "import AppKit\nlet view = NSView()\n")
        self.repo.git("add", path)
        self.assertIn((path, 1, "import AppKit"), list(lint.grep(self.repo.root)))
        self.assertEqual(self.added("--staged"), ["NSView"])
        self.repo.git("commit", "-qm", "add view")
        self.repo.write(path, "import AppKit\nlet view = NSView()\nlet other = NSView()\n")
        self.assertEqual(self.added(), ["NSView"])

    def test_index_and_committed_range(self):
        self.repo.write(self.path, "func inserted(view: NSView) {}")
        self.repo.git("add", self.path)
        self.repo.write(self.path, "")
        self.assertEqual(self.added("--staged"), ["NSView"])
        self.assertEqual(self.added(), [])
        self.repo.git("commit", "-qm", "introduce")
        self.repo.git("restore", self.path)
        self.assertEqual(self.added(), [])
        self.assertEqual(self.added("--base", "HEAD^"), ["NSView"])
        self.assertEqual(self.repo.run("--ci", "--base", "missing-revision")[0], 1)

    def test_ci_merge_and_push_bases(self):
        with patch.dict(os.environ, {"CI_COMMIT_BEFORE_SHA": "abc", "CI_MERGE_REQUEST_DIFF_BASE_SHA": "", "CI_DEFAULT_BRANCH": "main"}):
            self.assertEqual(lint.view_base(self.repo.root), "abc")
            os.environ["CI_MERGE_REQUEST_DIFF_BASE_SHA"] = "def"
            self.assertEqual(lint.view_base(self.repo.root), "def")
            self.repo.git("update-ref", "refs/remotes/origin/main", "HEAD")
            self.repo.write(self.path, "let bad = NSView()")
            self.repo.commit()
            os.environ["CI_MERGE_REQUEST_DIFF_BASE_SHA"] = ""
            os.environ["CI_COMMIT_BEFORE_SHA"] = "0" * 40
            self.assertEqual(lint.view_base(self.repo.root), self.repo.git("rev-parse", "HEAD^").strip())



class DisplayImageTests(unittest.TestCase):
    path = "packages/LoomNative/Sources/Canvas.swift"

    def setUp(self):
        self.repo = Repo(self)
        self.repo.write(self.path, "let old = generateDisplayImage(size, contextGenerator: draw)")
        self.repo.allow({"path": "packages/FeatureUI/", "patterns": ["generateImage"], "reason": "legacy"})
        self.repo.counts()

    def added(self, *args):
        code, out = self.repo.run("--ci", "--json", *args)
        data = json.loads(out)
        uses = data["new_generate_display_images"]
        self.assertEqual(code, int(bool(uses)), out)
        return [(use["path"], use["line"], use["type"]) for use in uses]

    def test_per_file_limits_and_baseline_updates(self):
        path = "packages/FeatureUI/Sources/New.swift"
        self.repo.write(self.path, "")
        self.repo.write(path, "let icon = LoomNative . \n  generateDisplayImage /* size */ (size)")
        original = self.repo.baseline()
        for options in ((), ("--update-baseline",), ("--update-baseline", "--accept-new"), ("--accept-growth",)):
            self.assertEqual(self.added(*options), [(path, 2, "generateDisplayImage")])
            self.assertEqual(self.repo.baseline(), original)
        code, out = self.repo.run("--ci")
        self.assertEqual(code, 1)
        self.assertIn(path + ":2: [generateDisplayImage]", out)

    def test_function_aliases_and_formatting(self):
        self.repo.write(self.path, """let image = generateDisplayImage
    (changedSize)
let make: Generator = LoomNative.generateDisplayImage
let alias = make
let value = alias(size)
let other = generateDisplayImage(_:scale:rotatedContext:)
let second = other /* draw */ (size)
let third = TGUIKit.`generateDisplayImage`(size)
""")
        self.assertEqual(self.added(), [(self.path, 5, "alias"), (self.path, 7, "other"),
                                        (self.path, 8, "generateDisplayImage")])

    def test_deleted_file_can_only_move_existing_calls_within_the_same_directory(self):
        (self.repo.root / self.path).unlink()
        moved = "packages/LoomNative/Sources/Moved.swift"
        self.repo.write(moved, "let icon = generateDisplayImage(size)")
        self.assertEqual(self.added(), [])
        self.repo.write(moved, "let icon = generateDisplayImage(size)\nlet extra = generateDisplayImage(size)")
        self.assertEqual(self.added(), [(moved, 2, "generateDisplayImage")])
        self.repo.write(moved, "")
        other = "packages/Other/Sources/Icon.swift"
        self.repo.write(other, "let copy = generateDisplayImage(size)")
        self.assertEqual(self.added(), [(other, 1, "generateDisplayImage")])

    def test_insertion_before_existing_call(self):
        old = (self.repo.root / self.path).read_text()
        self.repo.write(self.path, "let new = generateDisplayImage(newSize)\n" + old)
        self.assertEqual(self.added(), [(self.path, 1, "generateDisplayImage")])
        self.repo.write(self.path, "let new = generateDisplayImage(newSize)")
        self.assertEqual(self.added(), [])

    def test_methods_declarations_comments_literals_and_scopes(self):
        self.repo.write(self.path, "")
        self.repo.write("packages/Foo/Tests/Icon.swift", "let icon = generateDisplayImage(size)")
        self.repo.write("packages/Loom/Sources/Icon.swift", "let icon = generateDisplayImage(size)")
        self.repo.write("TelegramShare/Test.swift", '''func generateDisplayImage
    (_ value: Int) {}
func test() { let draw = generateDisplayImage }
func other() { draw(size) }
let x = context?.generateDisplayImage()
let y = context
   . /* comment */ generateDisplayImage()
let method = ctx.generateDisplayImage
let z = method()
let s = #"generateDisplayImage()"#
/* outer /* nested */ generateDisplayImage() */
// generateDisplayImage()
''')
        self.assertEqual(self.added(), [])
        self.repo.write("Telegram-Mac/Test.swift", 'let s = "test \\(generateDisplayImage(size))"')
        self.assertEqual(self.added(), [("Telegram-Mac/Test.swift", 1, "generateDisplayImage")])

    def test_index_and_base(self):
        self.repo.write(self.path, "generateDisplayImage(size); generateDisplayImage(size)")
        self.repo.git("add", self.path)
        self.repo.write(self.path, "")
        self.assertEqual(self.added(), [])
        self.assertEqual(self.added("--staged"), [(self.path, 1, "generateDisplayImage")])
        self.repo.git("commit", "-qm", "fixture")
        self.repo.git("restore", self.path)
        self.assertEqual(self.added(), [])
        self.assertEqual(self.added("--base", "HEAD^"), [(self.path, 1, "generateDisplayImage")])


class RepositoryTests(unittest.TestCase):
    def test_checkout_allowlist_is_valid(self):
        entries = lint.load_allowlist(str(TOOLS.parent))
        self.assertTrue(entries)

    def test_function_parameter_shadows_display_image_alias(self):
        source = "let draw = generateDisplayImage\nfunc f(draw: () -> Void) { draw() }\n"
        self.assertEqual(list(lint.display_image_calls(source)), [])

    def test_parenthesized_display_image_alias_is_tracked(self):
        source = "let draw = (generateDisplayImage)\ndraw(size, body)\n"
        self.assertEqual(list(lint.display_image_calls(source)), [(2, "draw")])


if __name__ == "__main__":
    unittest.main()
