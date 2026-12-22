import runpy
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

changed_files = runpy.run_path(str(Path(__file__).resolve().parents[1] / "tgcheck"))["changed_files"]


def git(root, *args):
    return subprocess.check_output([
        "git", "-C", str(root), "-c", "user.name=Test", "-c", "user.email=test@example.org",
        "-c", "commit.gpgSign=false", *args
    ], text=True).strip()


class ChangedFilesTests(unittest.TestCase):
    def test_changed_swift_paths_in_checkout_and_dictator(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            nested = root / "tools/agent-harness"
            nested.mkdir(parents=True)
            git(root, "init", "-q")
            git(nested, "init", "-q")
            expected = []
            for repo, folder in [(nested, "Packages"), (root, "packages")]:
                sources = repo / folder
                sources.mkdir()
                tracked = sources / "Экран.swift"
                tracked.touch()
                git(repo, "add", folder)
                git(repo, "commit", "-qm", "Base")
                if repo == nested:
                    git(root, "update-index", "--add", "--cacheinfo",
                        "160000", git(nested, "rev-parse", "HEAD"), "tools/agent-harness")
                tracked.write_text("let value = 1\n")
                added = sources / "Меню 1.swift"
                added.touch()
                (sources / "Текст.txt").touch()
                expected.extend(path.relative_to(root).as_posix() for path in (tracked, added))

            (nested / "Outside.swift").touch()
            with patch.dict(changed_files.__globals__, ROOT=directory):
                for quoted in ("true", "false"):
                    with self.subTest(quotePath=quoted):
                        for repo in (root, nested):
                            git(repo, "config", "core.quotePath", quoted)
                        self.assertEqual(changed_files("HEAD"), sorted(expected))


if __name__ == "__main__":
    unittest.main()
