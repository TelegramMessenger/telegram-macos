import sys
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).with_name("free-disk.sh")


class FreeDiskTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix="telegram cleanup ")
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name).resolve()
        self.caches = self.root / "CI caches"
        self.reclaimable = self.root / "reclaimable"
        self.reclaimable.touch()
        binaries = self.root / "bin"
        binaries.mkdir()
        df = binaries / "df"
        df.write_text(
            '#!/bin/bash\n'
            'free=$TEST_FREE_GB\n'
            'while IFS= read -r candidate; do\n'
            '    [ -e "$candidate" ] || free=$((free + 10))\n'
            'done < "$TEST_RECLAIMABLE"\n'
            'printf "Filesystem Total Used Available\\nfixture 100 0 %s\\n" "$free"\n'
        )
        df.chmod(0o755)
        self.env = {
            key: value for key, value in os.environ.items()
            if not key.startswith("TELEGRAM_") and key != "CI"
        }
        self.env.update(
            HOME=str(self.root),
            PATH=f"{binaries}:{os.defpath}",
            CI="true",
            TELEGRAM_CACHE_ROOT=str(self.caches),
            TELEGRAM_CACHE_NAMESPACE="Loom",
            TEST_FREE_GB="21",
            TEST_RECLAIMABLE=str(self.reclaimable),
        )

    def make_cache(self, name, modified):
        candidate = self.caches / name
        candidate.mkdir(parents=True)
        os.utime(candidate, (modified, modified))
        with self.reclaimable.open("a") as entries:
            entries.write(f"{candidate}\n")
        return candidate

    def cleanup(self, *args, **environment):
        return subprocess.run(
            ["bash", str(SCRIPT), *args],
            env=dict(self.env, **environment), capture_output=True, text=True,
        )

    @unittest.skipUnless(sys.platform == "darwin", "free-disk.sh dates the Mac CI caches with BSD stat -f")
    def test_preflight_reclaims_old_inactive_caches_until_there_is_space(self):
        active = self.make_cache("Loom/DerivedData", 100)
        oldest = self.make_cache("Stable/DerivedData", 200)
        next_oldest = self.make_cache("Appstore/Cargo", 300)
        recent = self.make_cache("Beta/FrameworkDerivedData", 400)
        outputs = self.root / "build-Stable/telegrammacos.xcarchive"
        uploads = self.root / "telegram-symbols/project/pipeline/stable/pending"
        outputs.mkdir(parents=True)
        uploads.mkdir(parents=True)

        result = self.cleanup()

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("disk: 41 GB free", result.stdout)
        for directory in (oldest, next_oldest):
            self.assertFalse(directory.exists())
        for directory in (active, recent, outputs, uploads):
            self.assertTrue(directory.is_dir())

    @unittest.skipUnless(sys.platform == "darwin", "free-disk.sh dates the Mac CI caches with BSD stat -f")
    def test_postflight_can_reclaim_active_cache_and_preserves_overrides_and_links(self):
        active = self.make_cache("Loom/CompilationCache", 200)
        shared = self.make_cache("Stable/DerivedData", 100)
        local = self.make_cache("worktrees/local/Beta/DerivedData", 100)
        linked = self.caches / "Beta"
        linked.symlink_to(local.parent, target_is_directory=True)
        configured = shared / "configured"
        configured.mkdir()

        result = self.cleanup(
            "--best-effort", TEST_FREE_GB="31", TELEGRAM_DERIVED_DATA_PATH=str(configured),
        )

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("disk: 41 GB free", result.stdout)
        self.assertFalse(active.exists())
        self.assertTrue(configured.is_dir())
        self.assertTrue(local.is_dir())
        self.assertTrue(linked.is_symlink())

    def test_postflight_drops_finished_build_outputs_but_keeps_sources_and_caches(self):
        cache = self.make_cache("Beta/DerivedData", 100)
        build = self.root / "build-Beta"
        source = build / "telegrammacos"
        source.mkdir(parents=True)
        archive = build / "telegrammacos.xcarchive"
        archive.mkdir()
        app = build / "Telegram.app"
        app.mkdir()
        harness = self.root / "build-Beta-HARNESS"
        harness.mkdir()

        self.assertEqual(self.cleanup("--best-effort", TEST_FREE_GB="40").returncode, 0)
        self.assertTrue(source.is_dir())
        self.assertFalse(archive.exists())
        self.assertFalse(app.exists())
        self.assertTrue(harness.is_dir())
        self.assertTrue(cache.is_dir())

        archive.mkdir()
        self.assertEqual(self.cleanup("--best-effort", CI="false", TEST_FREE_GB="40").returncode, 0)
        self.assertTrue(archive.is_dir())

    def test_healthy_postflight_and_local_run_keep_ci_caches(self):
        candidate = self.make_cache("Stable/DerivedData", 100)

        self.assertEqual(self.cleanup("--best-effort", TEST_FREE_GB="40").returncode, 0)
        self.assertEqual(self.cleanup(CI="false").returncode, 1)
        self.assertTrue(candidate.is_dir())

    def test_unresolved_pressure_fails_only_the_preflight(self):
        preflight = self.cleanup()
        postflight = self.cleanup("--best-effort")

        self.assertEqual(preflight.returncode, 1)
        self.assertIn("at least 40 GB is needed", preflight.stderr)
        self.assertEqual(postflight.returncode, 0, postflight.stderr)
        self.assertIn("warning: only 21 GB free", postflight.stderr)


if __name__ == "__main__":
    unittest.main()
