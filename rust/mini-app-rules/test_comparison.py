import subprocess
import unittest
from unittest.mock import patch

from comparison import run


class ComparisonTests(unittest.TestCase):
    def replies(self, *results):
        def result(code, output, error=""):
            return subprocess.CompletedProcess(["driver"], code, output, error)
        return patch("comparison.subprocess.run", side_effect=[result(*item) for item in results])

    def test_exact_replies(self):
        with self.replies((0, "first\nsecond\n")):
            self.assertEqual(run("driver", ["a", "b"]), ["first", "second"])

    def test_extra_reply_is_invalid(self):
        with self.replies((0, "first\nsecond\nextra\n")):
            with self.assertRaisesRegex(SystemExit, "expected 2 replies"):
                run("driver", ["a", "b"])

    def test_successful_exit_missing_reply_is_invalid(self):
        with self.replies((0, "first\n")):
            with self.assertRaisesRegex(SystemExit, "expected 2 replies"):
                run("driver", ["a", "b"])

    def test_unterminated_reply_is_invalid(self):
        with self.replies((0, "first\nsecond")):
            with self.assertRaisesRegex(SystemExit, "incomplete last reply"):
                run("driver", ["a", "b"])

    def test_nonzero_exit_after_all_replies_is_invalid(self):
        with self.replies((23, "first\nsecond\n")):
            with self.assertRaisesRegex(SystemExit, "exit 23 after all 2 replies"):
                run("driver", ["a", "b"])

    def test_nonzero_exit_with_extra_reply_is_invalid(self):
        with self.replies((23, "first\nsecond\nextra\n")):
            with self.assertRaisesRegex(SystemExit, "expected 2 replies"):
                run("driver", ["a", "b"])

    def test_recover_after_partial_failure(self):
        with self.replies((23, "first\npartial", "failed"), (0, "third\n")) as call:
            self.assertEqual(run("driver", ["a", "b", "c"]), ["first", "crash 23 failed", "third"])
            self.assertEqual([x.kwargs["input"] for x in call.call_args_list], ["a\nb\nc\n", "c\n"])


if __name__ == "__main__":
    unittest.main()
