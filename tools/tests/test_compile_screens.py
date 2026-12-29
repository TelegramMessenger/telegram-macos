import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[1] / "loom"


@unittest.skipIf(os.name == "nt", "the launcher fixture uses POSIX paths and bash")
class CompileScreens(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix="screen folders ")
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name).resolve()
        self.script = self.root / "tools/loom/compile-screens.sh"
        self.script.parent.mkdir(parents=True)
        for name in ("compile-screens.sh", "require-engine.sh"):
            shutil.copyfile(TOOLS / name, self.script.parent / name)
        self.packages = self.root / "packages"
        (self.packages / "LoomTelegram").mkdir(parents=True)
        (self.packages / "Loom").mkdir()
        (self.packages / "Loom/Package.swift").touch()
        self.output = self.root / "compiled screens"
        self.sources = ["First/Sources/Loom", "Second/Sources/With Space/Loom", "Third/Sources/Last/Loom"]

    def compile(self, tool):
        return subprocess.run(["bash", self.script, self.output], env=dict(os.environ, LOOM_SCREENS=str(tool)),
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)

    def test_one_invocation_in_folder_order(self):
        tool = self.root / "record arguments"
        tool.write_text('#!/bin/bash\nprintf "%s\\n" "$@"\nexit 1\n', encoding="utf-8")
        tool.chmod(0o755)
        self.assertEqual(self.compile(tool).returncode, 0)
        expected = ["--batch"]
        for path in self.sources:
            (self.packages / path).mkdir(parents=True)
            expected.extend([self.packages / path, self.output / path, self.output / ".cache" / path.replace("/", "_")])
        result = self.compile(tool)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout.splitlines(), list(map(str, expected)))

    def test_batches_keep_folder_order_and_earlier_failures(self):
        tool = self.root / "record batches"
        tool.write_text('#!/bin/bash\nprintf "%s\\n" "$@"\nif [[ "$2" == */Folder00/* ]]; then exit 1; fi\n', encoding="utf-8")
        tool.chmod(0o755)
        paths = [self.packages / f"Folder{i:02}/Sources/Loom" for i in range(12)]
        for path in paths:
            path.mkdir(parents=True)
        result = self.compile(tool)
        self.assertEqual(result.returncode, 1)
        groups = result.stdout.split("--batch\n")[1:]
        self.assertEqual(len(groups), 3)
        self.assertTrue(all(len(group.splitlines()) == 12 for group in groups))
        self.assertEqual([line for group in groups for line in group.splitlines()[::3]], list(map(str, paths)))

    @unittest.skipUnless(os.environ.get("LOOM_SCREENS"), "set LOOM_SCREENS to a built loom-screens")
    def test_same_import_in_separate_folders_rebuilds_only_its_own_screen(self):
        tool = Path(os.environ["LOOM_SCREENS"]).resolve()
        for index, path in enumerate(self.sources):
            folder = self.packages / path
            (folder / "shared").mkdir(parents=True)
            (folder / "shared/title.loom").write_text(f'func titleText() = "{index}"\n', encoding="utf-8")
            (folder / "screen.loom").write_text('import "./shared/title.loom"\nText(titleText())', encoding="utf-8")
        result = self.compile(tool)
        self.assertEqual(result.returncode, 0, result.stdout)
        binaries = [self.output / path / "screen.loomb" for path in self.sources]
        before = [path.read_bytes() for path in binaries]
        self.assertEqual(len(set(before)), len(binaries))
        (self.packages / self.sources[1] / "shared/title.loom").write_text('func titleText() = "changed"\n', encoding="utf-8")
        result = self.compile(tool)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(result.stdout.count("compiled 0 of 1"), 2)
        self.assertEqual([path.read_bytes() != old for path, old in zip(binaries, before)], [False, True, False])

    @unittest.skipUnless(os.environ.get("LOOM_SCREENS"), "set LOOM_SCREENS to a built loom-screens")
    def test_reused_output_has_no_earlier_examples_after_a_failure(self):
        tool = Path(os.environ["LOOM_SCREENS"]).resolve()
        first, second = [self.packages / path for path in self.sources[:2]]
        for folder, text in ((first, 'Text("ok")'), (second, "Text(")):
            folder.mkdir(parents=True)
            (folder / "screen.loom").write_text(text, encoding="utf-8")
        result = subprocess.run([tool, "--batch", first, self.output, self.root / "cache1",
                                 second, self.output, self.root / "cache2"], capture_output=True, text=True)
        self.assertEqual(result.returncode, 1)
        self.assertIn("compiled 1 of 1", result.stdout)
        self.assertIn(self.sources[1] + "/screen.loom", result.stderr)
        self.assertFalse((self.output / "screen-examples.json").exists())

    @unittest.skipUnless(os.environ.get("LOOM_SCREENS"), "set LOOM_SCREENS to a built loom-screens")
    def test_failure_does_not_stop_later_folders(self):
        tool = Path(os.environ["LOOM_SCREENS"]).resolve()
        first, middle, last = self.sources
        for path in self.sources:
            folder = self.packages / path
            folder.mkdir(parents=True)
            (folder / "screen.loom").write_text('Text("ok")' if path != middle else 'Text(', encoding="utf-8")
        result = self.compile(tool)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertLess(result.stdout.index(first), result.stdout.index(middle))
        self.assertLess(result.stdout.index(middle), result.stdout.index(last))
        for path in (first, last):
            self.assertTrue((self.output / path / "screen.loomb").is_file())
            examples = json.loads((self.output / path / "screen-examples.json").read_bytes())
            self.assertEqual(examples["target"], Path(path).parent.name)
        self.assertFalse((self.output / middle / "screen-examples.json").exists())
        (self.packages / middle / "screen.loom").write_text('Text("fixed")', encoding="utf-8")
        result = self.compile(tool)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(result.stdout.count("compiled 0 of 1"), 2)
        self.assertIn("compiled 1 of 1", result.stdout)


if __name__ == "__main__":
    unittest.main()
