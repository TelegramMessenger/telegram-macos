import contextlib
import importlib.machinery
import importlib.util
import io
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))
loader = importlib.machinery.SourceFileLoader("tguikit_imports", str(TOOLS / "tguikit-imports"))
spec = importlib.util.spec_from_loader("tguikit_imports", loader)
tool = importlib.util.module_from_spec(spec)
loader.exec_module(tool)


class RewriteSwiftTests(unittest.TestCase):
    def test_import_keeps_trailing_line_comment(self):
        source = "    @testable import TGUIKit  // TGUIKit.View\n"
        expected = "    @testable import LoomNative  // TGUIKit.View\n"
        self.assertEqual(tool.rewrite_swift(source), expected)
        self.assertEqual(tool.rewrite_swift(expected), expected)

    def test_duplicate_import_leaves_its_comment_in_place(self):
        source = "    import TGUIKit // widgets\n    import LoomNative // existing\n"
        expected = "    // widgets\n    import LoomNative // existing\n"
        self.assertEqual(tool.rewrite_swift(source), expected)

    def test_plain_import_becomes_loom_native(self):
        self.assertEqual(tool.rewrite_swift("import Cocoa\nimport TGUIKit\n"), "import Cocoa\nimport LoomNative\n")

    def test_duplicate_import_is_dropped(self):
        self.assertEqual(tool.rewrite_swift("import TGUIKit\nimport LoomNative\n"), "import LoomNative\n")

    def test_testable_import_keeps_testable(self):
        source = "@testable import TGUIKit\nimport XCTest\n"
        self.assertEqual(tool.rewrite_swift(source), "@testable import LoomNative\nimport XCTest\n")

    def test_plain_import_is_dropped_next_to_a_testable_one(self):
        source = "@testable import LoomNative\nimport TGUIKit\n"
        self.assertEqual(tool.rewrite_swift(source), "@testable import LoomNative\n")

    def test_imports_in_alternative_branches_do_not_cancel_each_other(self):
        source = (
            "#if DEBUG\n@testable import LoomNative\n"
            "#elseif os(Windows)\nimport TGUIKit\nimport TGUIKit\n"
            "#else\nimport TGUIKit\n#endif\n"
        )
        expected = (
            "#if DEBUG\n@testable import LoomNative\n"
            "#elseif os(Windows)\nimport LoomNative\n"
            "#else\nimport LoomNative\n#endif\n"
        )
        self.assertEqual(tool.rewrite_swift(source), expected)
        self.assertEqual(tool.rewrite_swift(expected), expected)

    def test_nested_import_does_not_hide_an_outer_import(self):
        source = "#if DEBUG\n    #if os(macOS)\n    import LoomNative\n    #endif\nimport TGUIKit\n#endif\n"
        self.assertEqual(tool.rewrite_swift(source), source.replace("TGUIKit", "LoomNative"))

    def test_scoped_import_and_qualifiers(self):
        source = "import protocol TGUIKit.Identifiable\nlet window = TGUIKit.Window()\n"
        self.assertEqual(tool.rewrite_swift(source), "import protocol LoomNative.Identifiable\nlet window = LoomNative.Window()\n")

    def test_strings_and_comments_keep_the_name(self):
        source = 'let name = "TGUIKit.WindowSaver"\nlet x = TGUIKit.presentation // TGUIKit.View\n'
        self.assertEqual(tool.rewrite_swift(source), 'let name = "TGUIKit.WindowSaver"\nlet x = LoomNative.presentation // TGUIKit.View\n')

    def test_multiline_source_examples_are_not_imports_or_qualifiers(self):
        for hashes in ("", "##"):
            with self.subTest(hashes=hashes):
                example = (f'let example = {hashes}"""\n'
                           'import LoomNative\n@testable import TGUIKit\n'
                           'import struct TGUIKit.Window\nTGUIKit.View\n'
                           f'"""{hashes}\n')
                source = example + 'import TGUIKit\nlet view = TGUIKit.View()\n'
                expected = example + 'import LoomNative\nlet view = LoomNative.View()\n'
                self.assertEqual(tool.rewrite_swift(source), expected)
                self.assertEqual(tool.rewrite_swift(expected), expected)

    def test_conditional_directives_in_comments_do_not_change_real_import_scopes(self):
        source = ('#if DEBUG\nimport LoomNative\n/* outer /* nested */\n#else\n'
                  'TGUIKit.Example\n*/\nimport TGUIKit\n#endif\n')
        self.assertEqual(tool.rewrite_swift(source), source.replace('import TGUIKit\n', ''))

    def test_only_code_in_string_interpolations_is_rewritten(self):
        source = r'let value = #"TGUIKit.View: \#(TGUIKit.View("TGUIKit.View"))"#'
        self.assertEqual(tool.rewrite_swift(source), source.replace('\\#(TGUIKit.', '\\#(LoomNative.'))

    def test_other_names_are_untouched(self):
        source = "TGUIKitAccessibility.isEnabled\nTGUIKitTestBootstrap.install()\n"
        self.assertEqual(tool.rewrite_swift(source), source)


