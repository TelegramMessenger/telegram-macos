import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TOOL = Path(__file__).resolve().parents[1] / "lint-modal-progress"


class ModalProgressTests(unittest.TestCase):
    def lint(self, sources):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(["git", "init", "-q"], cwd=root, check=True)
            for name, source in sources.items():
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(source, encoding="utf-8")
            result = subprocess.run([sys.executable, "-B", TOOL, "--root", root, "--json"], capture_output=True, encoding="utf-8")
            self.assertEqual(result.stderr, "")
            return result.returncode, [(use["path"], use["pattern"], use["line"]) for use in json.loads(result.stdout)["uses"]]

    def test_wrapped_and_single_line_uses_fail(self):
        path = "packages/Demo/Sources/Demo/Demo.swift"
        code, uses = self.lint({path: (
            "func start() {\n"
            "    ProgressModalExternal\n        .presentProgress(1)\n"
            "    ProgressModalExternal.\n        presentProgress(2)\n"
            "    ProgressModalExternal.presentProgress(3)\n"
            "    showModalProgress(signal)\n"
            "}\n"
        )})
        self.assertEqual(code, 1)
        self.assertEqual(uses, [(path, "ProgressModalExternal.presentProgress", line) for line in (2, 4, 6)]
                         + [(path, "showModalProgress", 7)])

    def test_unrelated_calls_and_tests_pass(self):
        code, uses = self.lint({
            "packages/Demo/Sources/Demo/Demo.swift": "Toast\n    .presentProgress(1)\nwithProgress { }\n",
            "packages/Demo/Tests/DemoTests/DemoTests.swift": "ProgressModalExternal\n    .presentProgress(1)\n",
        })
        self.assertEqual((code, uses), (0, []))

    def test_ignore_swift_literal(self):
        code, uses = self.lint({
            "packages/Demo/Sources/Demo/Demo.swift": 'let s = "showModalProgress"\n// showModalProgress()\n',
        })
        self.assertEqual((code, uses), (0, []))

    def test_loom_comments_and_strings_are_not_modal_progress(self):
        path = "packages/Feature/Sources/Feature/Loom/screen.loom"
        code, uses = self.lint({path: (
            'component Explanation() {\n'
            '    // ui.progress()\n'
            '    /* ui.progress() */\n'
            '    Text("ui.progress")\n'
            '    Text("""\nui.progress\n""")\n'
            r'    Text("ui \(label) . progress")' '\n'
            '}\n'
        )})
        self.assertEqual((code, uses), (0, []))

    def test_loom_progress_reports_exact_lines_in_code_and_interpolation(self):
        path = "packages/Feature/Sources/Feature/Loom/screen.loom"
        code, uses = self.lint({path: (
            'component Example() {\n'
            '    Button("Run").onTap { ui.progress() }\n'
            '    Button("Run").onTap { ui /* note */ . progress() }\n'
            '    Button("Run").onTap { ui\n'
            '        .progress() }\n'
            r'    Text("\(ui . progress())")' '\n'
            '    Text("ui".progress)\n'
            '}\n'
        )})
        self.assertEqual((code, uses), (1, [(path, "ui.progress", line) for line in (2, 3, 4, 6)]))

    def test_member_after_comment(self):
        path = "packages/Demo/Sources/Demo/Demo.swift"
        code, uses = self.lint({
            path: "ProgressModalExternal /* note */ .presentProgress()\n",
        })
        self.assertEqual((code, uses), (1, [(path, "ProgressModalExternal.presentProgress", 1)]))


if __name__ == "__main__":
    unittest.main()
