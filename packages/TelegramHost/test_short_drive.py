import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import build


def hold_drive(folder, child):
    with build.short_folder(Path(folder)) as (_, root):
        if child:
            with subprocess.Popen([sys.executable, "-c", "import sys; sys.stdin.readline()"], stdout=subprocess.DEVNULL) as process:
                print(root, flush=True)
                process.wait(timeout=30)
        else:
            print(root, flush=True)
            sys.stdin.readline()


@unittest.skipUnless(os.name == "nt", "Windows drive letters")
class ShortDriveTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.folder = Path(temporary.name).resolve() / "build folder"
        self.cache = self.folder / "out/ModuleCache.noindex/module.pcm"

    def start(self, folder, child=""):
        command = [sys.executable, "-B", "-c", "from test_short_drive import hold_drive; import sys; hold_drive(*sys.argv[1:])", str(folder), child]
        process = subprocess.Popen(command, cwd=Path(__file__).parent, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        self.addCleanup(process.communicate, timeout=15)
        return process

    def test_failure_releases_drive_and_retry_keeps_modules(self):
        with self.assertRaises(InterruptedError):
            with build.short_folder(self.folder) as (_, root):
                self.assertTrue(self.folder.samefile(root))
                self.cache.parent.mkdir(parents=True)
                self.cache.write_bytes(b"compiled")
                raise InterruptedError
        self.assertFalse(Path(root).exists())
        with build.short_folder(self.folder) as (_, retry):
            self.assertEqual(root, retry)
            self.assertEqual(self.cache.read_bytes(), b"compiled")
        self.assertFalse(Path(root).exists())

    def test_occupied_letter_invalidates_only_our_modules(self):
        other = self.folder.parent / "other"
        with build.short_folder(self.folder) as (_, original):
            self.cache.parent.mkdir(parents=True)
            self.cache.touch()
        process = self.start(other)
        root = process.stdout.readline().strip()
        self.assertTrue(other.samefile(root))
        self.assertEqual(root, original)
        with build.short_folder(self.folder) as (_, chosen):
            self.assertNotEqual(root, chosen)
            self.assertFalse(self.cache.exists())
        self.assertTrue(other.samefile(root))
        process.communicate(timeout=15)
        with build.short_folder(self.folder) as (_, retry):
            self.assertEqual(chosen, retry)

    def test_unrecognized_alias_for_same_folder_is_left_alone(self):
        from short_drive import temporary_drive
        self.cache.parent.mkdir(parents=True)
        self.cache.touch()
        with temporary_drive(self.folder, None) as drive:
            (self.folder / "module-cache-drive").write_text(drive)
            attempt = self.start(self.folder)
            output, errors = attempt.communicate(timeout=15)
            self.assertIn("already points to", errors)
            self.assertNotEqual(attempt.returncode, 0)
            self.assertEqual(output, "")
            self.assertTrue(self.folder.samefile(drive + "/"))
            self.assertTrue(self.cache.exists())

    def test_moved_scratch_does_not_reuse_modules_on_the_same_letter(self):
        with build.short_folder(self.folder) as (_, root):
            self.cache.parent.mkdir(parents=True)
            self.cache.touch()
        moved = self.folder.rename(self.folder.with_name("moved"))
        with build.short_folder(moved) as (_, retry):
            self.assertEqual(root, retry)
            self.assertFalse((moved / self.cache.relative_to(self.folder)).exists())

    def test_killed_driver_releases_drive_for_same_scratch(self):
        process = self.start(self.folder)
        root = process.stdout.readline().strip()
        self.assertTrue(self.folder.samefile(root))
        self.cache.parent.mkdir(parents=True)
        self.cache.touch()
        process.kill()
        process.wait(timeout=10)
        retry = self.start(self.folder)
        output, _ = retry.communicate(timeout=15)
        self.assertEqual(output.strip(), root)
        self.assertTrue(self.cache.exists())
        self.assertFalse(Path(root).exists())

    def test_surviving_child_keeps_drive_and_lock(self):
        owner = self.start(self.folder, "child")
        root = owner.stdout.readline().strip()
        self.assertTrue(self.folder.samefile(root))
        owner.kill()
        owner.wait(timeout=10)
        retry = self.start(self.folder)
        try:
            with self.assertRaises(subprocess.TimeoutExpired):
                retry.communicate(timeout=1)
            self.assertTrue(self.folder.samefile(root))
        finally:
            owner.communicate(timeout=10)
        output, _ = retry.communicate(timeout=15)
        self.assertEqual(output.strip(), root)
