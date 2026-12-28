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
    def test_every_form_of_the_import_counts_and_other_modules_do_not(self):
        for text in ("import Postbox", "import Foundation; import Postbox", "@testable import Postbox", "import struct Postbox.PeerId", "  internal import Postbox"):
            self.assertTrue(lint.IMPORT.search("import A\n" + text + "\n"), text)
        for text in ("import PostboxRust", "// import Postbox", 'let a = "import Postbox"', "import TelegramCore"):
            self.assertFalse(lint.IMPORT.search(text), text)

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
