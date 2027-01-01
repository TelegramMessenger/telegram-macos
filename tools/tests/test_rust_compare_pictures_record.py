import contextlib
import io
import runpy
import subprocess
import unittest
from argparse import Namespace
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "rust" / "headless-pictures" / "compare.py"


class RecordTests(unittest.TestCase):
    def record(self, scenes, answers):
        module = runpy.run_path(str(SCRIPT))
        compare = module["compare_pictures"]

        def run(program, words, lines):
            return list(scenes) if words and words[0] == "scenes" else list(answers)

        written = []
        failed = False
        with (
            patch.dict(compare.__globals__, {"run": run}),
            patch.object(subprocess, "run", return_value=subprocess.CompletedProcess([], 0)),
            patch.object(Path, "write_text", autospec=True, side_effect=lambda path, text, *a, **k: written.append((path.name, text))),
            contextlib.redirect_stdout(io.StringIO()),
        ):
            try:
                compare(Namespace(record=True, seeds=1, first=1), Path("swift"))
            except (SystemExit, ValueError):
                failed = True
        return failed, written

    def test_drawn_scenes_are_recorded(self):
        failed, written = self.record(["a render 1"], ["a drawn 00ff"])
        self.assertFalse(failed)
        self.assertEqual(written, [("swift.txt", "a render 1\na drawn 00ff\n")])

    def test_nothing_drawn_does_not_erase_the_recording(self):
        failed, written = self.record(["a render 1"], ["a none"])
        self.assertTrue(failed)
        self.assertEqual(written, [])

    def test_missing_answers_do_not_shorten_the_recording(self):
        failed, written = self.record(["a render 1", "b render 2"], ["a drawn 00ff"])
        self.assertTrue(failed)
        self.assertEqual(written, [])


if __name__ == "__main__":
    unittest.main()
