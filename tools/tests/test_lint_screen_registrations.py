import contextlib
import importlib.machinery
import importlib.util
import io
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True

loader = importlib.machinery.SourceFileLoader("lint_screen_registrations", str(TOOLS / "lint-screen-registrations"))
spec = importlib.util.spec_from_loader("lint_screen_registrations", loader)
lint = importlib.util.module_from_spec(spec)
loader.exec_module(lint)

SCREENS = "packages/ToyUI/Sources/ToyUI/ToyScreens.swift"
SESSION = "packages/ToyUI/Sources/ToyUI/ToySession.swift"


class ScreenRegistryLintTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        (self.root / "tools").mkdir()
        subprocess.run(["git", "init", "-q", folder.name], check=True)
        self.catalog([{"name": "toy", "binding": "ToyUI.ToySession"}, {"name": "ui"}])
        self.write(SESSION, "final class ToySession: NSObject, LoomBoundLibrary {\n}\n")

    def write(self, path, text):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text)

    def catalog(self, entries):
        self.write(lint.CATALOG, json.dumps(entries))

    def run_lint(self, *arguments):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            status = lint.main(["--root", str(self.root), *arguments])
        return status, output.getvalue()

    def test_documents_and_bound_libraries_need_no_registration(self):
        self.write(SCREENS, 'let entry = LoomScreenRegistry.entry("toy.home")\n')
        self.assertEqual(self.run_lint("--ci")[0], 0)

    def test_any_registration_fails(self):
        self.write(SCREENS, 'LoomScreenRegistry.registerScreen("toy.home", bundle: .module) { _, _ in nil }\n')
        status, output = self.run_lint("--ci")
        self.assertEqual(status, 1)
        self.assertIn("ToyScreens.swift: 1 hand registration", output)

    def test_a_bound_class_can_be_found_by_name(self):
        for source in ("private final class ToySession: LoomBoundLibrary {\n}\n", "enum Toy {\n    final class ToySession: LoomBoundLibrary {\n    }\n}\n"):
            self.write(SESSION, source)
            self.assertEqual(self.run_lint("--ci")[0], 1)
        for source in ("@available(macOS 10.15, *)\npublic final class ToySession: LoomBoundLibrary {\n}\n", "package final class ToySession: LoomBoundLibrary {\n}\n",
                       "internal final class ToySession: LoomBoundLibrary {\n}\n", "final class ToySession: NSObject,\n    LoomBoundLibrary {\n}\n",
                       "final class ToySession: NSObject, // base\n    LoomBoundLibrary {\n}\n", "final class ToySession<Item: Hashable>: Base<(Item) -> Void>, LoomBoundLibrary {\n}\n",
                       "final class ToySession: Base<((Int) -> Void) -> Void>, LoomBoundLibrary {\n}\n"):
            with self.subTest(source=source):
                self.write(SESSION, source)
                self.assertEqual(self.run_lint("--ci")[0], 0)

    def test_a_class_match_stays_inside_its_inheritance_list(self):
        for source in ('let sample = """\nclass Example: Base\n"""\n', "/*\nclass Example: Base\n*/\n", "protocol Maker {\nfunc make(\nextension name: String\n)\n}\n"):
            with self.subTest(source=source):
                self.write(SESSION, source + "final class ToySession: LoomBoundLibrary {\n}\n")
                self.assertEqual(self.run_lint("--ci")[0], 0)
        for source in ("final class ToySession<Item>: Base\n    where Item: LoomBoundLibrary {\n}\n", "final class ToySession<Item: LoomBoundLibrary>: Base {\n}\n", "final class ToySession: Base, // LoomBoundLibrary\n    Other {\n}\n",
                       "final class ToySession: Base<\n    any LoomBoundLibrary\n> {\n}\n", "extension ToySession.Inner:\n    LoomBoundLibrary {\n}\n"):
            with self.subTest(source=source):
                self.write(SESSION, source)
                self.assertEqual(self.run_lint("--ci")[0], 1)

    def test_a_binding_must_name_a_bound_library_class(self):
        self.catalog([{"name": "toy", "binding": "ToyUI.Missing"}])
        status, output = self.run_lint("--ci")
        self.assertEqual(status, 1)
        self.assertIn("library toy is bound to ToyUI.Missing", output)

    def test_libraries_can_share_a_class_or_have_no_binding(self):
        entries = [{"name": "one", "binding": "ToyUI.ToySession"}, {"name": "two", "binding": "ToyUI.ToySession"},
                   {"name": "ui"}, {"name": "other", "binding": None}]
        for catalog in (entries, {"libraries": entries}):
            with self.subTest(catalog=catalog):
                self.catalog(catalog)
                self.assertEqual(self.run_lint("--ci"), (0, "0 hand registrations in 0 files\n"))

    def test_a_binding_must_be_a_nonempty_string_or_null(self):
        for binding in ("", False, True, 0, 1, [], ["ToyUI.ToySession"], {}, {"class": "ToyUI.ToySession"}):
            with self.subTest(binding=binding):
                self.catalog([{"name": "ui"}, {"name": "toy", "binding": binding}])
                self.assertEqual(self.run_lint("--ci"), (1, f"error: {lint.CATALOG} entry 2: binding must be a non-empty string or null\n"))

    def test_duplicate_library_names_are_rejected_even_without_a_binding(self):
        bound = {"name": "toy", "binding": "ToyUI.ToySession"}
        missing = {"name": "toy", "binding": "ToyUI.Missing"}
        for entries in ([missing, bound], [bound, missing], [bound, bound], [{"name": "toy"}, {"name": "toy", "binding": None}]):
            with self.subTest(entries=entries):
                self.catalog({"libraries": entries})
                self.assertEqual(self.run_lint("--ci"), (1, f"error: {lint.CATALOG} entry 2: duplicate library 'toy'\n"))

    def test_a_document_host_must_name_a_bound_library_class(self):
        document = "packages/ToyUI/Sources/ToyUI/Loom/toy.home.loom"
        self.write(document, 'meta host = "ToyUI.ToySession"\n')
        self.assertEqual(self.run_lint("--ci")[0], 0)
        self.write(document, 'meta host = "ToyUI.Missing"\n')
        self.assertIn("meta host names ToyUI.Missing", self.run_lint("--ci")[1])

    def test_a_broken_catalog_is_reported_without_a_traceback(self):
        for text, reason in (("[{", "is not valid JSON"), ('{"libraries": {}}', "expected a list of libraries"),
                             ('[{"binding": "ToyUI.ToySession"}]', "entry 1: needs a name"), ('["toy"]', "entry 1: needs a name")):
            with self.subTest(text=text):
                self.write(lint.CATALOG, text)
                status, output = self.run_lint("--ci")
                self.assertEqual(status, 1)
                self.assertTrue(output.startswith("error: " + lint.CATALOG), output)
                self.assertIn(reason, output)

    def test_a_root_that_is_not_a_checkout_is_reported_without_a_traceback(self):
        status, output = self.run_lint("--root", str(self.root / "missing"), "--ci")
        self.assertEqual(status, 1)
        self.assertTrue(output.startswith("error: git ls-files failed"), output)

    def test_comments_and_strings_are_masked_for_calls_and_bindings(self):
        self.write(SESSION, "/*\nfinal class ToySession: LoomBoundLibrary {\n}\n*/\n")
        self.assertEqual(self.run_lint("--ci")[0], 1)
        self.write(SESSION, "final class ToySession: LoomBoundLibrary {\n}\n")
        self.write(SCREENS, 'let note = "LoomScreenRegistry.registerScreen"\n// LoomScreenRegistry.register()\n')
        self.assertEqual(self.run_lint("--ci")[0], 0)
        self.write(SCREENS, 'LoomScreenRegistry /* split */ .registerScreen("toy")\n')
        self.assertEqual(self.run_lint("--ci")[0], 1)

    def test_bound_class_scope_is_independent_of_indentation(self):
        self.write(SESSION, "enum Outer {\nfinal class ToySession: LoomBoundLibrary {}\n}\n")
        self.assertEqual(self.run_lint("--ci")[0], 1)
        self.write(SESSION, "    final class ToySession: LoomBoundLibrary {}\n")
        self.assertEqual(self.run_lint("--ci")[0], 0)
        self.write(SESSION, '// {\nlet note = "{"\n    final class ToySession: LoomBoundLibrary {}\n')
        self.assertEqual(self.run_lint("--ci")[0], 0)

    def test_extension_does_not_expose_private_bound_class(self):
        for decl in ("private final class ToySession {}", "fileprivate final class ToySession {}"):
            with self.subTest(decl=decl):
                self.write(SESSION, f"{decl}\nextension ToySession: LoomBoundLibrary {{}}\n")
                self.assertEqual(self.run_lint("--ci")[0], 1)
        self.write(SESSION, "final class ToySession {}\n")
        self.write("packages/ToyUI/Sources/ToyUI/ToySession+Loom.swift", "extension ToySession: LoomBoundLibrary {}\n")
        self.assertEqual(self.run_lint("--ci")[0], 0)


if __name__ == "__main__":
    unittest.main()
