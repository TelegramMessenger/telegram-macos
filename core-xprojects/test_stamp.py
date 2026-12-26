import contextlib
import io
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE / "calls")]
import calls
import stamp


def git(folder, *arguments):
    subprocess.run(["git", "-C", str(folder), "-c", "user.name=a", "-c", "user.email=a@b.c", "-c", "protocol.file.allow=always", *arguments], check=True, capture_output=True)


def repository(folder, **files):
    folder.mkdir(parents=True)
    git(folder, "init", "-q")
    git(folder, "config", "core.autocrlf", "false")
    for name, text in files.items():
        (folder / name.replace("_", ".")).write_text(text)
    git(folder, "add", ".")
    git(folder, "commit", "-qm", "first")
    return folder


class StampTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        self.addCleanup(scratch.cleanup)
        self.folder = Path(scratch.name).resolve()
        self.inner = repository(self.folder / "inner", code_c="one")
        self.outer = repository(self.folder / "outer", build_sh="make", read_md="words", flags_txt="-O2")
        git(self.outer, "submodule", "add", "-q", str(self.inner), "library")
        (self.outer / "own folder").mkdir()
        (self.outer / "own folder/a b.c").write_text("two")
        git(self.outer, "add", ".")
        git(self.outer, "commit", "-qm", "library")

    def digest(self):
        return stamp.digest([self.outer / "library", self.outer / "build.sh", self.outer / "own folder"], "x64")

    def changes(self, change):
        before = self.digest()
        change()
        self.assertTrue(before and self.digest())
        return before != self.digest()

    def test_only_what_the_build_reads_counts(self):
        self.assertFalse(self.changes(lambda: (self.outer / "flags.txt").write_text("-O3")))
        self.assertFalse(self.changes(lambda: (self.outer / "own folder/read.md").write_text("words")))
        self.assertFalse(self.changes(lambda: os.utime(self.outer / "own folder/a b.c", (1, 1))))
        self.assertTrue(self.changes(lambda: (self.outer / "build.sh").write_text("make all")))
        self.assertTrue(self.changes(lambda: (self.outer / "own folder/a b.c").write_text("three")))
        self.assertTrue(self.changes(lambda: (self.outer / "own folder/new.c").write_text("four")))
        self.assertTrue(self.changes(lambda: (self.outer / "own folder/a b.c").unlink()))
        self.assertNotEqual(stamp.digest([self.outer / "build.sh"], "x64"), stamp.digest([self.outer / "build.sh"], "arm64"))

    def test_a_commit_of_the_same_files_changes_nothing(self):
        (self.outer / "own folder/new.c").write_text("four")
        (self.outer / "own folder/a b.c").write_text("three")
        self.assertFalse(self.changes(lambda: (git(self.outer, "add", "."), git(self.outer, "commit", "-qm", "second"))))

    def test_submodules_count_with_their_revision_and_their_open_changes(self):
        whole = lambda: stamp.digest([self.outer])
        found = {whole()}
        (self.outer / "library/code.c").write_text("changed")
        found.add(whole())
        self.assertTrue(self.changes(lambda: (self.outer / "library/code.c").write_text("again")))
        found.add(whole())
        self.assertFalse(self.changes(lambda: (git(self.outer / "library", "commit", "-qam", "next"), git(self.outer, "add", "library"))))
        self.assertEqual(len(found), 3)
        self.assertIn(whole(), found)

    def build(self, library, digests, fails=False):
        if stamp.is_current(library, library / "SHA256SUMS", *digests):
            return False
        stamp.clear(library)
        stamp.begin(library)
        if fails:
            return None
        (library / "SHA256SUMS").touch()
        stamp.finish(library, *digests)
        return True

    def test_a_library_is_built_once_and_again_after_a_change(self):
        library = self.folder / "build/x64"
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertTrue(self.build(library, [self.digest()]))
            self.assertFalse(self.build(library, [self.digest()]))
            (self.outer / "build.sh").write_text("make all")
            self.assertIsNone(self.build(library, [self.digest()], fails=True))
            self.assertEqual(stamp.saved(library), [])
            self.assertTrue(self.build(library, [self.digest()]))
            self.assertFalse(self.build(library, [self.digest()]))

    def test_a_library_interrupted_after_its_ready_file_is_rebuilt(self):
        library = self.folder / "build/x64"
        stamp.begin(library)
        (library / "SHA256SUMS").touch()
        partial = library / "partial"
        partial.touch()
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertTrue(self.build(library, ["known"]))
            self.assertFalse(partial.exists())
            self.assertFalse((library / stamp.UNFINISHED).exists())
            self.assertFalse(self.build(library, ["known"]))

    def test_an_unfinished_marker_overrides_a_saved_stamp(self):
        library = self.folder / "build/x64"
        stamp.begin(library)
        ready = library / "SHA256SUMS"
        ready.touch()
        stamp.finish(library, "known")
        (library / stamp.UNFINISHED).touch()
        for digest in ("known", ""):
            with self.subTest(digest=digest):
                self.assertFalse(stamp.is_current(library, ready, digest))

    def test_a_library_without_a_stamp_stays_and_strange_folders_are_left_alone(self):
        library = self.folder / "old"
        library.mkdir()
        with self.assertRaisesRegex(SystemExit, "is there already"):
            self.build(library, ["new"])
        (library / "SHA256SUMS").touch()
        with contextlib.redirect_stdout(io.StringIO()) as said:
            self.assertFalse(self.build(library, ["new"]))
        self.assertEqual(len(said.getvalue().splitlines()), 1)
        self.assertEqual([file.name for file in library.iterdir()], ["SHA256SUMS"])

    def test_a_folder_git_cannot_read_never_throws_a_library_away(self):
        with patch.object(stamp.subprocess, "run", side_effect=FileNotFoundError):
            self.assertEqual(self.digest(), "")
        library = self.folder / "library"
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertTrue(self.build(library, ["known"]))
            self.assertFalse(self.build(library, [""]))
        self.assertEqual(stamp.saved(library), ["known"])

    def test_calls_are_only_linked_again_when_only_our_engine_changed(self):
        output, steps = self.folder / "calls", []

        def finished(output, known, environment):
            steps.append("link")
            (output / "build/calls").mkdir(parents=True, exist_ok=True)

        def run(libraries, engine):
            steps.clear()
            with patch.object(calls.sys, "platform", "linux"), patch.object(calls.sys, "argv", ["calls.py", str(output), "--arch", "x64", "--jobs", "1"]), patch.object(calls, "digests", return_value=(libraries, engine)), \
                    patch.object(calls, "check"), patch.object(calls, "values", return_value={"machine": "x86_64", "target": "x"}), patch.object(calls, "clean_environment"), patch.object(calls, "link_headers"), \
                    patch.object(calls, "build", side_effect=lambda name, *_: steps.append(name)), patch.object(calls, "prepare"), patch.object(calls, "build_calls", side_effect=finished), contextlib.redirect_stdout(io.StringIO()):
                calls.main()
            return list(steps)

        whole = [*calls.RECIPES, "link"]
        self.assertEqual(run("one", "a"), whole)
        self.assertEqual(run("one", "a"), [])
        self.assertEqual(run("one", "b"), ["link"])
        self.assertEqual(run("one", "b"), [])
        self.assertEqual(run("two", "b"), whole)
        shutil.rmtree(output / "x64/build")
        self.assertEqual(run("two", "c"), whole)

    def test_every_library_names_sources_that_git_knows(self):
        for names, own in ((tuple(calls.RECIPES), calls.own_files(calls.WINDOWS_ONLY)), (calls.FFMPEG, [calls.HERE / "calls.py"])):
            with patch.object(stamp, "digest", side_effect=lambda paths, *_: self.assertTrue(paths) or [str(path) for path in paths]):
                for path in calls.digests(names, own)[0]:
                    self.assertIn(calls.REPO, Path(path).parents)
                    self.assertNotIn("{version}", path)


if __name__ == "__main__":
    unittest.main()
