import os
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import check


class CheckTests(unittest.TestCase):
    def test_cargo_builds_into_the_tree_with_the_given_jobs(self):
        self.assertEqual(check.cargo_environment({"CARGO_TARGET_DIR": "elsewhere", "HOME": "home"}, 6), {"HOME": "home", "CARGO_BUILD_JOBS": "6"})

    def test_swift_finds_every_library(self):
        tree = Path("tree")
        found = check.swift_environment({"PATH": "tools"}, tree, "linux")
        self.assertEqual(found["PATH"], "tools")
        self.assertEqual({found[name] for name in check.CRATES}, {str(tree / folder / "target/release") for folder in ("native", "host/gpui", "host/media", "playback")})

    def test_windows_finds_the_window_library_by_its_path(self):
        found = check.swift_environment({"Path": "tools"}, Path("tree"), "win32")
        self.assertEqual(found["Path"].split(os.pathsep), [found["LOOM_HOST_LIBRARY"], "tools"])
        self.assertNotIn("PATH", found)

    def test_only_macos_has_the_parallel_runner(self):
        self.assertIn("run_tests.py", check.test_command("darwin"))
        self.assertEqual(check.test_command("win32"), check.test_command("linux"))


if __name__ == "__main__":
    unittest.main()
