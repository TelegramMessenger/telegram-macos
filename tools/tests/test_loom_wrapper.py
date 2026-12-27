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
    def prepare_wrapper(self, folder):
        root = Path(folder).resolve()
        (root / "tools/loom").mkdir(parents=True)
        shutil.copy(LOOM / "loom", root / "tools/loom/loom")
        write_script(root / "tools/loom/require-engine.sh", "exit 0\n")
        (root / "rust/app").mkdir(parents=True)
        (root / "rust/app/.gitignore").write_text("build/\n", encoding="utf-8")
        write_script(root / "rust/app/build.sh",
                     'mkdir -p "$(dirname "$0")/build"\n: > "$(dirname "$0")/build/libloom_bridge.so"\n')
        for repository in (root, root / "packages/Loom"):
            repository.mkdir(parents=True, exist_ok=True)
            subprocess.run(["git", "init", "-q", str(repository)], check=True)
            subprocess.run(["git", "-C", str(repository), "config", "core.quotePath", "true"], check=True)
        path = root / "bin"
        path.mkdir()
        for tool in TOOLS:
            (path / tool).symlink_to(shutil.which(tool))
        write_script(path / "swift", 'case " $* " in *" --show-bin-path "*) echo "{}" ;; esac\n'.format(path))
        write_script(path / "loomc-telegram", 'echo "ran $*"\n')
        return root, path

    def run_wrapper(self, root, path, **environment):
        return subprocess.run(
            [str(path / "bash"), str(root / "tools/loom/loom"), "docs"],
            env=dict(environment, PATH=str(path), HOME=str(root)), capture_output=True, text=True)

    def test_builds_and_reuses_the_cli_without_shasum(self):
        with tempfile.TemporaryDirectory() as folder:
            root, path = self.prepare_wrapper(folder)
            for environment in ({}, {"LOOM_CLI_NO_BUILD": "1"}):
                with self.subTest(environment):
                    result = self.run_wrapper(root, path, **environment)
                    self.assertEqual((result.returncode, result.stdout), (0, "ran docs\n"), result.stderr)

    def test_invalidates_cache_after_edits_and_deletions(self):
        names = ("Words.swift", "Space File.swift", "Слово.swift",
                 "Line\nBreak.swift", "Текст с пробелами.swift")
        cases = [("Loom", name) for name in names]
        cases += [(package, "Sample.swift") for package in
                  ("NumberPluralization", "PlatformServices", "Strings", "LoomCompilerXPC")]
        cases += [("Strings", "Слово.swift"), ("PlatformServices", "Line\nBreak.swift")]
        for package, name in cases:
            for tracked in (True, False):
                with self.subTest(package=package, name=name, tracked=tracked), tempfile.TemporaryDirectory() as folder:
                    root, path = self.prepare_wrapper(folder)
                    repository = root / "packages/Loom" if package == "Loom" else root
                    relative = Path("Sources") / name
                    if package != "Loom":
                        relative = Path("packages") / package / relative
                    source = repository / relative
                    source.parent.mkdir(parents=True, exist_ok=True)
                    source.write_text("first\n", encoding="utf-8")
                    if tracked:
                        subprocess.run(["git", "-C", str(repository), "add", "--", str(relative)], check=True)
                    source.write_text("second\n", encoding="utf-8")
                    built = self.run_wrapper(root, path)
                    self.assertEqual((built.returncode, built.stdout), (0, "ran docs\n"), built.stderr)
                    unchanged = self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1")
                    source.write_text("third\n", encoding="utf-8")
                    changed = self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1")
                    rebuilt = self.run_wrapper(root, path)
                    self.assertEqual((rebuilt.returncode, rebuilt.stdout), (0, "ran docs\n"), rebuilt.stderr)
                    after_rebuild = self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1")
                    source.unlink()
                    deleted = self.run_wrapper(root, path, LOOM_CLI_NO_BUILD="1")
                    self.assertEqual(
                        (unchanged.returncode, changed.returncode, after_rebuild.returncode, deleted.returncode),
                        (0, 3, 0, 3))


if __name__ == "__main__":
    unittest.main()
