import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).with_name("macos_inventory.py")


def run(*arguments):
    result = subprocess.run([sys.executable, "-B", str(SCRIPT), *arguments], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    return result.returncode, result.stderr.decode()


class OptionTests(unittest.TestCase):
    def test_a_repository_that_is_not_a_folder_is_named(self):
        with tempfile.TemporaryDirectory() as folder:
            missing = str(Path(folder) / "missing")
            self.assertEqual(run("--repo", missing), (2, "macos_inventory.py: --repo {} is not a folder\n".format(missing)))

    def test_a_json_file_that_cannot_be_written_is_named(self):
        with tempfile.TemporaryDirectory() as folder:
            for target, reason in ((str(Path(folder) / "missing" / "out.json"), "No such file or directory"), (folder, "Is a directory")):
                with self.subTest(target=target):
                    self.assertEqual(run("--repo", folder, "--json", target), (2, "macos_inventory.py: {}: {}\n".format(target, reason)))


if __name__ == "__main__":
    unittest.main()
