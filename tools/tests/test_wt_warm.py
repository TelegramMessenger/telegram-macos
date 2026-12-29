#!/usr/bin/env python3
"""Exercise the actual warm lease/release command with an isolated local origin."""
import os
from pathlib import Path
import shutil
import shlex
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "wt-warm.sh"


@unittest.skipUnless(os.name == "posix" and shutil.which("git") and shutil.which("bash"), "warm worktree tool needs Bash and Git")
class WarmWorktreeTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.app = self.root / "app"
        self.origin = self.root / "origin.git"
        self.cache = self.root / "cache"
        self.work = self.root / "work"
        self.second = self.root / "second"
        self.git("init", "--bare", "-q", self.origin, cwd=self.root)
        self.git("init", "-b", "loom", "-q", self.app, cwd=self.root)
        self.git("config", "user.email", "fixture@example.invalid")
        self.git("config", "user.name", "Fixture")
        (self.app / "tools").mkdir()
        shutil.copy2(SCRIPT, self.app / "tools/wt-warm.sh")
        (self.app / ".gitignore").write_text(".build/\ntmp/\n")
        (self.app / ".gitmodules").write_text("")
        (self.app / "Sources").mkdir()
        (self.app / "Sources/Existing.swift").write_text("struct Existing {}\n")
        self.git("add", ".")
        self.git("commit", "-qm", "fixture")
        self.git("remote", "add", "origin", self.origin)
        self.git("push", "-q", "-u", "origin", "loom")
        # These are actual generated input paths from link_inputs, not tracked source.
        for path in ("Resources/hls", "packages/WalletBackupCrypto"):
            folder = self.app / path
            folder.mkdir(parents=True)
            (folder / "shared").write_text(path)
        self.env = dict(os.environ, TM_CACHE=str(self.cache), TM_WARM_SLOTS="1",
                        TELEGRAMMACOS_MAIN=str(self.app))
        self.lease(self.work)

    def git(self, *args, cwd=None):
        return subprocess.run(["git", *map(str, args)], cwd=cwd or self.app,
                              check=True, capture_output=True, text=True, timeout=30)

    def command(self, *args):
        return subprocess.run(["bash", str(self.app / "tools/wt-warm.sh"), *map(str, args)],
                              cwd=self.app, env=self.env, capture_output=True, text=True, timeout=30)

    def lease(self, name):
        result = self.command(name)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(name.is_symlink())

    def release(self, *args):
        return self.command("--release", self.work, *args)

    def refused(self, message):
        result = self.release()
        self.assertEqual(result.returncode, 1, (result.stdout, result.stderr))
        self.assertIn(message, result.stderr)
        self.assertTrue(self.work.is_symlink())
        self.assertEqual((self.cache / "slots/1.lease").read_text().strip(), str(self.work))

    def test_never_staged_source_and_test_refuse_normal_release(self):
        source = self.work / "Sources/NewFeature.swift"
        source.write_text("struct NewFeature {}\n")
        tests = self.work / "Tests"
        tests.mkdir()
        regression = tests / "NewFeatureTests.swift"
        regression.write_text("struct NewFeatureTests {}\n")
        odd = self.work / "Sources/line\nbreak.swift"
        odd.write_text("odd file")
        self.refused("untracked files")
        self.assertEqual(odd.read_text(), "odd file")
        self.assertEqual(source.read_text(), "struct NewFeature {}\n")
        self.assertEqual(regression.read_text(), "struct NewFeatureTests {}\n")
        unavailable = self.command(self.second)
        self.assertNotEqual(unavailable.returncode, 0)
        self.assertFalse(self.second.exists())

    def test_tracked_staged_and_unstaged_changes_still_refuse(self):
        existing = self.work / "Sources/Existing.swift"
        existing.write_text("struct Changed {}\n")
        self.refused("uncommitted changes")
        self.git("add", "Sources/Existing.swift", cwd=self.work)
        self.refused("uncommitted changes")
        self.git("reset", "--hard", "HEAD", cwd=self.work)
        self.assertEqual(self.release().returncode, 0)

    def test_retained_caches_and_exact_shared_links_allow_release(self):
        slot = self.work.resolve()
        for name in (".build", ".tc", "tmp", "Sources/.tc"):
            folder = self.work / name
            folder.mkdir()
            (folder / "value").write_text(name)
        for name in ("Resources/hls", "packages/WalletBackupCrypto"):
            self.assertTrue((self.work / name).is_symlink())
        self.assertEqual(self.release().returncode, 0)
        self.assertFalse(self.work.exists())
        self.lease(self.second)
        self.assertEqual(self.second.resolve(), slot)
        for name in (".build", ".tc", "tmp", "Sources/.tc"):
            self.assertEqual((self.second / name / "value").read_text(), name)
        for name in ("Resources/hls", "packages/WalletBackupCrypto"):
            self.assertEqual((self.second / name).resolve(), (self.app / name).resolve())
            self.assertEqual((self.app / name / "shared").read_text(), name)

    def test_user_replacement_of_shared_link_is_not_exempt(self):
        entry = self.work / "Resources/hls"
        entry.unlink()
        entry.mkdir()
        (entry / "new-source").write_text("local work")
        self.refused("untracked files")
        self.assertEqual((entry / "new-source").read_text(), "local work")
        (entry / "new-source").unlink()
        entry.rmdir()
        replacement = self.root / "different"
        replacement.mkdir()
        entry.symlink_to(replacement, target_is_directory=True)
        self.refused("untracked files")
        self.assertEqual(entry.resolve(), replacement)

    def test_failed_untracked_scan_keeps_the_lease(self):
        # Fail only the new read-only scan, delegating every other Git command.
        bin = self.root / "bin"
        bin.mkdir()
        git = bin / "git"
        real = shlex.quote(shutil.which("git"))
        git.write_text(f'#!/bin/sh\nif [ "$3" = ls-files ] && [ "$4" = --others ]; then exit 73; fi\nexec {real} "$@"\n')
        git.chmod(0o755)
        self.env["PATH"] = str(bin) + os.pathsep + self.env["PATH"]
        self.refused("could not check")

    def test_force_deliberately_releases_dirty_slot(self):
        source = self.work / "Sources/Discard.swift"
        source.write_text("temporary source")
        slot = self.work.resolve()
        result = self.release("--force")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(self.work.exists())
        self.assertTrue((slot / "Sources/Discard.swift").exists())
        self.lease(self.second)
        self.assertEqual(self.second.resolve(), slot)
        self.assertFalse((self.second / "Sources/Discard.swift").exists())


if __name__ == "__main__":
    unittest.main()
