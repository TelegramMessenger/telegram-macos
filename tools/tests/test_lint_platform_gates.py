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

loader = importlib.machinery.SourceFileLoader("lint_platform_gates", str(TOOLS / "lint-platform-gates"))
lint = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
loader.exec_module(lint)

MAC = "packages/Feature/Sources/Feature/Mac.swift"
OTHER = "packages/Feature/Sources/Feature/Other.swift"


class LintPlatformGatesTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.root = self.directory.name
        subprocess.run(["git", "init", "-q", self.root], check=True)
        self.write(lint.BASELINE, json.dumps({"files_total": 0, "types_total": 0, "portables_total": 0, "files": [], "types": [], "portables": []}))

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

    def test_a_gated_function_and_gated_imports_pass(self):
        self.write(MAC, "import Foundation\n#if canImport(AppKit)\nimport AppKit\n#endif\nstruct A {\n#if os(macOS)\n    func a() {}\n#else\n    func a() {}\n#endif\n}\n")
        self.write(OTHER, "#if DEBUG\nstruct B {}\n#endif\n")
        self.assertEqual(self.run_lint("--ci")[0], 0)

    def test_a_whole_file_behind_a_gate_fails_wherever_its_imports_stand(self):
        for text in ("#if canImport(Darwin)\nimport Foundation\nstruct A {}\n#endif\n", "import Foundation\n// note\n#if !os(Linux)\nstruct A {}\n#endif\n",
                     "#if DEBUG && canImport(CoreGraphics)\nfunc a() {}\n#endif\n", "#if os(Windows)\nfunc a() {}\n#else\nfunc a() {}\n#endif\n"):
            self.write(MAC, text)
            code, output = self.run_lint("--ci")
            self.assertEqual(code, 1, text)
            self.assertIn(MAC + " stands whole", output)

    def test_imports_can_span_lines_outside_a_gate(self):
        for header in ("import // module\n Foundation", "@preconcurrency\nimport Foundation", "import struct\nFoundation.Date",
                       "import Foundation; import /* note\n*/ class Foundation.NSObject", "import`Foundation`",
                       "import Foundation\n; import Foundation", "import Foundation; // comment; let shared = 1"):
            with self.subTest(header=header):
                self.write(MAC, header + "\n#if os(macOS)\nstruct MacOnly {}\n#endif\n")
                code, output = self.run_lint("--ci")
                self.assertEqual(code, 1)
                self.assertIn(MAC + " stands whole", output)

    def test_a_shared_declaration_after_an_import_still_counts(self):
        self.write(MAC, "import Foundation; import struct Foundation.Date; struct Shared {}\n#if os(Linux)\nfunc work() {}\n#endif\n")
        self.assertEqual(self.run_lint("--ci")[0], 0)
        self.write(OTHER, "let other = 1\n#if os(Windows)\nstruct Shared {}\n#endif\n")
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 1)
        self.assertIn("Feature/Shared is defined twice", output)

    def test_a_type_defined_twice_with_a_gate_fails(self):
        self.write(MAC, "let shared = 1\n#if canImport(Metal)\npublic final class Picture {}\n#endif\n")
        self.write(OTHER, "struct Picture {}\nlet text = \"\"\"\n#if os(Linux)\nstruct Text {}\n#endif\n\"\"\"\nstruct Text {}\n")
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 1)
        self.assertIn("Feature/Picture is defined twice", output)
        self.assertNotIn("Feature/Text", output)

    def test_platform_packages_and_tests_are_not_counted(self):
        for path in ("packages/PlatformMac/Sources/A/A.swift", "packages/PlatformServices/Sources/A/A.swift", "packages/Feature/Tests/A/A.swift"):
            self.write(path, "#if os(macOS)\nstruct A {}\n#endif\n")
        self.assertEqual(self.run_lint("--ci")[0], 0)

    def test_a_new_file_in_a_portable_folder_fails_and_a_link_is_not_counted(self):
        self.write("packages/Feature/Sources/Feature/Portable/Step.swift", "struct Step {}\n")
        self.write("packages/Feature/Package.swift", "path: \"Sources/Feature/Portable\"\n")
        self.assertEqual(self.run_lint("--ci")[0], 0)
        lint.leaves_out_portable.cache_clear()
        self.write("packages/Feature/Package.swift", "exclude: [\"Portable\"]\n")
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 1)
        self.assertIn("Portable/Step.swift is new in a Portable folder", output)
        os.remove(os.path.join(self.root, "packages/Feature/Sources/Feature/Portable/Step.swift"))
        self.write("packages/PlatformMac/Sources/A/A.swift", "#if os(macOS)\nstruct A {}\n#endif\n")
        os.symlink("../../../PlatformMac/Sources/A/A.swift", os.path.join(self.root, "packages/Feature/Sources/Feature/Link.swift"))
        self.assertEqual(self.run_lint("--ci")[0], 0)

    def test_the_baseline_only_shrinks_and_an_exception_needs_a_reason(self):
        self.write(MAC, "#if os(macOS)\nstruct A {}\n#endif\n")
        self.assertEqual(self.run_lint("--update-baseline")[0], 1)
        self.write(lint.ALLOWLIST, json.dumps({"allow": [{"path": MAC, "reason": " "}]}))
        self.assertIn("one-line reason", self.run_lint("--ci")[1])
        self.write(lint.ALLOWLIST, json.dumps({"allow": [{"path": MAC, "reason": "a system class"}]}))
        self.assertEqual(self.run_lint("--ci")[0], 0)
        os.remove(os.path.join(self.root, lint.ALLOWLIST))
        self.write(lint.BASELINE, json.dumps({"files_total": 1, "types_total": 0, "portables_total": 0, "files": [MAC], "types": [], "portables": []}))
        self.assertEqual(self.run_lint("--ci")[0], 0)
        os.remove(os.path.join(self.root, MAC))
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        self.assertEqual(json.loads(Path(self.root, lint.BASELINE).read_text())["files"], [])

    def test_sparse_checkout_refuses_ci_and_baseline_update(self):
        self.write(MAC, "#if os(macOS)\nstruct MacOnly {}\n#endif\n")
        subprocess.run(["git", "-C", self.root, "add", "--", MAC], check=True)
        subprocess.run(["git", "-C", self.root, "update-index", "--skip-worktree", "--", MAC], check=True)
        Path(self.root, MAC).unlink()
        baseline = Path(self.root, lint.BASELINE)
        original = json.loads(baseline.read_text())
        original.update(files_total=1, files=[MAC])
        baseline.write_text(json.dumps(original) + "\n")
        recorded = baseline.read_bytes()

        for option in ("--ci", "--update-baseline"):
            with self.subTest(option=option):
                code, output = self.run_lint(option)
                self.assertEqual(code, 1)
                self.assertIn("sparse checkout", output)
                self.assertIn(MAC, output)
                self.assertEqual(baseline.read_bytes(), recorded)

        self.assertEqual(self.run_lint()[0], 0)
        self.write(MAC, "#if os(macOS)\nstruct MacOnly {}\n#endif\n")
        self.assertEqual(self.run_lint("--ci")[0], 0)
        self.assertEqual(self.run_lint("--update-baseline")[0], 0)
        self.assertEqual(json.loads(baseline.read_text()), original)

    def test_a_baseline_that_is_not_an_object_is_refused_and_kept(self):
        for text in ("[]", "null"):
            with self.subTest(text=text):
                self.write(lint.BASELINE, text)
                for args in (("--ci",), ("--update-baseline",)):
                    code, output = self.run_lint(*args)
                    self.assertEqual(code, 1)
                    self.assertEqual(output, f"error: {lint.BASELINE}: expected a JSON object\n")
                self.assertEqual(Path(self.root, lint.BASELINE).read_text(), text)

    def test_an_allowlist_that_is_not_an_object_is_refused(self):
        self.write(MAC, "#if os(macOS)\nstruct A {}\n#endif\n")
        for text in ("[]", "null", '"allow"', "7", json.dumps([{"path": MAC, "reason": "a system class"}])):
            with self.subTest(text=text):
                self.write(lint.ALLOWLIST, text)
                for args in (("--ci",), ("--allowed",), ("--update-baseline",)):
                    code, output = self.run_lint(*args)
                    self.assertEqual(code, 1)
                    self.assertEqual(output, f"error: {lint.ALLOWLIST}: expected {{\"allow\": [entries]}}\n")
        self.write(lint.ALLOWLIST, "{}")
        self.assertIn(MAC + " stands whole", self.run_lint("--ci")[1])

    def test_indented_gated_types_are_detected(self):
        self.write(MAC, "struct Shared {}\n#if os(Linux)\n    struct A {}\n#else\n    struct A {}\n#endif\n")
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 1)
        self.assertIn("Feature/A is defined twice", output)

    def test_nested_types_in_different_enclosing_types_do_not_collide(self):
        self.write(MAC, "struct B {\n#if os(Linux)\n    struct Item {}\n#endif\n}\nstruct C {\n    struct Item {}\n}\n")
        self.assertEqual(self.run_lint("--ci")[0], 0)

    def test_nested_types_duplicated_in_same_extension_or_type_fail(self):
        self.write(MAC, "struct Host {}\nextension Host {\n#if os(Linux)\n    struct Item {}\n#elseif os(Windows)\n    struct Item {}\n#endif\n}\n")
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 1)
        self.assertIn("Feature/Host.Item is defined twice", output)

    def test_same_type_name_in_different_targets_or_private_files_do_not_collide(self):
        self.write("packages/Multi/Sources/TargetA/A.swift", "let a = 1\n#if os(Linux)\nstruct Worker {}\n#endif\n")
        self.write("packages/Multi/Sources/TargetB/B.swift", "struct Worker {}\n")
        self.write(MAC, "let x = 1\n#if os(Linux)\nprivate struct Helper {}\n#endif\n")
        self.write(OTHER, "private struct Helper {}\n")
        self.assertEqual(self.run_lint("--ci")[0], 0)

    def test_one_type_per_system_in_two_files_or_targets_is_a_second_version(self):
        self.write(MAC, "let x = 1\n#if os(Linux)\nprivate struct Helper {}\n#endif\n")
        self.write(OTHER, "let y = 1\n#if os(macOS)\nprivate struct Helper {}\n#endif\n")
        self.write("packages/Multi/Sources/TargetA/A.swift", "let a = 1\n#if os(Linux)\nstruct Worker {}\n#endif\n")
        self.write("packages/Multi/Sources/TargetB/B.swift", "let b = 1\n#if os(macOS)\nstruct Worker {}\n#endif\n")
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 1)
        self.assertIn("Feature/Helper is defined twice", output)
        self.assertIn("Multi/Worker is defined twice", output)

    def test_a_header_split_between_systems_keeps_the_count_of_braces(self):
        for header in ("class V: %s {", "func run(_ v: %s) {"):
            split = "#if os(Linux)\n" + header % "X" + "\n#else\n" + header % "Y" + "\n#endif\n}\n"
            self.write(MAC, split + "#if os(Linux)\nstruct W {}\n#else\nstruct W {}\n#endif\n")
            code, output = self.run_lint("--ci")
            self.assertEqual(code, 1)
            self.assertIn("Feature/W is defined twice", output)

    def test_members_of_a_class_are_not_types(self):
        members = "    class func make() {}\n    class var shared: Int { 0 }\n    public class override func close() {}\n"
        self.write(MAC, "class K {\n#if os(Linux)\n" + members + "#else\n" + members + "#endif\n}\n")
        self.assertEqual(self.run_lint("--ci")[0], 0)

    def test_local_types_inside_functions_are_not_module_duplicates(self):
        self.write(MAC, "struct Holder {\n    func run() {\n#if os(Linux)\n        struct Temp {}\n#endif\n    }\n    func other() {\n        struct Temp {}\n    }\n}\n")
        self.assertEqual(self.run_lint("--ci")[0], 0)

    def test_unrelated_private_type_does_not_hide_gated_duplicates(self):
        self.write(MAC, "let x0 = 0\n#if os(Linux)\nprivate struct Helper {}\n#endif\n")
        self.write(OTHER, "let x1 = 0\n#if os(macOS)\nprivate struct Helper {}\n#endif\n")
        self.assertIn("Feature/Helper is defined twice", self.run_lint("--ci")[1])
        self.write("packages/Feature/Sources/Feature/Shared.swift", "private struct Helper {}\n")
        code, output = self.run_lint("--ci")
        self.assertEqual(code, 1)
        self.assertIn("Feature/Helper is defined twice", output)

    def test_portable_name_and_dependency_are_not_exclusions(self):
        for manifest, expected in (
            ('let package = Package(name: "Portable", targets: [.target(name: "Feature")])\n', False),
            ('.target(name: "Feature", dependencies: ["Portable"])\n', False),
            ('// exclude: ["Portable"]\n', False),
            ('exclude: ["Portable"]\n', True),
            ('exclude: [\n    "Other",\n    "Portable",\n]\n', True),
            ('exclude: portableOnly ? [] : ["Portable"])\n', True),
            ('exclude: isMac ? ["Portable"] : [])\n', True),
            ('let nativeExclusions = isPortable ? [] : ["Portable"]\n.target(name: "Feature", exclude: nativeExclusions)\n', True),
            ('exclude: ["Portable/Step.swift"])\n', False),
        ):
            with self.subTest(manifest=manifest):
                lint.leaves_out_portable.cache_clear()
                self.write("packages/Feature/Package.swift", manifest)
                self.assertEqual(lint.leaves_out_portable(self.root, "Feature"), expected)


if __name__ == "__main__":
    unittest.main()
