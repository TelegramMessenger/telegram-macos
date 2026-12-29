import contextlib
import io
import runpy
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
SENTINEL = b"last verified recording\n"
ANSWER = b"7::1 - -1 0000000000000000\n"


class LottieCompareBatchesTests(unittest.TestCase):
    def run_command(self, cases, fault="", *, limit=4096, byte_limit=4 * 1024 * 1024, count=None):
        script = ROOT / "rust/lottie-request/compare.py"
        main = runpy.run_path(str(script))["main"]
        env = main.__globals__
        env["generated"] = lambda seed, n: iter(cases)
        env["BATCH_CASES"] = limit
        env["BATCH_BYTES"] = byte_limit
        hashes = iter(("7d950b255cbcb5434c2f2bb6526f3dd73c766467eb094eabed198a5ded85964f",
                       "221d1325bfc5415afe591caeb5a596c843d0257152434184c37777920d635336",
                       "27852343485536c8265ee3bd567f4d5462c5bf279973b5bb423594b17585b9c7",
                       "0a23442f9971ea1b61ced885b32d89a14c0a225364707c804b81642a7698e357"))
        calls = []
        builds = []

        def build(args, **kwargs):
            builds.append(args[0])
            return subprocess.CompletedProcess(args, 0)

        def reply(args, *, input):
            side = "swift" if Path(args[0]).name == "reference" else "rust"
            rows = input.splitlines()
            calls.append((side, rows))
            batch = "first" if sum(who == side for who, _ in calls) == 1 else "later"
            output = ANSWER * len(rows)
            if fault in (f"{batch}-both-short", f"{batch}-{side}-short"):
                output = ANSWER * (len(rows) - 1)
            elif fault in (f"{batch}-both-extra", f"{batch}-{side}-extra"):
                output += ANSWER
            elif fault in (f"{batch}-both-unterminated", f"{batch}-{side}-unterminated"):
                output = output[:-1]
            elif fault == f"{batch}-both-blank":
                output = b"\n" + ANSWER * (len(rows) - 1)
            elif fault == f"{batch}-both-malformed":
                output = b"garbage\n" * len(rows)
            elif fault == f"{batch}-both-separator":
                output = (ANSWER * len(rows))[:-1].replace(b"\n", b"\v") + b"\n"
            elif fault == f"{batch}-{side}-mismatch":
                output = b"refused - -1 0000000000000000\n" * len(rows)
            elif fault == "crlf":
                output = output.replace(b"\n", b"\r\n")
            return output

        with tempfile.TemporaryDirectory() as directory:
            out = Path(directory)
            record = out / "recorded.txt"
            record.write_bytes(SENTINEL)
            ref = out / "sources"
            for name in env["SOURCES"]:
                file = ref / name
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_bytes(b"stub")
            stdout = io.StringIO()
            with patch.object(sys, "argv", [str(script), str(out), "--reference", str(ref), "--record", "--count", str(len(cases) if count is None else count)]), \
                    patch.object(env["hashlib"], "sha256") as hash_mock, patch.object(subprocess, "run", side_effect=build), \
                    patch.object(subprocess, "check_output", side_effect=reply), contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(io.StringIO()):
                hash_mock.return_value.hexdigest.side_effect = lambda: next(hashes)
                try:
                    main()
                    code = 0
                except SystemExit as error:
                    code = error.code
                except (ValueError, IndexError) as error:
                    code = type(error).__name__
            return code, record.read_bytes(), calls, builds, stdout.getvalue()

    def test_equal_but_incomplete_replies_are_not_success(self):
        for fault in ("first-both-short", "first-both-extra", "first-both-unterminated", "first-both-blank",
                      "first-swift-short", "first-rust-extra", "first-rust-unterminated",
                      "first-both-malformed", "first-both-separator"):
            with self.subTest(fault=fault):
                code, fixture, *_ = self.run_command(["a", "b"], fault)
                self.assertNotEqual(code, 0)
                self.assertEqual(fixture, SENTINEL)

    def test_later_batch_failure_does_not_replace_recording(self):
        for fault in ("later-both-short", "later-both-unterminated", "later-rust-mismatch"):
            with self.subTest(fault=fault):
                code, fixture, *_ = self.run_command(["a", "b", "c"], fault, limit=2)
                self.assertNotEqual(code, 0)
                self.assertEqual(fixture, SENTINEL)

    def test_batches_preserve_order_and_first_300_short_records(self):
        cases = ["x" * 601, *[str(n) for n in range(305)]]
        code, fixture, calls, _, output = self.run_command(cases, limit=17, byte_limit=40)
        self.assertEqual(code, 0)
        for side in ("swift", "rust"):
            batches = [rows for who, rows in calls if who == side]
            self.assertEqual([row.decode() for rows in batches for row in rows], cases)
            self.assertTrue(all(len(rows) <= 17 for rows in batches))
            self.assertTrue(all(len(rows) == 1 or sum(len(row) + 1 for row in rows) <= 40 for rows in batches))
        self.assertEqual(fixture, b"".join(str(n).encode() + b"\t" + ANSWER for n in range(300)))
        self.assertIn("306 cases, 0 differences; refused 0, reply accepted 306", output)

    def test_crlf_is_accepted(self):
        code, fixture, *_ = self.run_command(["a", "b"], "crlf")
        self.assertEqual(code, 0)
        self.assertEqual(fixture, b"a\t" + ANSWER + b"b\t" + ANSWER)

    def test_nonpositive_count_fails_before_builds(self):
        for count in (0, -1):
            with self.subTest(count=count):
                code, fixture, calls, builds, _ = self.run_command([], count=count)
                self.assertNotEqual(code, 0)
                self.assertEqual(fixture, SENTINEL)
                self.assertEqual(calls, [])
                self.assertEqual(builds, [])


if __name__ == "__main__":
    unittest.main()
