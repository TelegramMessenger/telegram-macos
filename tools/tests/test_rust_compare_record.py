import contextlib
import importlib.util
import io
import runpy
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
CRATES = ("caption-wire", "morph-plan", "editor-geometry", "isolated-frame", "preview-ranges")
SENTINEL = b"last verified recording\n"


class ComparisonRecordingTests(unittest.TestCase):
    def test_image_and_view_patch_recordings_require_complete_replies(self):
        good = b"one\ntwo\n"
        for tool, source in (("image-wire/compare.py", "program"), ("chat-changes/compare_view_patch.py", "function")):
            path = ROOT / "rust" / tool
            main = runpy.run_path(str(path))["main"]
            for count, swift, rust, save in (
                (0, b"", b"", False),
                (-1, b"", b"", False),
                (2, b"", b"", False),
                (2, b"one\n", b"one\n", False),
                (2, good + b"extra\n", good + b"extra\n", False),
                (2, good, b"one\n", False),
                (2, b"one\n", good, False),
                (2, b"one\n\n", b"one\n\n", False),
                (2, b"one\rtwo\n", b"one\rtwo\n", False),
                (2, good[:-1], good[:-1], False),
                (2, good, b"one\nother\n", False),
                (2, good.replace(b"\n", b"\r\n"), good, True),
            ):
                with self.subTest(tool=tool, count=count, swift=swift, rust=rust), tempfile.TemporaryDirectory() as directory:
                    record = Path(directory) / "recorded.txt"
                    record.write_bytes(SENTINEL)
                    with (
                        patch.object(sys, "argv", [str(path), directory, "--count", str(count), "--record"]),
                        patch.dict(main.__globals__, {source: lambda: "", "generated": lambda _, n: ["a", "b"][:max(n, 0)]}),
                        patch.object(subprocess, "run") as build,
                        patch.object(subprocess, "check_output", side_effect=[swift, rust]),
                        contextlib.redirect_stdout(io.StringIO()),
                        contextlib.redirect_stderr(io.StringIO()),
                        self.assertRaises(SystemExit) as result,
                    ):
                        main()
                    if count <= 0:
                        self.assertEqual(result.exception.code, 2)
                        build.assert_not_called()
                    if save:
                        self.assertEqual(result.exception.code, 0)
                        self.assertEqual(record.read_text(), "a\tone\nb\ttwo\n")
                    else:
                        self.assertNotEqual(result.exception.code, 0)
                        self.assertEqual(record.read_bytes(), SENTINEL)

    def test_lookup_rejects_nonpositive_indexes_before_building(self):
        path = ROOT / "rust/screen-examples/compare_lookup.py"
        main = runpy.run_path(str(path))["main"]
        for count in ("0", "-1"):
            with (
                self.subTest(count=count),
                patch.object(sys, "argv", [str(path), "--indexes", count]),
                patch.object(subprocess, "run", return_value=subprocess.CompletedProcess([], 0, b"")) as run,
                contextlib.redirect_stderr(io.StringIO()),
            ):
                with self.assertRaises(SystemExit) as error:
                    main()
                self.assertEqual(error.exception.code, 2)
                run.assert_not_called()

    def test_lookup_checks_both_programs_before_recording(self):
        path = ROOT / "rust/screen-examples/compare_lookup.py"
        main = runpy.run_path(str(path))["main"]
        answer = b"|||0|\n"
        failure = subprocess.CalledProcessError(1, "lookup")
        for arguments, count in ((["--indexes", "1"], 100), (["--record"], 87)):
            good = answer * count
            bare_cr = good.replace(b"\n", b"\r", 1)
            for swift, rust, error in (
                (good, good, None),
                (good.replace(b"\n", b"\r\n"), good, None),
                (bare_cr, bare_cr, SystemExit),
                (good[:-1], good[:-1], SystemExit),
                (good, failure, subprocess.CalledProcessError),
                (good, b"|||0|other\n" + good[len(answer):], SystemExit),
                (b"", b"", SystemExit),
                (good[:-len(answer)], good[:-len(answer)], SystemExit),
                (good + answer, good + answer, SystemExit),
                (good[:-len(answer)] + b"\n", good[:-len(answer)] + b"\n", SystemExit),
            ):
                with self.subTest(arguments=arguments, size=len(swift), error=error), tempfile.TemporaryDirectory() as directory:
                    folder = Path(directory) / "tests"
                    folder.mkdir()
                    queries, answers = folder / "swift_queries.txt", folder / "swift_answers.txt"
                    queries.write_bytes(SENTINEL)
                    answers.write_bytes(SENTINEL)
                    replies = [None, None, subprocess.CompletedProcess("swift", 0, swift),
                               failure if rust is failure else subprocess.CompletedProcess("rust", 0, rust)]
                    with (
                        patch.object(sys, "argv", [str(path), *arguments]),
                        patch.dict(main.__globals__, HERE=folder.parent),
                        patch.object(subprocess, "check_output", return_value=b""),
                        patch.object(subprocess, "run", side_effect=replies) as run,
                        contextlib.redirect_stdout(io.StringIO()),
                        self.assertRaises(error) if error else contextlib.nullcontext(),
                    ):
                        main()
                    if error or "--record" not in arguments:
                        self.assertEqual(queries.read_bytes(), SENTINEL)
                        self.assertEqual(answers.read_bytes(), SENTINEL)
                    else:
                        self.assertEqual(run.call_args.args[0][0].stem, "lookup")
                        self.assertEqual(run.call_args.kwargs["input"], queries.read_bytes())
                        self.assertEqual(queries.read_bytes(), main.__globals__["recorded"]().encode())
                        self.assertEqual(answers.read_bytes(), good)

    def test_jpeg_reads_the_swift_photo_and_only_records_complete_replies(self):
        path = ROOT / "rust/pdf/compare_jpeg.py"
        with patch.object(sys, "path", [str(path.parent), *sys.path]), patch.dict(sys.modules):
            for name in ("compare", "corpus", "reference"):
                sys.modules.pop(name, None)
            compare = runpy.run_path(str(path))["compare"]
        with self.subTest("Swift fixture"):
            samples = compare.__globals__["samples"](ROOT)
            name, photo = next(samples)
            self.assertEqual(name, "swift-photo")
            self.assertTrue(photo.startswith(b"\xff\xd8\xff"))
            self.assertEqual(next(samples)[0], "small")
        cases = [("test", b"sample", None, 100, 0)] * 2
        swift = b"1 0 0 -\n1 0 0 1 1 1 AQ==\n"
        rust = b"1 0 0 -\n1 0 0 1 1 1 01\n"
        for reference, actual, save in (
            (swift.replace(b"\n", b"\r\n"), rust, True),
            (swift[:-1], rust, False),
            (swift, rust[:-1], False),
            (swift[:-1], rust[:-1], False),
            (swift.replace(b"\n", b"\r", 1), rust, False),
            (swift, rust.splitlines(keepends=True)[0], False),
        ):
            with self.subTest(reference=reference, actual=actual), tempfile.TemporaryDirectory() as directory:
                record = Path(directory) / "jpeg-swift.txt"
                record.write_bytes(SENTINEL)
                replies = [subprocess.CompletedProcess("", 0, out) for out in (actual, reference)]
                with (
                    patch.dict(compare.__globals__, RECORD=record, cases=lambda *_: cases),
                    patch.object(subprocess, "run", side_effect=replies),
                    contextlib.redirect_stdout(io.StringIO()),
                    contextlib.nullcontext() if save else self.assertRaises(ValueError),
                ):
                    compare(Path("rust"), Path("swift"), True)
                if save:
                    self.assertTrue(record.read_text().startswith("2 "))
                else:
                    self.assertEqual(record.read_bytes(), SENTINEL)

    def test_jbig2_saves_only_complete_matching_replies(self):
        path = ROOT / "rust/pdf/compare_jbig2.py"
        with patch.object(sys, "path", [str(path.parent), *sys.path]), patch.dict(sys.modules):
            for name in ("compare", "corpus", "reference"):
                sys.modules.pop(name, None)
            main = runpy.run_path(str(path))["main"]
        good = b"one\ntwo\n"
        failure = subprocess.CalledProcessError(1, "jbig2")
        for swift, rust, error in (
            (b"one#trace\ntwo\n", good, None),
            (good, b"one\r\ntwo\r\n", None),
            (good[:-1], good, SystemExit),
            (good, good[:-1], SystemExit),
            (good[:-1], good[:-1], SystemExit),
            (good, b"one\rtwo\n", SystemExit),
            (good, b"one\vtwo\n", SystemExit),
            (good, b"one\nother\n", SystemExit),
            (good, failure, subprocess.CalledProcessError),
            (good, b"one\n", SystemExit),
            (b"one\n", good, SystemExit),
            (b"", b"", SystemExit),
            (b"one\n", b"one\n", SystemExit),
            (good * 2, good * 2, SystemExit),
            (b"one\n\n", b"one\n\n", SystemExit),
        ):
            with self.subTest(swift=swift, rust=rust), tempfile.TemporaryDirectory() as directory:
                record = Path(directory) / "jbig2.txt"
                record.write_bytes(SENTINEL)
                replies = [None, subprocess.CompletedProcess("swift", 0, swift),
                           failure if rust is failure else subprocess.CompletedProcess("rust", 0, rust)]
                with (
                    patch.object(sys, "argv", [str(path), "--swift", "reference.md", "--save", str(record)]),
                    patch.dict(main.__globals__, cases=lambda: iter([b"a", b"b"]), reference=lambda *_: "swift"),
                    patch.object(subprocess, "run", side_effect=replies),
                    contextlib.redirect_stdout(io.StringIO()),
                    self.assertRaises(error) if error else contextlib.nullcontext(),
                ):
                    main()
                if error:
                    self.assertEqual(record.read_bytes(), SENTINEL)
                else:
                    self.assertEqual(record.read_text().splitlines(), main.__globals__["summary"](["one", "two"], b"ab"))

    def run_comparison(self, crate, actual, expected=("answer1", "answer2")):
        path = ROOT / "rust" / crate / "compare.py"
        spec = importlib.util.spec_from_file_location("comparison", path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        if crate == "caption-wire":
            module.sources = lambda _: {}
        with tempfile.TemporaryDirectory() as directory:
            record = Path(directory) / "record.tsv"
            record.write_bytes(SENTINEL)
            args = [str(path), str(Path(directory) / "out"), "--cases", "2", "--record", str(record)]
            with (
                patch.object(sys, "argv", args),
                patch.object(module, "case", side_effect=["case1", "case2"]),
                patch.object(module.subprocess, "run"),
                patch.object(module.subprocess, "check_output", return_value=""),
                patch.object(module, "run", side_effect=[list(expected), list(actual)]),
                contextlib.redirect_stdout(io.StringIO()),
                self.assertRaises(SystemExit) as result,
            ):
                module.main()
            return result.exception.code, record.read_bytes().replace(b"\r\n", b"\n")

    def test_equal_answers_replace_record(self):
        for crate in CRATES:
            with self.subTest(crate=crate):
                code, record = self.run_comparison(crate, ["answer1", "answer2"])
                self.assertEqual(code, 0)
                self.assertEqual(record, b"case1\tanswer1\ncase2\tanswer2\n")

    def test_nonpositive_cases_stop_before_build_or_recording(self):
        for crate in CRATES:
            path = ROOT / "rust" / crate / "compare.py"
            for count in (0, -1):
                for recording in (False, True):
                    with (
                        self.subTest(crate=crate, count=count, recording=recording),
                        tempfile.TemporaryDirectory() as directory,
                    ):
                        out = Path(directory) / "out"
                        record = Path(directory) / "record.tsv"
                        record.write_bytes(SENTINEL)
                        args = [str(path), str(out), "--cases", str(count)]
                        if recording:
                            args.extend(["--record", str(record)])
                        with (
                            patch.object(sys, "argv", args),
                            patch("subprocess.run", side_effect=AssertionError("unexpected build")),
                            patch("subprocess.check_output", side_effect=AssertionError("unexpected source lookup")),
                            contextlib.redirect_stderr(io.StringIO()) as errors,
                            self.assertRaises(SystemExit) as result,
                        ):
                            runpy.run_path(str(path), run_name="__main__")
                        self.assertEqual(result.exception.code, 2)
                        self.assertIn("--cases must be positive", errors.getvalue())
                        self.assertFalse(out.exists())
                        self.assertEqual(record.read_bytes(), SENTINEL)

    def test_failed_comparisons_preserve_record(self):
        for crate in CRATES:
            for expected, actual in (
                (["answer1", "answer2"], ["bad", "answer2"]),
                (["answer1", "answer2"], ["answer1"]),
                (["answer1", "answer2"], ["answer1", "answer2", "extra"]),
                (["answer1"], ["answer1", "answer2"]),
                (["answer1", "answer2", "extra"], ["answer1", "answer2"]),
                (["answer1"], ["answer1"]),
            ):
                with self.subTest(crate=crate, expected=expected, actual=actual):
                    code, record = self.run_comparison(crate, actual, expected)
                    self.assertNotEqual(code, 0)
                    self.assertEqual(record, SENTINEL)


if __name__ == "__main__":
    unittest.main()
