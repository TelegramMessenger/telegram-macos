import os
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import lint_common


class CountBaselineValidationTests(unittest.TestCase):
    def setUp(self):
        self.baseline = lint_common.CountBaseline("b", "service", ["x"])

    def test_reject_array_root(self):
        with self.assertRaisesRegex(ValueError, "expected a JSON object"):
            self.baseline.validate([])

    def test_reject_invalid_counts(self):
        for n in (-1, True):
            with self.subTest(n=n):
                with self.assertRaises(ValueError):
                    self.baseline.validate({
                        "files": {"F": {"x": n}},
                        "total": int(n),
                        "services": {"x": int(n)},
                    })


class LoadJsonTests(unittest.TestCase):
    def test_a_syntax_error_names_the_file(self):
        with tempfile.TemporaryDirectory() as directory:
            path = os.path.join(directory, "lint.baseline.json")
            for data in (b'{"files": ', b'{"files": "\xff"}'):
                with self.subTest(data=data):
                    with open(path, "wb") as handle:
                        handle.write(data)
                    with self.assertRaises(ValueError) as raised:
                        lint_common.load_json(path, None)
                    self.assertTrue(str(raised.exception).startswith(path + " is not valid JSON: "), str(raised.exception))

    def test_a_missing_file_gives_the_default(self):
        with tempfile.TemporaryDirectory() as directory:
            self.assertEqual(lint_common.load_json(os.path.join(directory, "missing.json"), {"allow": []}), {"allow": []})


if __name__ == "__main__":
    unittest.main()
