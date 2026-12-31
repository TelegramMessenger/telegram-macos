import contextlib
import io
import runpy
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
CRATES = ("document-records", "proxy-rules")
SENTINEL = b"last verified Swift answers\n"


class Quiet(io.StringIO):
    def reconfigure(self, **kwargs):
        pass


class OracleCountTests(unittest.TestCase):
    def test_document_reference_builds_only_swift_in_a_fresh_package(self):
        path = ROOT / "rust/document-records/compare.py"
        build = runpy.run_path(str(path))["build_swift"]
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory)
            stale = output / "swift/Sources/DocumentRecords/Stale.swift"
            stale.parent.mkdir(parents=True)
            stale.write_text("import TelegramRust")

            def compile_swift(command, *, cwd, check):
                self.assertEqual(command[:2], ["swift", "build"])
                self.assertNotIn("TelegramRust", (cwd / "Package.swift").read_text())
                self.assertFalse((cwd / "Sources/DocumentRecords/Stale.swift").exists())
                self.assertTrue((cwd / "Sources/DocumentRecords/Record.swift").is_file())

            sources = [("Record.swift", 'import Foundation\nlet label = "TelegramRust"\n')]
            with (
                patch.dict(build.__globals__, swift_sources=lambda *_: sources),
                patch.object(subprocess, "run", side_effect=compile_swift) as run,
            ):
                build(output, "earlier")
                run.assert_called_once()

    def test_document_reference_rejects_a_revision_that_delegates_to_rust(self):
        path = ROOT / "rust/document-records/compare.py"
        build = runpy.run_path(str(path))["build_swift"]
        for line in ("import TelegramRust", "@_exported import TelegramRust", "import struct CTelegramRust.Reply"):
            sources = [("DocumentTextPolicy.swift", f"import Foundation\n{line}\n")]
            with (
                self.subTest(line=line),
                tempfile.TemporaryDirectory() as directory,
                patch.dict(build.__globals__, swift_sources=lambda *_: sources),
                patch.object(subprocess, "run") as run,
            ):
                with self.assertRaisesRegex(SystemExit, "TelegramRust"):
                    build(Path(directory), "26e9ceb69")
                run.assert_not_called()

    def test_document_reference_requires_one_historical_url_rule(self):
        path = ROOT / "rust/document-records/compare.py"
        correct = runpy.run_path(str(path))["contact_source"]
        rule = 'if let index = trimmed.firstIndex(of: ";") { return String(trimmed[..<index]) }'
        self.assertEqual(correct(rule), 'if trimmed.first == ";" { return "" }')
        for source in ("", rule + "\n" + rule):
            with self.subTest(source=source), self.assertRaisesRegex(SystemExit, "URL rule"):
                correct(source)

    def run_comparison(self, crate, fault, record_only=False, size=6):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            path = root / "rust" / crate / "compare.py"
            record = path.parent / "tests" / ("swift.hashes" if crate == "document-records" else "swift.txt")
            record.parent.mkdir(parents=True)
            record.write_bytes(SENTINEL)
            shutil.copyfile(ROOT / "rust" / crate / "compare.py", path)
            main = runpy.run_path(str(path))["main"]
            g = main.__globals__
            replies = builds = 0

            def build(*args):
                nonlocal builds
                builds += 1
                return root / "swift", root / "rust-driver"

            def make_reply(count, side, value):
                if fault == "both-short" or fault == side + "-short":
                    count -= 1
                elif fault == "both-extra" or fault == side + "-extra":
                    count += 1
                return [value] * max(0, count)

            def run(args, **kwargs):
                nonlocal replies
                if crate == "document-records":
                    if args[1] == "cases":
                        g["write_cases"](Path(args[-1]), [(b"t", b"case") for _ in range(0 if fault == "generator-empty" else 6)])
                    elif args[1] == "hash":
                        replies += 1
                        count = len(g["split"](Path(args[2]).read_bytes(), True))
                        side = "swift" if Path(args[0]).name == "swift" else "rust"
                        values = make_reply(count, side, 7)
                        Path(args[-1]).write_bytes(struct.pack(f"<{len(values)}Q", *values))
                    else:
                        raise AssertionError(args)
                    return subprocess.CompletedProcess(args, 0)
                replies += 1
                lines = kwargs["input"].decode().splitlines()
                side = "swift" if Path(args[0]).name == "swift" else "rust"
                values = make_reply(len(lines), side, "answer")
                if side == "rust":
                    values = g["answers_of_the_crate"](lines, values) + values[len(lines):]
                return subprocess.CompletedProcess(args, 0, ("\n".join(values) + ("\n" if values else "")).encode())

            if crate == "document-records":
                def build_swift(*args):
                    return build()[0]
                def build_rust(*args):
                    return build()[1]
                changes = {"build_swift": build_swift, "build_rust": build_rust}
                argv = [str(path), str(root / "out"), "--share", str(size)]
            else:
                changes = {"build": build}
                argv = [str(path), str(root / "out"), "--count", str(size)]
            if record_only:
                argv.append("--record")
            code = 0
            with (
                patch.dict(g, changes),
                patch.object(sys, "argv", argv),
                patch.object(subprocess, "run", side_effect=run),
                contextlib.redirect_stdout(Quiet()),
                contextlib.redirect_stderr(io.StringIO()),
            ):
                try:
                    main()
                except (SystemExit, AssertionError) as error:
                    code = getattr(error, "code", 1)
            return code, replies, builds, record.read_bytes().replace(b"\r\n", b"\n")

    def test_complete_comparison_and_independent_swift_record(self):
        for crate in CRATES:
            with self.subTest(crate=crate):
                code, replies, _, record = self.run_comparison(crate, "")
                self.assertEqual((code, replies, record), (0, 2, SENTINEL))
                code, replies, _, record = self.run_comparison(crate, "", record_only=True)
                self.assertEqual((code, replies), (0, 1))
                if crate == "document-records":
                    self.assertEqual(record, struct.pack("<6I", *([7] * 6)))
                else:
                    rows = record.splitlines()
                    self.assertEqual(len(rows), 2000)
                    self.assertTrue(all(row.rsplit(b"|", 1)[1] in (b"answer", b"refused") for row in rows))

    def test_incomplete_or_extra_comparisons_and_recordings(self):
        for crate in CRATES:
            for fault in ("swift-short", "rust-short", "swift-extra", "rust-extra", "both-short", "both-extra"):
                with self.subTest(crate=crate, fault=fault):
                    code, replies, _, record = self.run_comparison(crate, fault)
                    self.assertNotEqual(code, 0)
                    self.assertEqual(replies, 2)
                    self.assertEqual(record, SENTINEL)
            for fault in ("swift-short", "swift-extra"):
                with self.subTest(crate=crate, record=fault):
                    code, replies, _, record = self.run_comparison(crate, fault, record_only=True)
                    self.assertNotEqual(code, 0)
                    self.assertEqual(replies, 1)
                    self.assertEqual(record, SENTINEL)

    def test_nonpositive_comparison_sizes_and_empty_generator(self):
        for crate in CRATES:
            for count in (0, -1):
                with self.subTest(crate=crate, count=count):
                    code, replies, builds, record = self.run_comparison(crate, "", size=count)
                    self.assertNotEqual(code, 0)
                    self.assertEqual((replies, builds, record), (0, 0, SENTINEL))
        for record_only in (False, True):
            with self.subTest(record_only=record_only):
                code, replies, _, record = self.run_comparison("document-records", "generator-empty", record_only=record_only)
                self.assertNotEqual(code, 0)
                self.assertEqual((replies, record), (0, SENTINEL))


if __name__ == "__main__":
    unittest.main()
