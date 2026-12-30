import subprocess
import sys
import unittest
from pathlib import Path

SCRIPT = Path(__file__).with_name("sync-unchanged-times.py")


class ArgumentTests(unittest.TestCase):
    def test_a_wrong_argument_count_prints_the_usage(self):
        for arguments in ([], ["source"], ["source", "destination", "extra"]):
            with self.subTest(arguments=arguments):
                result = subprocess.run([sys.executable, "-B", str(SCRIPT), *arguments], input=b"", stdout=subprocess.PIPE, stderr=subprocess.PIPE)
                self.assertEqual(result.returncode, 2)
                self.assertEqual(result.stdout, b"")
                self.assertEqual(result.stderr.decode(), "usage: sync-unchanged-times.py <source directory> <destination directory>\n")


if __name__ == "__main__":
    unittest.main()
