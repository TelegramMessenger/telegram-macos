import importlib.machinery
import importlib.util
import tempfile
import unittest
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[1]
loader = importlib.machinery.SourceFileLoader("test_linux_parsers_tool", str(TOOLS / "test-linux-parsers"))
spec = importlib.util.spec_from_loader(loader.name, loader)
tool = importlib.util.module_from_spec(spec)
loader.exec_module(tool)

MAC = {"platformNames": ["macos"]}
WINDOWS = {"platformNames": ["windows"]}


def target(name, *dependencies, kind="regular"):
    return {"name": name, "type": kind, "dependencies": list(dependencies)}


class ClosureTests(unittest.TestCase):
    def test_follows_dependencies_of_the_platform_only(self):
        manifest = {"name": "Demo", "targets": [
            target("CoreTests", {"byName": ["Core", None]}, {"target": ["Server", MAC]}, kind="test"),
            target("Core", {"product": ["Payload", "Loom", None, None]}, {"product": ["Transport", "Loom", None, MAC]}, {"byName": ["Native", None]}, {"target": ["Pipe", WINDOWS]}),
            target("Native"), target("Pipe"), target("Server", {"product": ["Mac", "MacPackage", None, None]}),
        ]}
        self.assertEqual(tool.closure(manifest, "CoreTests", "linux"), (["Core", "CoreTests", "Native"], ["Payload"], ["Loom"]))
        self.assertEqual(tool.closure(manifest, "CoreTests", "windows"), (["Core", "CoreTests", "Native", "Pipe"], ["Payload"], ["Loom"]))
        for suite in ["Core", "Missing"]:
            with self.assertRaises(SystemExit):
                tool.closure(manifest, suite, "linux")

    def test_manifest_keeps_the_original_text(self):
        text = tool.portable_manifest("let package = 1\n", ["A"], [], ["Loom"])
        self.assertTrue(text.startswith("let package = 1\n"))
        self.assertIn('let portableTargets: Set<String> = ["A"]', text)

    def test_manifest_preserves_unicode_names_in_swift_strings(self):
        text = tool.portable_manifest("", ["Prüfung"], ["画像"], ["Данные"])
        self.assertIn('let portableTargets: Set<String> = ["Prüfung"]', text)
        self.assertIn('let portableProducts: Set<String> = ["画像"]', text)
        self.assertIn('let portablePackages: Set<String> = ["Данные"]', text)

    def test_manifest_can_read_dependency_kinds(self):
        for version, expected in [("5.5", "5.6"), ("5.6", "5.6"), ("5.9", "5.9"), ("5.10", "5.10")]:
            text = tool.portable_manifest(f"// swift-tools-version:{version}\n", [], [], [])
            self.assertTrue(text.startswith(f"// swift-tools-version:{expected}\n"), version)


class ReportTests(unittest.TestCase):
    def test_counts_only_executed_tests(self):
        with tempfile.TemporaryDirectory() as folder:
            report = Path(folder, "report.xml")
            self.assertEqual(tool.executed(report), 0)
            report.write_text("<testsuites><testsuite/></testsuites>")
            self.assertEqual(tool.executed(report), 0)
            report.write_text('<testsuites><testsuite><testcase name="a"/><testcase name="b"><skipped/></testcase></testsuite></testsuites>')
            self.assertEqual(tool.executed(report), 1)

    def test_counts_swift_testing_with_or_without_xctest(self):
        with tempfile.TemporaryDirectory() as folder:
            report = Path(folder, "WidgetEngineCoreTests.xml")
            swift = Path(folder, "WidgetEngineCoreTests-swift-testing.xml")
            swift.write_text('<testsuite><testcase name="first()"/><testcase name="second()"><skipped/></testcase></testsuite>')
            self.assertEqual(tool.executed(report), 1)
            report.write_text('<testsuite><testcase name="testThird"/></testsuite>')
            self.assertEqual(tool.executed(report), 2)


class SuiteTests(unittest.TestCase):
    def test_listed_suites_and_submodules_exist(self):
        modules = (tool.ROOT / ".gitmodules").read_text()
        for entry in tool.SUITES:
            self.assertIn(f'"{entry["suite"]}"', (tool.ROOT / "packages" / entry["package"] / "Package.swift").read_text())
            for path in entry["submodules"]:
                self.assertIn(f"path = {path}\n", modules)


if __name__ == "__main__":
    unittest.main()
