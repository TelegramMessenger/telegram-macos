import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

LOOM = Path(__file__).resolve().parents[1] / "loom"
TOOLS = ("bash", "sh", "git", "dirname", "mkdir", "cat", "sort", "cut", "mktemp", "rm", "mv")


def write_script(path, body):
    path.write_text("#!/bin/sh\n" + body, encoding="utf-8")
    path.chmod(0o755)


@unittest.skipIf(os.name == "nt", "the fake toolchain needs POSIX scripts and links")
class WrapperToolsTests(unittest.TestCase):
    def test_builds_and_reuses_the_cli_without_shasum(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder).resolve()
            (root / "tools/loom").mkdir(parents=True)
            shutil.copy(LOOM / "loom", root / "tools/loom/loom")
            write_script(root / "tools/loom/require-engine.sh", "exit 0\n")
            for repository in (root, root / "packages/Loom"):
                repository.mkdir(parents=True, exist_ok=True)
                subprocess.run(["git", "init", "-q", str(repository)], check=True)
            path = root / "bin"
            path.mkdir()
            for tool in TOOLS:
                (path / tool).symlink_to(shutil.which(tool))
            write_script(path / "swift", 'case " $* " in *" --show-bin-path "*) echo "{}" ;; esac\n'.format(path))
            write_script(path / "loomc-telegram", 'echo "ran $*"\n')
            for environment in ({}, {"LOOM_CLI_NO_BUILD": "1"}):
                with self.subTest(environment):
                    result = subprocess.run(
                        [str(path / "bash"), str(root / "tools/loom/loom"), "docs"],
                        env=dict(environment, PATH=str(path), HOME=str(root)), capture_output=True, text=True)
                    self.assertEqual((result.returncode, result.stdout), (0, "ran docs\n"), result.stderr)


if __name__ == "__main__":
    unittest.main()
