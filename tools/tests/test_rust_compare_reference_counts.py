import contextlib
import io
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
CRATES = ("html-widgets", "installed-fonts", "video-message", "windows-capture-devices")
RECORDERS = {"installed-fonts", "windows-capture-devices"}
SENTINEL = b"last verified recording\n"


class ReferenceCountComparisonTests(unittest.TestCase):
    def run_comparison(self, crate, fault):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            path = root / "rust" / crate / "compare.py"
            record = path.parent / "tests" / "swift.txt"
            record.parent.mkdir(parents=True)
            record.write_bytes(SENTINEL)
            shutil.copyfile(ROOT / "rust" / crate / "compare.py", path)
            read_text = Path.read_text
            reference_outputs = {}
            if crate == "windows-capture-devices":
                revision = "59170cffc1eee42ccfd388cbb81497b1f7707829"
                reference_path = "packages/PlatformServices/Sources/PlatformWindows/WindowsRegistryCaptureSource.swift"
                reference_outputs[f"{revision}:{reference_path}"] = subprocess.check_output(
                    ["git", "show", f"{revision}:{reference_path}"], cwd=ROOT, text=True
                )
            elif crate == "installed-fonts":
                revision = "fe6ffa648fc4c6c143f9b92da7659f16a729c3c7"
                for name in ("PlatformFonts", "PlatformPDF", "InstalledFonts", "PlatformInstalledFonts"):
                    reference_path = f"packages/PlatformServices/Sources/PlatformServices/{name}.swift"
                    reference_outputs[f"{revision}:{reference_path}"] = subprocess.check_output(
                        ["git", "show", f"{revision}:{reference_path}"], cwd=ROOT, text=True
                    )
            calls = 0

            def source_text(file, *args, **kwargs):
                if file.is_relative_to(root / "packages"):
                    file = ROOT / file.relative_to(root)
                return read_text(file, *args, **kwargs)

            def output(args, **kwargs):
                nonlocal calls
                if args[0] == "git":
                    self.assertEqual(args[:2], ["git", "show"])
                    return reference_outputs[args[2]]
                calls += 1
                side = "swift" if calls == 1 else "rust"
                count = 200000
                if fault == "both-short" or fault == side + "-short":
                    count -= 1
                elif fault == "both-extra" or fault == side + "-extra":
                    count += 1
                answer = b"answer\n" * count
                if fault == "mismatch" and side == "rust":
                    answer = b"changed\n" + answer[len(b"answer\n"):]
                return answer.decode() if kwargs.get("text") else answer

            code = 0
            with (
                patch.object(sys, "argv", [str(path), "--record"]),
                patch.object(Path, "read_text", source_text),
                patch.object(subprocess, "run", return_value=subprocess.CompletedProcess([], 0)),
                patch.object(subprocess, "check_call", return_value=0),
                patch.object(subprocess, "check_output", side_effect=output),
                contextlib.redirect_stdout(io.StringIO()),
            ):
                try:
                    runpy.run_path(str(path), run_name="__main__")
                except (SystemExit, AssertionError, IndexError) as error:
                    code = getattr(error, "code", 1)
            self.assertEqual(calls, 2)
            return code, record.read_bytes().replace(b"\r\n", b"\n")

    def test_exact_counts_succeed_and_only_recorders_replace_the_record(self):
        for crate in CRATES:
            with self.subTest(crate=crate):
                code, record = self.run_comparison(crate, "")
                self.assertEqual(code, 0)
                if crate in RECORDERS:
                    self.assertNotEqual(record, SENTINEL)
                    self.assertTrue(record)
                else:
                    self.assertEqual(record, SENTINEL)

    def test_incomplete_or_extra_replies_cannot_succeed_or_replace_the_record(self):
        for crate in CRATES:
            for fault in ("mismatch", "swift-short", "rust-short", "swift-extra", "rust-extra", "both-short", "both-extra"):
                with self.subTest(crate=crate, fault=fault):
                    code, record = self.run_comparison(crate, fault)
                    self.assertNotEqual(code, 0)
                    self.assertEqual(record, SENTINEL)


if __name__ == "__main__":
    unittest.main()
