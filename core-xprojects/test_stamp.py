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
import calls_windows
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

    def test_one_listing_keeps_edits_even_to_tracked_files_matching_gitignore(self):
        repo = repository(self.folder / "sources", keep_c="old", remove_c="old", clean_c="same")
        (repo / ".gitignore").write_text("keep.c\nignored.c\n")
        (repo / "keep.c").write_text("new")
        (repo / "remove.c").unlink()
        (repo / "new file.c").write_text("added")
        (repo / "ignored.c").write_text("ignored")
        before = stamp.contents(repo)
        self.assertEqual(set(before), {".gitignore", "keep.c", "clean.c", "new file.c"})
        git(repo, "add", "-A")
        self.assertEqual(stamp.contents(repo), before)

    def test_symlink_hash_follows_the_link_not_the_target(self):
        repo = repository(self.folder / "links", first_c="same", second_c="same", third_c="same")
        git(repo, "config", "core.symlinks", "true")
        link = repo / "shared.c"
        try:
            link.symlink_to("first.c")
        except OSError as error:
            if sys.platform == "win32" and getattr(error, "winerror", None) == 1314:
                self.skipTest("Windows symlink privilege is unavailable")
            raise
        git(repo, "add", ".")
        git(repo, "commit", "-qm", "link")
        def retarget(name):
            link.unlink()
            link.symlink_to(name)
            return stamp.digest([repo], "x64")
        second = retarget("second.c")
        third = retarget("third.c")
        self.assertNotEqual(second, third)
        before = stamp.contents(repo)
        git(repo, "add", "shared.c")
        self.assertEqual(before, stamp.contents(repo))
        self.assertEqual(third, stamp.digest([repo], "x64"))
        git(repo, "commit", "-qm", "retarget")
        self.assertEqual(third, stamp.digest([repo], "x64"))
        dangling = retarget("missing.c")
        self.assertIn("shared.c", stamp.contents(repo))
        git(repo, "add", "shared.c")
        self.assertEqual(dangling, stamp.digest([repo], "x64"))
        absolute = retarget(str(repo / "first.c"))
        git(repo, "add", "shared.c")
        self.assertEqual(absolute, stamp.digest([repo], "x64"))

    def test_directory_symlink_is_hashed_as_a_link(self):
        repo = repository(self.folder / "directory-link", first_c="one")
        (repo / "dir").mkdir()
        (repo / "dir" / "code.c").write_text("two")
        link = repo / "shared"
        git(repo, "config", "core.symlinks", "true")
        try:
            link.symlink_to("dir", target_is_directory=True)
        except OSError as error:
            if sys.platform == "win32" and getattr(error, "winerror", None) == 1314:
                self.skipTest("Windows symlink privilege is unavailable")
            raise
        before = stamp.contents(link)
        self.assertEqual(set(before), {"shared"})
        git(repo, "add", "shared")
        self.assertEqual(before, stamp.contents(link))

    def test_plain_file_symlink_checkout_keeps_git_blob_hash(self):
        repo = repository(self.folder / "plain-link", first_c="one", second_c="two")
        git(repo, "config", "core.symlinks", "false")
        link = repo / "shared.c"
        link.write_bytes(b"first.c")
        blob = stamp.git(repo, "hash-object", "-w", "--stdin", text=b"first.c").decode().strip()
        git(repo, "update-index", "--add", "--cacheinfo", "120000", blob, "shared.c")
        git(repo, "commit", "-qm", "plain link")
        self.assertEqual(stamp.contents(repo)["shared.c"], blob)
        link.write_bytes(b"second.c")
        dirty = stamp.digest([repo], "x64")
        git(repo, "add", "shared.c")
        self.assertEqual(dirty, stamp.digest([repo], "x64"))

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

        def finished(output, known, environment, preparation=None):
            steps.append("link")
            (output / "build/calls").mkdir(parents=True, exist_ok=True)
            (output / "lib/libcall_media.so").write_text("ok")

        def build(name, folder, *_):
            steps.append(name)
            if name == "ffmpeg":
                (folder / "lib/libavcodec.a").write_text("ok")

        def run(libraries, engine):
            steps.clear()
            with patch.object(calls.sys, "platform", "linux"), patch.object(calls.sys, "argv", ["calls.py", str(output), "--arch", "x64", "--jobs", "1"]), patch.object(calls, "digests", return_value=(libraries, engine)), \
                    patch.object(calls, "check"), patch.object(calls, "values", return_value={"machine": "x86_64", "target": "x", "formats": ""}), patch.object(calls, "clean_environment"), patch.object(calls, "publish_headers"), \
                    patch.object(calls, "build", side_effect=build), patch.object(calls, "prepare"), patch.object(calls, "build_calls", side_effect=finished), contextlib.redirect_stdout(io.StringIO()):
                calls.main()
            return list(steps)

        whole = [*calls.RECIPES, "link"]
        self.assertEqual(run("one", "a"), whole)
        self.assertEqual(run("one", "a"), [])
        self.assertEqual(run("one", "b"), ["link"])
        self.assertEqual(run("one", "b"), [])
        (output / "x64/lib/libcall_media.so").unlink()
        self.assertEqual(run("one", "b"), whole)
        self.assertTrue((output / "x64/lib/libcall_media.so").is_file())
        self.assertEqual(run("one", "b"), [])
        (output / "x64/lib/libavcodec.a").unlink()
        self.assertEqual(run("one", "c"), whole)
        self.assertTrue((output / "x64/lib/libavcodec.a").is_file())
        self.assertEqual(run("one", "c"), [])
        self.assertEqual(run("two", "b"), whole)
        shutil.rmtree(output / "x64/build")
        self.assertEqual(run("two", "c"), whole)

    def test_calls_leaves_an_unmanaged_cache_alone(self):
        output = self.folder / "unmanaged"
        folder = output / "x64"
        library = folder / "lib/libcall_media.so"
        library.parent.mkdir(parents=True)
        library.write_text("ok")
        manifest = folder / "SHA256SUMS"
        with contextlib.redirect_stdout(io.StringIO()):
            calls.finish(folder, "x64", 0, ("",))
        self.assertFalse((folder / stamp.NAME).exists())
        before = manifest.read_bytes()
        with patch.object(calls.sys, "platform", "linux"), patch.object(calls.sys, "argv", ["calls.py", str(output), "--arch", "x64"]), patch.object(calls, "digests", return_value=("known", "engine")), \
                patch.object(calls, "check") as check, patch.object(calls, "values", return_value={"formats": ""}), patch.object(calls, "clean_environment"), contextlib.redirect_stdout(io.StringIO()):
            calls.main()
            check.assert_not_called()
            library.unlink()
            with self.assertRaisesRegex(SystemExit, "is there already"):
                calls.main()
            check.assert_called_once()
        self.assertEqual(manifest.read_bytes(), before)
        self.assertFalse((folder / stamp.NAME).exists())
        self.assertFalse((folder / stamp.UNFINISHED).exists())

    def test_unreadable_or_empty_calls_manifest_is_not_ready(self):
        output = self.folder / "bad-manifest"
        folder = output / "x64"
        folder.mkdir(parents=True)
        manifest = folder / "SHA256SUMS"
        stamp.finish(folder, "known", "engine")
        original = Path.read_text

        def unreadable(path, *args, **kwargs):
            if path == manifest:
                raise PermissionError("test")
            return original(path, *args, **kwargs)

        with patch.object(calls.sys, "platform", "linux"), patch.object(calls.sys, "argv", ["calls.py", str(output), "--arch", "x64"]), patch.object(calls, "digests", return_value=("known", "engine")), \
                patch.object(calls, "check", side_effect=SystemExit("preflight")):
            for data in (b"", b"invalid", b"\xff"):
                manifest.write_bytes(data)
                with self.assertRaisesRegex(SystemExit, "preflight"):
                    calls.main()
            with patch.object(Path, "read_text", unreadable), self.assertRaisesRegex(SystemExit, "preflight"):
                calls.main()
        self.assertEqual(stamp.saved(folder), ["known", "engine"])

    def test_ffmpeg_rebuilds_when_a_finished_cache_loses_a_library(self):
        output, recipes = self.folder / "ffmpeg", []

        def build(name, folder, *_):
            recipes.append(name)
            for path in calls.ARCHIVES[name]:
                (folder / "lib" / Path(path).name).write_text("ok")
            licence = folder / "build" / calls.FFMPEG_LICENCES[name]
            licence.parent.mkdir(parents=True, exist_ok=True)
            licence.write_text(name)
            if name == "ffmpeg":
                header = folder / "build/ffmpeg/libavutil/avutil.h"
                header.parent.mkdir(parents=True, exist_ok=True)
                header.write_text("ok")

        def run():
            recipes.clear()
            with patch.object(calls.sys, "platform", "linux"), patch.object(calls.sys, "argv", ["calls.py", str(output), "--arch", "x64", "--ffmpeg"]), patch.object(calls, "digests", return_value=("known",)), \
                    patch.object(calls, "check"), patch.object(calls, "values", return_value={"machine": "x86_64", "target": "x", "formats": ""}), patch.object(calls, "clean_environment"), \
                    patch.object(calls, "build", side_effect=build), contextlib.redirect_stdout(io.StringIO()):
                calls.main()
            return list(recipes)

        self.assertEqual(run(), list(calls.FFMPEG))
        self.assertEqual(run(), [])
        missing = output / "x64/lib/libavcodec.a"
        missing.unlink()
        self.assertEqual(run(), list(calls.FFMPEG))
        self.assertTrue(missing.is_file())
        self.assertEqual(run(), [])
        header = output / "x64/include/libavutil/avutil.h"
        header.unlink()
        self.assertEqual(run(), list(calls.FFMPEG))
        self.assertTrue(header.is_file())
        self.assertEqual(run(), [])
        cache = output / "x64"
        licences = {name: name.encode() for name in calls.FFMPEG}
        self.assertEqual(calls.ffmpeg_licences(cache, calls.FFMPEG), licences)
        missing_licence = cache / "licenses" / calls.FFMPEG_LICENCES["ffmpeg"]
        missing_licence.unlink()
        with self.assertRaisesRegex(SystemExit, "Cannot read the licences"):
            calls.ffmpeg_licences(cache, calls.FFMPEG)
        self.assertEqual(run(), list(calls.FFMPEG))
        self.assertEqual(calls.ffmpeg_licences(cache, calls.FFMPEG), licences)
        self.assertEqual(run(), [])
        stamp.finish(cache / "licenses", "wrong")
        self.assertEqual(run(), list(calls.FFMPEG))
        self.assertEqual(calls.ffmpeg_licences(cache, calls.FFMPEG), licences)
        self.assertEqual(run(), [])

    def test_a_calls_relink_retries_the_link_unless_a_recorded_library_is_missing(self):
        for name, module, platform_name, patches in (
            ("linux", calls, "linux", {"check": None, "values": {"machine": "x86_64", "target": "x", "formats": ""}, "clean_environment": {}, "publish_headers": None, "prepare": None}),
            ("windows", calls_windows, "win32", {"check": None, "visual_studio": {}, "clean_environment": {"PATH": ""}, "swift_first": "", "zlib": Path("z"), "prepare": None, "copy_headers": None, "pkg_config": "pkg"}),
        ):
            with self.subTest(system=name):
                output, steps = self.folder / f"calls-{name}", []
                media = "call_media.dll" if name == "windows" else "libcall_media.so"
                opus = "opus.lib" if name == "windows" else "libopus.a"

                def build(recipe, folder, *_):
                    steps.append(recipe)
                    if recipe == "opus":
                        (folder / "lib" / opus).write_text("ok")

                def prepare_lib(folder, known, environment):
                    (folder / "build/calls").mkdir(parents=True, exist_ok=True)
                    (folder / "lib").mkdir(parents=True, exist_ok=True)
                    (folder / "lib" / media).write_text("ok")

                def run(libraries, engine, fail_link=False):
                    steps.clear()
                    def build_calls(folder, known, environment, preparation=None):
                        steps.append("link")
                        if fail_link:
                            (folder / "lib" / media).write_text("broken")
                            raise SystemExit("check failed")
                        prepare_lib(folder, known, environment)

                    with contextlib.ExitStack() as stack:
                        stack.enter_context(patch.dict(os.environ))
                        stack.enter_context(patch.object(module.sys, "platform", platform_name))
                        stack.enter_context(patch.object(module.sys, "argv", [f"{name}.py", str(output), "--arch", "x64", "--jobs", "1"]))
                        stack.enter_context(patch.object(module, "digests", return_value=(libraries, engine)))
                        stack.enter_context(patch.object(module, "build", side_effect=build))
                        stack.enter_context(patch.object(module, "build_calls", side_effect=build_calls))
                        for attr, value in patches.items():
                            stack.enter_context(patch.object(module, attr, return_value=value))
                        if name == "windows":
                            stack.enter_context(patch.object(module.shutil, "copy"))
                        stack.enter_context(contextlib.redirect_stdout(io.StringIO()))
                        if fail_link:
                            with self.assertRaisesRegex(SystemExit, "check failed"):
                                module.main()
                        else:
                            module.main()
                    return list(steps)

                whole = [*module.RECIPES, "link"]
                self.assertEqual(run("one", "a"), whole)
                self.assertEqual(run("one", "b", fail_link=True), ["link"])
                self.assertTrue((output / "x64" / stamp.UNFINISHED).is_file())
                self.assertFalse(stamp.is_current(output / "x64", output / "x64/SHA256SUMS", "one", "a"))
                self.assertEqual(run("one", "a"), ["link"])
                self.assertFalse((output / "x64" / stamp.UNFINISHED).exists())
                self.assertEqual(stamp.saved(output / "x64"), ["one", "a"])
                self.assertEqual(run("one", "a"), [])
                (output / "x64/lib" / media).unlink()
                self.assertEqual(run("one", "a"), whole)
                (output / "x64/lib" / opus).write_bytes(b"")
                self.assertEqual(run("one", "c"), whole)
                self.assertEqual((output / "x64/lib" / opus).read_text(), "ok")
                self.assertEqual(run("one", "c"), [])

    def test_every_library_names_sources_that_git_knows(self):
        for names, own in ((tuple(calls.RECIPES), calls.own_files(calls.WINDOWS_ONLY)), (calls.FFMPEG, [calls.HERE / "calls.py"])):
            with patch.object(stamp, "digest", side_effect=lambda paths, *_: self.assertTrue(paths) or [str(path) for path in paths]):
                for path in calls.digests(names, own)[0]:
                    self.assertIn(calls.REPO, Path(path).parents)
                    self.assertNotIn("{version}", path)


if __name__ == "__main__":
    unittest.main()
