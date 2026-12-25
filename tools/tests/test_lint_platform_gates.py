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


if __name__ == "__main__":
    unittest.main()
