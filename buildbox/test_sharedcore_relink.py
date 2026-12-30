import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).with_name("sharedcore-relink.py")


def run(*arguments):
    result = subprocess.run([sys.executable, "-B", str(SCRIPT), *arguments], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    return result.returncode, result.stdout.decode(), result.stderr.decode()


class ArgumentTests(unittest.TestCase):
    def test_a_wrong_argument_count_prints_the_usage(self):
        for arguments in ((), ("log", "app", "dsym"), ("log", "app", "dsym", "list", "extra")):
            with self.subTest(arguments=arguments):
                self.assertEqual(run(*arguments), (2, "", "usage: sharedcore-relink.py <build log> <app> <dSYM directory> <list directory>\n"))

    def test_a_log_that_cannot_be_read_is_named(self):
        with tempfile.TemporaryDirectory() as folder:
            for log, reason in ((str(Path(folder) / "missing.log"), "No such file or directory"), (folder, "Is a directory")):
                with self.subTest(log=log):
                    self.assertEqual(run(log, "app", "dsym", "list"), (2, "", f"sharedcore-relink.py: {log}: {reason}\n"))


if __name__ == "__main__":
    unittest.main()
