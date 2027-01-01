import contextlib
import io
import runpy
import subprocess
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "rust" / "wallet-rules" / "compare.py"


def comparison(rust_reply):
    """Runs wallet-rules/compare.py with Swift answering "x" to every line and Rust answering rust_reply(line)."""

    def run(args, **kwargs):
        if "input" not in kwargs:
            return subprocess.CompletedProcess(args, 0, b"")
        lines = kwargs["input"].decode().split("\n")[:-1]
        if Path(args[0]).name == "wallet":
            replies = ["x"] * len(lines)
        else:
            replies = [rust_reply(line) for line in lines]
        return subprocess.CompletedProcess(args, 0, "".join(r + "\n" for r in replies).encode())

    out = io.StringIO()
    code = 0
    with (
        patch.object(subprocess, "run", side_effect=run),
        patch.object(sys, "argv", [str(SCRIPT)]),
        contextlib.redirect_stdout(out),
    ):
        try:
            runpy.run_path(str(SCRIPT), run_name="__main__")
        except SystemExit as error:
            code = error.code if error.code is not None else 0
    return code, out.getvalue()


def kind(line):
    return line.split("|", 1)[0]


class RefusalTests(unittest.TestCase):
    def test_equal_answers_pass(self):
        code, text = comparison(lambda line: "x")
        self.assertEqual(code, 0, text)
        self.assertRegex(text, r"(?<!\d)0 refusals, 0 differences")

    def test_documented_refusals_pass(self):
        def rust(line):
            if kind(line) in ("words", "slug", "id") and not line.isascii():
                return "!CharacterBoundary"
            if kind(line) == "hash" and line.endswith("="):
                return "!Base64Padding"
            return "x"

        code, text = comparison(rust)
        self.assertEqual(code, 0, text)
        self.assertNotRegex(text, r" 0 refusals")

    def test_refusal_of_a_line_that_cannot_be_refused_is_a_difference(self):
        for refused in ("send", "gate"):
            with self.subTest(kind=refused):
                code, text = comparison(lambda line: "!InvalidIndex" if kind(line) == refused else "x")
                self.assertNotEqual(code, 0, text)
                self.assertNotRegex(text, r"(?<!\d)0 differences")

    def test_refusal_of_ascii_text_for_a_character_boundary_is_a_difference(self):
        code, text = comparison(lambda line: "!CharacterBoundary" if kind(line) == "words" and line.isascii() else "x")
        self.assertNotEqual(code, 0, text)

    def test_padding_refusal_outside_hashes_is_a_difference(self):
        code, text = comparison(lambda line: "!Base64Padding" if kind(line) == "id" else "x")
        self.assertNotEqual(code, 0, text)


if __name__ == "__main__":
    unittest.main()
