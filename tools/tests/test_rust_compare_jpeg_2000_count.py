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
SCRIPT = ROOT / "rust" / "jpeg-2000" / "compare.py"
SENTINEL = b"last verified OpenJPEG samples"


class CountTests(unittest.TestCase):
    def run_comparison(self, count):
        with tempfile.TemporaryDirectory() as directory:
            samples = Path(directory) / "samples.bin"
            samples.write_bytes(SENTINEL)
            main = runpy.run_path(str(SCRIPT))["main"]
            builds = 0

            def run(args, **kwargs):
                nonlocal builds
                builds += 1
                return subprocess.CompletedProcess(args, 0, b"")

            code = 0
            out = io.StringIO()
            with (
                patch.dict(main.__globals__, {"SAMPLES": samples}),
                patch.object(sys, "argv", [str(SCRIPT), "--count", str(count), "--record"]),
                patch.object(subprocess, "run", side_effect=run),
                contextlib.redirect_stdout(out),
                contextlib.redirect_stderr(io.StringIO()),
            ):
                try:
                    main()
                except SystemExit as error:
                    code = error.code if error.code is not None else 0
            return code, builds, samples.read_bytes(), out.getvalue()

    def test_nonpositive_counts_keep_the_recording(self):
        for count in (0, -1):
            with self.subTest(count=count):
                code, builds, samples, text = self.run_comparison(count)
                self.assertNotEqual(code, 0)
                self.assertEqual((builds, samples), (0, SENTINEL))
                self.assertNotIn("are like OpenJPEG", text)


if __name__ == "__main__":
    unittest.main()
