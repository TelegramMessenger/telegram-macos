import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).with_name("cache-paths.sh")
CACHE_VARIABLES = (
    "TELEGRAM_DERIVED_DATA_PATH", "TELEGRAM_FRAMEWORK_DERIVED_DATA_PATH",
    "TELEGRAM_SWIFTPM_CACHE_PATH", "TELEGRAM_CARGO_CACHE_PATH", "TELEGRAM_CAS_PATH",
)


class WorktreeCacheTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.first = self.root / "first checkout"
        self.second = self.root / "second checkout"
        self.first.mkdir()
        self.second.mkdir()
        self.env = {key: value for key, value in os.environ.items() if not key.startswith("TELEGRAM_") and key != "CI"}
        self.env["TELEGRAM_CACHE_ROOT"] = str(self.root / "cache")

    def paths(self, checkout, **environment):
        result = subprocess.run(
            ["bash", "-c", '. "$1"; telegram_configure_caches "$2"; env', "bash", str(SCRIPT), str(checkout)],
            env=dict(self.env, **environment), capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        values = dict(line.split("=", 1) for line in result.stdout.splitlines() if "=" in line)
        return {name: Path(values[name]) for name in CACHE_VARIABLES}

    def test_local_worktrees_never_share_default_caches(self):
        for environment in ({}, {"CI": "false"}, {"TELEGRAM_CACHE_NAMESPACE": "Beta"}):
            with self.subTest(environment=environment):
                first = self.paths(self.first, **environment)
                second = self.paths(self.second, **environment)
                self.assertEqual(first, self.paths(self.first, **environment))
                for name in CACHE_VARIABLES:
                    self.assertNotEqual(first[name], second[name])
                    (first[name] / "library.a").write_text("first")
                    (second[name] / "library.a").write_text("second")
                    self.assertEqual((first[name] / "library.a").read_text(), "first")

    def test_ci_keeps_shared_configuration_caches(self):
        first = self.paths(self.first, CI="true", TELEGRAM_CACHE_NAMESPACE="Beta")
        self.assertEqual(first, self.paths(self.second, CI="true", TELEGRAM_CACHE_NAMESPACE="Beta"))
        self.assertEqual(first["TELEGRAM_CARGO_CACHE_PATH"], self.root / "cache/Beta/Cargo")

    def test_symlinked_checkout_keeps_same_cache(self):
        linked = self.root / "linked"
        linked.symlink_to(self.first, target_is_directory=True)
        self.assertEqual(self.paths(self.first), self.paths(linked))


if __name__ == "__main__":
    unittest.main()
