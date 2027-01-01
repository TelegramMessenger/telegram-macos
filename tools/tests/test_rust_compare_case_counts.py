import contextlib
import io
import runpy
import struct
import subprocess
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]


def records(data):
    count = at = 0
    while at < len(data):
        at += 9 + struct.unpack_from("<I", data, at + 1)[0]
        count += 1
    return count


class NonPositiveCountTests(unittest.TestCase):
    def run_script(self, script, argv, changes=None):
        path = ROOT / "rust" / script
        out = io.StringIO()
        code = 0
        with (
            TemporaryDirectory() as folder,
            patch.object(sys, "argv", [str(path), *[a.replace("FOLDER", folder) for a in argv]]),
            contextlib.redirect_stdout(out),
            contextlib.redirect_stderr(io.StringIO()),
        ):
            try:
                if changes:
                    main = runpy.run_path(str(path))["main"]
                    with patch.dict(main.__globals__, changes):
                        main()
                else:
                    runpy.run_path(str(path), run_name="__main__")
            except SystemExit as error:
                code = error.code if error.code is not None else 0
        return code, out.getvalue()

    def stubs(self):
        def run(args, **kwargs):
            data = kwargs.get("input", b"")
            if isinstance(data, bytes) and Path(args[0]).name in ("swift", "rust"):
                return subprocess.CompletedProcess(args, 0, b"x\n" * records(data))
            return subprocess.CompletedProcess(args, 0, b"")

        def output(args, **kwargs):
            return b"" if args[0] == "git" else ""

        return (
            patch.object(subprocess, "run", side_effect=run),
            patch.object(subprocess, "check_output", side_effect=output),
        )

    def widget_wire(self, cases):
        changes = {"build": lambda out, loom: (Path("swift"), Path("rust"))}
        run, output = self.stubs()
        with run, output:
            return self.run_script("widget-wire/compare.py", ["FOLDER", "--loom", "FOLDER", "--cases", cases], changes)

    def geometry(self, count):
        run, output = self.stubs()
        with run, output:
            return self.run_script("canvas-strokes/compare_geometry.py", ["--rust", "rust", "--count", count], {})

    def cbor(self, cases):
        def run(args, **kwargs):
            return subprocess.CompletedProcess(args, 0, b"")

        with patch.object(subprocess, "run", side_effect=run):
            return self.run_script("security-key-cbor/compare.py", ["FOLDER", "--cases", cases])

    def test_positive_counts_still_compare(self):
        code, text = self.widget_wire("5")
        self.assertEqual(code, 0, text)
        self.assertIn("5 cases", text)

    def test_nonpositive_counts_are_not_a_success(self):
        for name in ("widget_wire", "geometry", "cbor"):
            for count in ("0", "-3"):
                with self.subTest(name=name, count=count):
                    code, text = getattr(self, name)(count)
                    self.assertNotEqual(code, 0, text)


if __name__ == "__main__":
    unittest.main()
