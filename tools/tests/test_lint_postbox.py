import contextlib
import importlib.machinery
import importlib.util
import io
import json
import subprocess
import tempfile
import unittest
from pathlib import Path

loader = importlib.machinery.SourceFileLoader("lint_postbox", str(Path(__file__).resolve().parents[1] / "lint-postbox"))
lint = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
loader.exec_module(lint)


class PostboxTests(unittest.TestCase):
    def test_only_real_imports_reach_the_unit_counts(self):
        imports = [
            "\ufeffimport Postbox",
            "/* license */ import Postbox",
            "import/* module */Postbox",
            "import // explanation\n  Postbox",
            "@_spi(Test) import struct\nPostbox.PeerId",
            "public import /* outer /* inner */ */ class `Postbox`.Peer",
            "import Foundation; import `Postbox`",
            "#if os(Windows)\nimport Postbox\n#endif",
            'let example = "import Postbox"\nimport Postbox',
            "import`Postbox`",
            "@_spi(Test)import Postbox",
        ]
        examples = [
            "// example; import Postbox",
            "/* outer /* nested */\nimport Postbox\n*/",
            'let example = "a; import Postbox"',
            'let example = #"""\nimport Postbox\n"""#',
            'let example = #/; import Postbox/#',
            'let pattern = /a; import Postbox users/',
            'let pattern = /a; import Postbox; rest/',
            "import struct TelegramCore.Postbox",
            "import PostboxTests",
            "import `PostboxTests`",
            "importPostbox",
            "import classPostbox",
        ]
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            subprocess.run(["git", "init", "-q", name], check=True)
            folder = root / "packages/A/Tests/ATests"
            folder.mkdir(parents=True)
            for index, text in enumerate(imports + examples):
                (folder / f"case{index}.swift").write_text(text + "\n", encoding="utf-8")
            expected = sorted(f"packages/A/Tests/ATests/case{i}.swift" for i in range(len(imports)))
            self.assertEqual(lint.importing(root), {"packages/A:tests": expected})

    def test_every_form_of_the_import_counts_and_other_modules_do_not(self):
        for text in ("import Postbox", "import Foundation; import Postbox", "@testable import Postbox", "import struct Postbox.PeerId", "  internal import Postbox"):
            self.assertTrue(lint.imports_postbox("import A\n" + text + "\n"), text)
        for text in ("import PostboxRust", "// import Postbox", 'let a = "import Postbox"', "import TelegramCore"):
            self.assertFalse(lint.imports_postbox(text), text)

    def test_a_unit_may_only_lose_imports(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            subprocess.run(["git", "init", "-q", name], check=True)
            files = [root / path for path in ("packages/A/Sources/A/a.swift", "packages/A/Tests/ATests/b.swift", "packages/B/Sources/B/c.swift")]
            for file in files:
                file.parent.mkdir(parents=True)
                file.write_text("import Postbox\n")
            baseline = root / "tools/lint-postbox.baseline.json"
            baseline.parent.mkdir()
            baseline.write_text(json.dumps({"packages/A": 2, "packages/A:tests": 1, "packages/C": 4}))

            def run(*arguments):
                with contextlib.redirect_stdout(io.StringIO()):
                    return lint.main(list(arguments), root)

            self.assertEqual(run("--ci"), 1)
            files[2].write_text("import TelegramCore\n")
            self.assertEqual(run("--ci"), 0)
            self.assertEqual(run("--update-baseline"), 0)
            self.assertEqual(json.loads(baseline.read_text()), {"packages/A": 1, "packages/A:tests": 1})


if __name__ == "__main__":
    unittest.main()
