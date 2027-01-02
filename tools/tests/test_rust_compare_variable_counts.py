import contextlib
import io
import json
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
CRATES = ("app-manifest", "plugin-rules", "table-editing")
SENTINEL = b"last verified recording\n"


class VariableCountComparisonTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        files = [
            "LoomApps/Sources/LoomAppsCore/LoomAppManifest.swift",
            "LoomApps/Sources/LoomAppsCore/LoomAppWire.swift",
            "LoomCompilerXPC/Sources/LoomCompilerXPC/LoomSandboxEffects.swift",
            *(f"LoomPlugins/Sources/LoomPluginsCore/Plugin{name}.swift" for name in (
                "Links", "Payments", "Context", "UpdateSource", "Limits", "OverlayProfile", "DocumentRules",
            )),
        ]
        cls.reference = {}
        for file in files:
            ref = f"0afd1f9b01:packages/{file}"
            cls.reference[ref] = subprocess.check_output(["git", "show", ref], cwd=ROOT, encoding="utf-8")

    def run_comparison(self, crate, fault, cases=8):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            path = root / "rust" / crate / "compare.py"
            record = path.parent / "tests" / "swift.txt"
            record.parent.mkdir(parents=True)
            record.write_bytes(SENTINEL)
            shutil.copyfile(ROOT / "rust" / crate / "compare.py", path)
            read_text = Path.read_text
            replies = builds = 0

            def source_text(file, *args, **kwargs):
                if file.is_relative_to(root / "packages"):
                    self.assertNotEqual(crate, "plugin-rules", "expected a pinned Swift source")
                    file = ROOT / file.relative_to(root)
                return read_text(file, *args, **kwargs)

            def answer(data, as_text):
                nonlocal replies
                replies += 1
                side = "swift" if replies == 1 else "rust"
                count = len(data.splitlines())
                if fault == "both-short" or fault == side + "-short":
                    count -= 1
                elif fault == "both-extra" or fault == side + "-extra":
                    count += 1
                result = b"answer\n" * count
                if fault == "mismatch" and side == "rust":
                    result = b"changed\n" + result[len(b"answer\n"):]
                return result.decode() if as_text else result

            def output(args, **kwargs):
                if args[0] == "git":
                    self.assertEqual(args[:2], ["git", "show"])
                    return self.reference[args[2]]
                if args[:2] == ["cargo", "metadata"]:
                    return json.dumps({"target_directory": str(root / "target")}).encode()
                return answer(kwargs["input"], kwargs.get("text", False))

            def run(args, **kwargs):
                nonlocal builds
                if "input" in kwargs:
                    return subprocess.CompletedProcess(args, 0, answer(kwargs["input"], kwargs.get("text", False)))
                builds += 1
                return subprocess.CompletedProcess(args, 0)

            argv = [str(path), "--record"]
            if crate == "plugin-rules":
                argv.append("--sample")
            elif crate == "table-editing":
                argv = [str(path), str(root / "out"), "--cases", str(cases), "--record", str(record)]
            code = 0
            with (
                patch.object(sys, "argv", argv),
                patch.object(Path, "read_text", source_text),
                patch.object(subprocess, "run", side_effect=run),
                patch.object(subprocess, "check_output", side_effect=output),
                contextlib.redirect_stdout(io.StringIO()),
                contextlib.redirect_stderr(io.StringIO()),
            ):
                try:
                    runpy.run_path(str(path), run_name="__main__")
                except (SystemExit, AssertionError) as error:
                    code = getattr(error, "code", 1)
            return code, replies, builds, record.read_bytes().replace(b"\r\n", b"\n")

    def test_exact_counts_replace_the_record(self):
        for crate in CRATES:
            with self.subTest(crate=crate):
                code, replies, _, record = self.run_comparison(crate, "")
                self.assertEqual(replies, 2)
                self.assertEqual(code, 0)
                self.assertNotEqual(record, SENTINEL)
                self.assertTrue(record)

    def test_bad_verdicts_preserve_previous_record(self):
        for crate in CRATES:
            for fault in ("mismatch", "swift-short", "rust-short", "swift-extra", "rust-extra", "both-short", "both-extra"):
                with self.subTest(crate=crate, fault=fault):
                    code, replies, _, record = self.run_comparison(crate, fault)
                    self.assertEqual(replies, 2)
                    self.assertNotEqual(code, 0)
                    self.assertEqual(record, SENTINEL)

    def test_nonpositive_table_counts_are_rejected_before_build(self):
        for count in (0, -1):
            with self.subTest(count=count):
                code, replies, builds, record = self.run_comparison("table-editing", "", count)
                self.assertNotEqual(code, 0)
                self.assertEqual(replies, 0)
                self.assertEqual(builds, 0)
                self.assertEqual(record, SENTINEL)


if __name__ == "__main__":
    unittest.main()
