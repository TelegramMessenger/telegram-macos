import os
import runpy
import subprocess
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "rust" / "compile-messages" / "compare.py"


# The script cuts the Swift sources at these markers; one text holding all of them in a usable order stands in for the files,
# which need the Loom submodule.
MARKERS = (
    ["public enum LoomTrust", "public enum NodeKind", "    public var asDouble:", "    public var asInt:",
     "    public static func fitsValueBudget", "        guard LoomRuntimeLimits"]
    + ["    public func allows", "    static let byName", "    @inlinable\n    public var asFiniteDouble", "    public var text:",
       "    static func externalSize", "public typealias", "    public static func encodeSourceMap",
       "public extension IsolatedOperationID", "    public static let libraries"]
)
SOURCE = "\n".join(MARKERS) + "\n"


class RecordTests(unittest.TestCase):
    def comparison(self, argv, rust_agrees):
        self.addCleanup(os.chdir, os.getcwd())
        written = []
        runs = []

        def run(args, **kwargs):
            runs.append(args[0])
            if args[0] == "cargo" and not rust_agrees:
                raise subprocess.CalledProcessError(101, args)
            return subprocess.CompletedProcess(args, 0)

        def write(path, data):
            written.append(Path(path).name)
            return len(data)

        with (
            patch.object(sys, "argv", [str(SCRIPT), *argv]),
            patch.object(subprocess, "run", side_effect=run),
            patch.object(subprocess, "check_output", return_value=b"0 a b\n" * 500),
            patch.object(Path, "read_text", return_value=SOURCE),
            patch.object(Path, "write_text"),
            patch.object(Path, "write_bytes", autospec=True, side_effect=write),
        ):
            try:
                runpy.run_path(str(SCRIPT), run_name="__main__")
                failed = False
            except subprocess.CalledProcessError:
                failed = True
        return failed, written

    def test_agreeing_answers_are_recorded(self):
        failed, written = self.comparison(["--record"], True)
        self.assertFalse(failed)
        self.assertEqual(written, ["swift.txt"])

    def test_differing_answers_are_never_recorded(self):
        failed, written = self.comparison(["--record"], False)
        self.assertTrue(failed)
        self.assertEqual(written, [])


if __name__ == "__main__":
    unittest.main()
