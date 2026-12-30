import contextlib
import hashlib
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
SENTINEL = b"last verified answers\n"


def frame(payload, prefix=b""):
    return prefix + struct.pack("<I", len(payload)) + payload


def split_frames(data):
    at = 0
    while at < len(data):
        length = struct.unpack_from("<I", data, at)[0]
        at += 4
        yield data[at:at + length]
        at += length


def count_frames(data, prefix=0):
    at = count = 0
    while at < len(data):
        at += prefix + 4 + struct.unpack_from("<I", data, at + prefix)[0]
        count += 1
    assert at == len(data)
    return count


class Quiet(io.StringIO):
    def reconfigure(self, **kwargs):
        pass


class BinaryFrameTests(unittest.TestCase):
    def exercise(self, name, fault, record=False, count=4):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            path = root / "rust" / name / "compare.py"
            golden = path.parent / "tests" / ("panel.txt" if name == "emoji-glyphs" else "swift.hashes")
            golden.parent.mkdir(parents=True)
            golden.write_bytes(SENTINEL)
            shutil.copyfile(ROOT / "rust" / name / "compare.py", path)
            out = root / "out"
            data = root / "packages/TelegramHelpers/Sources/TelegramHelpers/EmojiData"
            data.mkdir(parents=True)
            for filename in ("EmojiOrdering.swift", "EmojiOrderingTable.swift"):
                (data / filename).write_text("")
            stages = []

            def output(args, **kwargs):
                stages.append("source")
                if name == "studio-snapshot":
                    return ("\npackage static func allowedPath() {\n}\n" if "DraftStore.swift" in args[-1] else "\npackage static func decode() {\n}\nprivate static func integer() {\n}\n")
                return ""

            def response(n, piece, side):
                if fault == "both-short" or fault == side + "-short":
                    n -= 1
                if fault == "both-extra" or fault == side + "-extra":
                    n += 1
                stream = piece * max(0, n)
                if fault == "truncated-body":
                    stream = stream[:-1]
                if fault == "truncated-header":
                    stream += b"\x01"
                return stream

            def run(args, **kwargs):
                driver = Path(args[0]).name
                if driver in ("swiftc", "cargo"):
                    stages.append("build")
                    return subprocess.CompletedProcess(args, 0)
                side = "swift" if driver in ("swift", "swift-panel") else "rust"
                if name == "markdown-article":
                    if args[1] == "cases":
                        stages.append("generate")
                        Path(args[-1]).write_bytes(b"" if fault == "empty-generator" else frame(b"case", b"\x00") * 4)
                    elif args[1] == "answers":
                        stages.append(side)
                        n = count_frames(Path(args[2]).read_bytes(), 1)
                        Path(args[-1]).write_bytes(response(n, frame(b"value", b"\x00"), side))
                    else:
                        raise AssertionError(args)
                    return subprocess.CompletedProcess(args, 0)
                if name == "emoji-glyphs":
                    n = count_frames(Path(args[-1]).read_bytes())
                    piece = frame(b"answer")
                else:
                    snapshots = list(split_frames(kwargs["input"]))
                    if args[-1] == "write":
                        stages.append("writer")
                        entries = [b"W" + hashlib.sha256(raw).digest() for raw in snapshots if raw]
                        if fault == "empty-writer":
                            entries = []
                        elif fault == "short-writer":
                            entries = entries[:-1]
                        elif fault == "extra-writer" and entries:
                            entries.append(entries[0])
                        elif fault == "reordered-writer":
                            entries.reverse()
                        elif fault == "corrupt-writer" and entries:
                            entries[0] = b"W" + bytes(32)
                        elif fault == "duplicate-writer" and len(entries) > 1:
                            entries[1] = entries[0]
                        data = b"".join(frame(entry) for entry in entries)
                        if fault == "truncated-writer":
                            data = data[:-1]
                        return subprocess.CompletedProcess(args, 0, data)
                    replies = [struct.pack("<I", 0xffffffff) if not raw else
                               struct.pack("<I", 1) + frame(b"name") + frame(raw[1:] if raw.startswith(b"W") and len(raw) == 33 else hashlib.sha256(raw).digest())
                               for raw in snapshots]
                    if fault in ("both-short", side + "-short"):
                        replies = replies[:-1]
                    if fault in ("both-extra", side + "-extra"):
                        replies.append(struct.pack("<I", 0xffffffff))
                    stream = b"".join(replies)
                    if fault == "truncated-body":
                        stream = stream[:-1]
                    if fault == "truncated-header":
                        stream += b"\x01"
                    stages.append(side)
                    return subprocess.CompletedProcess(args, 0, stream)
                stages.append(side)
                return subprocess.CompletedProcess(args, 0, response(n, piece, side))

            argv = [str(path), str(out), "--share" if name == "markdown-article" else "--count", str(count)]
            if record:
                argv.append("--record")
            code = 0
            with patch.object(subprocess, "run", side_effect=run), patch.object(subprocess, "check_output", side_effect=output), patch.object(sys, "argv", argv), contextlib.redirect_stdout(Quiet()), contextlib.redirect_stderr(io.StringIO()):
                try:
                    if name == "markdown-article":
                        main = runpy.run_path(str(path))["main"]
                        def build_swift(*_):
                            stages.append("build")
                            return out / "swift"
                        def build_rust(*_):
                            stages.append("build")
                            return out / "rust"
                        with patch.dict(main.__globals__, {"build_swift": build_swift, "build_rust": build_rust}):
                            main()
                    else:
                        runpy.run_path(str(path), run_name="__main__")
                except SystemExit as error:
                    code = error.code
                except (AssertionError, struct.error) as error:
                    code = type(error).__name__
            return code, stages, golden.read_bytes()

    def test_valid_complete_answers(self):
        for name in ("emoji-glyphs", "studio-snapshot", "markdown-article"):
            with self.subTest(name=name):
                code, stages, data = self.exercise(name, "")
                self.assertEqual(code, 0)
                self.assertIn("swift", stages)
                self.assertIn("rust", stages)
                self.assertEqual(data, SENTINEL)
        for name in ("emoji-glyphs", "markdown-article"):
            with self.subTest(record=name):
                code, stages, data = self.exercise(name, "", record=True)
                self.assertEqual(code, 0)
                self.assertNotEqual(data, SENTINEL)
                if name == "markdown-article":
                    self.assertNotIn("rust", stages)
                    self.assertEqual(len(data), 16)

    def test_reject_short_extra_and_malformed_replies(self):
        for name in ("emoji-glyphs", "studio-snapshot", "markdown-article"):
            for fault in ("both-short", "both-extra", "swift-short", "rust-extra", "truncated-body", "truncated-header"):
                with self.subTest(name=name, fault=fault):
                    code, stages, data = self.exercise(name, fault, record=name == "emoji-glyphs")
                    self.assertNotEqual(code, 0)
                    self.assertEqual(data, SENTINEL)
        for fault in ("swift-short", "swift-extra", "truncated-body", "truncated-header", "empty-generator"):
            with self.subTest(record=fault):
                code, stages, data = self.exercise("markdown-article", fault, record=True)
                self.assertNotEqual(code, 0)
                self.assertEqual(data, SENTINEL)
        code, stages, _ = self.exercise("studio-snapshot", "truncated-writer")
        self.assertNotEqual(code, 0)
        self.assertIn("writer", stages)

    def test_writer_must_preserve_all_accepted_snapshots(self):
        for fault in ("empty-writer", "short-writer", "extra-writer", "reordered-writer", "corrupt-writer", "duplicate-writer"):
            with self.subTest(fault=fault):
                code, stages, _ = self.exercise("studio-snapshot", fault, count=0)
                self.assertNotEqual(code, 0)
                self.assertIn("writer", stages)

    def test_invalid_sizes_fail_before_build(self):
        for name, count in (("emoji-glyphs", 0), ("emoji-glyphs", -1), ("studio-snapshot", -1), ("markdown-article", 0), ("markdown-article", -1)):
            with self.subTest(name=name, count=count):
                code, stages, data = self.exercise(name, "", count=count)
                self.assertNotEqual(code, 0)
                self.assertEqual(stages, [])
                self.assertEqual(data, SENTINEL)


if __name__ == "__main__":
    unittest.main()
