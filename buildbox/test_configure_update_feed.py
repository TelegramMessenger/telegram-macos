import subprocess
import sys
import unittest
from pathlib import Path

SCRIPT = Path(__file__).with_name("configure-update-feed.py")


class ArgumentTests(unittest.TestCase):
    def test_a_wrong_argument_count_prints_the_usage(self):
        for arguments in ([], ["a.plist", "b.plist"]):
            with self.subTest(arguments=arguments):
                result = subprocess.run([sys.executable, "-B", str(SCRIPT), *arguments], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
                self.assertEqual(result.returncode, 2)
                self.assertEqual(result.stdout, b"")
                self.assertEqual(result.stderr.decode(), "usage: configure-update-feed.py <Info.plist>\n")


if __name__ == "__main__":
    unittest.main()
