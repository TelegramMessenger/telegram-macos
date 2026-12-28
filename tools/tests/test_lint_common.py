import sys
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


if __name__ == "__main__":
    unittest.main()