class RewriteManifestTests(unittest.TestCase):
    def test_existing_product_only_deduplicates_its_own_target(self):
        native = '.product(name: "LoomNative", package: "LoomNative")'
        for old in ('"TGUIKit"', '.product(name: "TGUIKit", package: "TGUIKit")'):
            with self.subTest(old=old):
                source = ('dependencies: [\n    .package(path: "../TGUIKit"),\n    .package(path: "../LoomNative"),\n],\n'
                          'targets: [\n    .target(name: "App", dependencies: [\n'
                          f'        {old},\n    ]),\n'
                          '    .testTarget(name: "Tests", dependencies: [\n'
                          f'        {native},\n        {old},\n    ]),\n]\n')
                expected = ('dependencies: [\n    .package(path: "../LoomNative"),\n],\n'
                            'targets: [\n    .target(name: "App", dependencies: [\n'
                            f'        {native},\n    ]),\n'
                            '    .testTarget(name: "Tests", dependencies: [\n'
                            f'        {native},\n    ]),\n]\n')
                self.assertEqual(tool.rewrite_manifest(source), expected)
                self.assertEqual(tool.rewrite_manifest(expected), expected)

    def test_conditional_product_does_not_replace_an_unconditional_dependency(self):
        source = ('.package(path: "../LoomNative"),\n'
                  'dependencies: [\n'
                  '    .product(name: "LoomNative", package: "LoomNative", condition: .when(platforms: [.macOS])),\n'
                  '    "TGUIKit",\n]\n')
        expected = source.replace('"TGUIKit"', '.product(name: "LoomNative", package: "LoomNative")')
        self.assertEqual(tool.rewrite_manifest(source), expected)

    def test_package_and_products_move(self):
        source = ('dependencies: [.package(path: "../../packages/TGUIKit")],\n'
                  'targets: [.target(name: "Lab", dependencies: ["TGUIKit"]), .testTarget(name: "T", dependencies: [.product(name: "TGUIKit", package: "TGUIKit")])]\n')
        result = tool.rewrite_manifest(source)
        self.assertNotIn("TGUIKit", result)
        self.assertIn('.package(name: "LoomNative", path: "../../packages/LoomNative")', result)
        self.assertEqual(result.count('.product(name: "LoomNative", package: "LoomNative")'), 2)

    def test_existing_loom_native_drops_the_lines(self):
        source = ('    dependencies: [\n        .package(path: "../../packages/TGUIKit"),\n        .package(path: "../../packages/LoomNative"),\n    ],\n'
                  '            dependencies: [\n                .product(name: "LoomNative", package: "LoomNative"),\n                "TGUIKit",\n            ]),\n')
        result = tool.rewrite_manifest(source)
        self.assertNotIn("TGUIKit", result)
        self.assertEqual(result.count("packages/LoomNative"), 1)
        self.assertEqual(result.count('.product(name: "LoomNative", package: "LoomNative")'), 1)

    def test_preserve_target_name(self):
        source = '.target(name: "TGUIKit", dependencies: [])'
        self.assertEqual(tool.rewrite_manifest(source), source)

    def test_ignore_commented_package(self):
        source = 'dependencies: [\n// .package(path: "../LoomNative"),\n.package(path: "../TGUIKit"),\n]'
        expected = 'dependencies: [\n// .package(path: "../LoomNative"),\n.package(name: "LoomNative", path: "../LoomNative"),\n]'
        self.assertEqual(tool.rewrite_manifest(source), expected)

    def test_dedupe_inline_packages(self):
        source = 'dependencies: [.package(path: "../LoomNative"), .package(path: "../TGUIKit"),]'
        expected = 'dependencies: [.package(path: "../LoomNative"), ]'
        result = tool.rewrite_manifest(source)
        self.assertEqual(result.count('.package('), 1)
        self.assertNotIn("TGUIKit", result)
        self.assertEqual(result.strip(), expected.strip())

    def test_bare_relative_package(self):
        self.assertEqual(
            tool.rewrite_manifest('.package(path: "TGUIKit")'),
            '.package(name: "LoomNative", path: "LoomNative")',
        )


class MainTests(unittest.TestCase):
    def test_a_swift_file_that_is_not_utf8_is_named_and_the_rest_is_still_handled(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            subprocess.run(["git", "init", "-q", name], check=True)
            (root / "packages/A").mkdir(parents=True)
            (root / "packages/A/Latin.swift").write_bytes(b"// caf\xe9\nimport TGUIKit\n")
            (root / "packages/A/Plain.swift").write_text("import TGUIKit\n", encoding="utf-8")
            for arguments, rewritten in (["--check"], "import TGUIKit\n"), ([], "import LoomNative\n"):
                with self.subTest(arguments=arguments):
                    out, errors = io.StringIO(), io.StringIO()
                    with patch.object(tool, "ROOT", name), patch.object(sys, "argv", ["tguikit-imports", *arguments]), \
                            contextlib.redirect_stdout(out), contextlib.redirect_stderr(errors):
                        code = tool.main()
                    self.assertEqual(code, 1)
                    self.assertEqual(errors.getvalue().splitlines()[0], "error: packages/A/Latin.swift is not UTF-8")
                    self.assertEqual(out.getvalue(), "packages/A/Plain.swift\n")
                    self.assertEqual((root / "packages/A/Latin.swift").read_bytes(), b"// caf\xe9\nimport TGUIKit\n")
                    self.assertEqual((root / "packages/A/Plain.swift").read_text(encoding="utf-8"), rewritten)


if __name__ == "__main__":
    unittest.main()
