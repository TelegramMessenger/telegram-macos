import contextlib
import io
import os
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
SENTINEL = b"last verified answers\n"


class LineReplyTests(unittest.TestCase):
    def exercise(self, name, fault, count=4, jobs=2):
        previous = Path.cwd()
        try:
            with tempfile.TemporaryDirectory() as temporary:
                root = Path(temporary)
                path = root / "rust" / name / "compare.py"
                record = path.parent / "tests/swift.txt"
                record.parent.mkdir(parents=True)
                record.write_bytes(SENTINEL)
                shutil.copyfile(ROOT / "rust" / name / "compare.py", path)
                source = root / "packages/TelegramLinks/Sources/TelegramLinks"
                source.mkdir(parents=True)
                for file in ("BotInviteLink", "ContactTokenLink", "InAppSettingsSection", "LinkFields", "LinkParsing", "ParsedInAppLink", "TelegramHosts", "URLHelpers", "WallpaperLink"):
                    (source / (file + ".swift")).write_text("")
                for filename in ("Strings/Sources/ColorLiterals/HexColorLiteral.swift", "TelegramRust/Sources/TelegramRust/TelegramRust.swift", "InputView/Sources/ChatInputText/Portable/DateExtraction.swift", "InputView/Sources/ChatInputText/Portable/DateWithTime.swift"):
                    target = root / "packages" / filename
                    target.parent.mkdir(parents=True, exist_ok=True)
                    target.write_text("")
                stages = []

                def response(n, side, line):
                    if fault == "both-extra" or fault == side + "-extra": n += 1
                    if fault == "both-short" or fault == side + "-short": n -= 1
                    text = (line + "\n") * max(0, n)
                    if fault == "bad-terminator": text = text[:-1] + "garbage"
                    return text

                def check_output(args, **kwargs):
                    if args[0] == "git": return ""
                    side = "swift" if Path(args[0]).name == "main" else "rust"
                    stages.append(side)
                    count = len(kwargs["input"].splitlines())
                    return response(count, side, "input|test => answer" if side == "swift" else "answer")

                def run(args, **kwargs):
                    binary = Path(args[0]).name
                    if binary in ("swiftc", "cargo"):
                        stages.append("build")
                        return subprocess.CompletedProcess(args, 0)
                    side = "swift" if binary in ("events", "old.run") else "rust"
                    stages.append(side)
                    incoming = kwargs["input"]
                    text = response(len(incoming.splitlines()), side, "answer")
                    return subprocess.CompletedProcess(args, 0, text if name == "event-streams" else text.encode())

                argv = [str(path)]
                if name == "link-parts": argv += [str(root / "out"), str(root / "library"), "--count", str(count), "--jobs", str(jobs)]
                elif name == "event-streams": argv += ["--cases", str(count), "--record"]
                else: argv += ["--record"]
                code = 0
                with patch.object(sys, "argv", argv), patch.object(subprocess, "run", side_effect=run), patch.object(subprocess, "check_output", side_effect=check_output), contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                    try:
                        if name == "event-streams":
                            main = runpy.run_path(str(path))["main"]
                            def build(folder):
                                stages.append("build")
                                return folder / "events", folder / "compare"
                            with patch.dict(main.__globals__, {"build": build}): main()
                        else: runpy.run_path(str(path), run_name="__main__")
                    except SystemExit as error: code = error.code
                    except (AssertionError, IndexError, ZeroDivisionError, ValueError) as error: code = type(error).__name__
                return code, stages, record.read_bytes()
        finally:
            os.chdir(previous)

    def test_complete_replies(self):
        for name in ("event-streams", "link-parts", "text-dates"):
            with self.subTest(name=name):
                code, stages, record = self.exercise(name, "")
                self.assertEqual(code, 0)
                self.assertIn("swift", stages)
                self.assertIn("rust", stages)
                if name != "link-parts": self.assertNotEqual(record, SENTINEL)

    def test_wrong_counts_preserve_records(self):
        for name in ("event-streams", "link-parts", "text-dates"):
            for fault in ("both-short", "both-extra", "swift-extra", "rust-extra"):
                with self.subTest(name=name, fault=fault):
                    code, stages, record = self.exercise(name, fault)
                    self.assertNotEqual(code, 0)
                    self.assertEqual(record, SENTINEL)
        code, stages, _ = self.exercise("link-parts", "bad-terminator")
        self.assertNotEqual(code, 0)

    def test_event_reference_substitution_fails_before_build(self):
        with tempfile.TemporaryDirectory() as temporary:
            folder = Path(temporary)
            (folder / "TelegramEventStreams.swift").write_text("no matching declaration")
            build = runpy.run_path(str(ROOT / "rust/event-streams/compare.py"))["build"]
            with patch.dict(build.__globals__, {"SOURCES": folder}), patch.object(subprocess, "run") as native:
                with self.assertRaises((SystemExit, AssertionError)):
                    build(folder)
                native.assert_not_called()

    def test_invalid_sizes_fail_before_build(self):
        for name, count, jobs in (("event-streams", 0, 2), ("event-streams", -1, 2), ("link-parts", 1, 2), ("link-parts", 4, 0), ("link-parts", 4, -1)):
            with self.subTest(name=name, count=count, jobs=jobs):
                code, stages, record = self.exercise(name, "", count, jobs)
                self.assertNotEqual(code, 0)
                self.assertEqual(stages, [])
                self.assertEqual(record, SENTINEL)


if __name__ == "__main__": unittest.main()
