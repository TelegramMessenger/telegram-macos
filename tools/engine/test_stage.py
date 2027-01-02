import contextlib
import hashlib
import http.server
import io
import json
import os
import platform
import re
import runpy
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import zipfile
from pathlib import Path
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import files
import generated
import stage

SECTION = b"--- a/one.swift\n+++ b/one.swift\n@@ -3,5 +3,5 @@\n three\n four\n-five\n+FIVE\n six\n seven\n"
NUMBERS = b"one\ntwo\nthree\nfour\nfive\nsix\nseven\neight\n"
CHANGED = NUMBERS.replace(b"five", b"FIVE")


class FolderTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)

    def put(self, name, data=b""):
        path = self.root / name
        files.extended(path).parent.mkdir(parents=True, exist_ok=True)
        files.extended(path).write_bytes(data)
        return path

    def git(self, *arguments):
        identity = ("-c", "user.name=test", "-c", "user.email=", "-c", "commit.gpgsign=false", "-c", "core.autocrlf=false")
        return subprocess.run(["git", *identity, *arguments], cwd=self.root, check=True, capture_output=True).stdout.decode().strip()


@unittest.skipUnless(sys.platform == "linux" and shutil.which("swift"), "needs Swift on Linux")
class SwiftEnvironmentTests(FolderTests):
    def test_swift_runs_with_a_private_ascii_tmpdir(self) -> None:
        source = self.root / "кириллица"
        source.mkdir()
        environment = os.environ | {"TMPDIR": str(source)}
        result = stage.run(
            "swift", "-e", 'import Foundation; print(ProcessInfo.processInfo.environment["TMPDIR"]!)',
            env=environment, capture_output=True, encoding="utf-8",
        )
        temporary = result.stdout.strip()
        self.assertTrue(temporary and temporary.isascii())
        self.assertFalse(Path(temporary).exists())
        self.assertEqual(environment["TMPDIR"], str(source))
        self.assertTrue(source.is_dir())


class NewlineTests(FolderTests):
    def test_text_gets_unix_newlines_and_binary_data_stays(self):
        self.assertEqual(files.unix_newlines(b"a\r\nb\rc\n"), b"a\nb\rc\n")
        self.assertEqual(files.unix_newlines(b"a\rb\r"), b"a\rb\r")
        self.assertEqual(files.unix_newlines(b"\x89PNG\r\n\0"), b"\x89PNG\r\n\0")

    def test_unix_text_skips_replacement(self):
        class UnixText(bytes):
            def replace(self, *args):
                raise AssertionError("unexpected replacement")

        text = UnixText(b"a\nb\n")
        self.assertIs(files.unix_newlines(text), text)

    def test_reading_and_writing_never_adds_carriage_returns(self):
        path = self.put("strings", "\ufeffключ\r\n".encode("utf-16-le"))
        self.assertEqual(path.read_bytes(), "\ufeffключ\r\n".encode("utf-16-le"))
        files.write(path, "а\nб\n")
        self.assertEqual(path.read_bytes(), "а\nб\n".encode())
        self.put("windows", b"a\r\nb")
        self.assertEqual(files.read(self.root / "windows"), "a\nb")

    def test_folder_written_by_another_script_gets_unix_newlines(self):
        self.put("app/deep/a.loom", b"a\r\nb\r\n")
        self.put("app/b.png", b"\r\n\0")
        files.use_unix_newlines(self.root / "app")
        self.assertEqual([(self.root / "app" / name).read_bytes() for name in ("deep/a.loom", "b.png")], [b"a\nb\n", b"\r\n\0"])


class CopyTests(FolderTests):
    def test_copy_skips_build_products_and_notes(self):
        for name in ("Sources/a.swift", ".build/x", "target/x", "BUILD", "build.rs", "Package.swift", "README.md", "extra/keep.txt"):
            self.put(f"from/{name}", b"x\r\n")
        files.copy(self.root / "from", self.root / "to", excluded=("extra",))
        self.assertEqual(files.listed(self.root / "to"), {"Sources/a.swift", "build.rs"})
        self.assertEqual((self.root / "to/Sources/a.swift").read_bytes(), b"x\n")

    def test_copy_makes_each_directory_once_and_single_file_makes_parent(self):
        for index in range(10):
            self.put(f"from/f{index}.txt", f"{index}\n".encode())
        target = self.root / "to"
        mkdir = Path.mkdir
        seen = []

        def record(path, *args, **kwargs):
            seen.append(path)
            return mkdir(path, *args, **kwargs)

        with patch.object(Path, "mkdir", record):
            files.copy(self.root / "from", target)
        self.assertEqual(seen, [files.extended(target)])
        self.assertEqual(len(files.listed(target)), 10)
        nested = self.root / "single/nested/f0.txt"
        files.copy(self.root / "from/f0.txt", nested)
        self.assertEqual(nested.read_bytes(), b"0\n")

    def test_links_checked_out_as_text_are_followed(self):
        self.put("repo/shared/a.h", b"header")
        link = self.put("repo/include/a.h", b"../shared/a.h")
        folder = self.put("repo/include/all", b"../shared")
        files.copy(self.root / "repo/include", self.root / "to", linked={link, folder})
        self.assertEqual((self.root / "to/a.h").read_bytes(), b"header")
        self.assertEqual((self.root / "to/all/a.h").read_bytes(), b"header")

    def test_a_chain_of_text_links_is_followed_to_its_end(self):
        first = self.put("repo/chain/a.h", b"../mid/b.h")
        second = self.put("repo/mid/b.h", b"../end/c.h")
        self.put("repo/end/c.h", b"header")
        files.copy(self.root / "repo/chain", self.root / "to", linked={first, second})
        self.assertEqual((self.root / "to/a.h").read_bytes(), b"header")

    def test_a_cycle_of_text_links_is_refused(self):
        self.git("init", "-q")
        for name, target in (("pair/a.h", b"b.h"), ("pair/b.h", b"a.h"), ("loop/a.h", b"a.h")):
            path = self.put(name, target)
            blob = self.git("hash-object", "-w", str(path))
            self.git("update-index", "--add", "--cacheinfo", f"120000,{blob},{name}")
        for folder in ("pair", "loop"):
            with self.subTest(folder):
                result = subprocess.run(
                    [sys.executable, "-B", "-c",
                     "import sys; from pathlib import Path; import files; root = Path(sys.argv[1]); "
                     "files.copy(root / sys.argv[2], root / 'out' / sys.argv[2], linked=files.links(root, root))",
                     str(self.root), folder],
                    cwd=Path(files.__file__).parent, capture_output=True, text=True, timeout=5)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("ValueError: the text links form a cycle", result.stderr)

    def test_a_directory_link_to_an_ancestor_is_refused(self):
        self.put("source/nested/parent", b"..")
        result = subprocess.run(
            [sys.executable, "-B", "-c",
             "import sys; from pathlib import Path; import files; sys.setrecursionlimit(80); "
             "root = Path(sys.argv[1]); files.copy(root / 'source', root / 'out', linked={root / 'source/nested/parent'})",
             str(self.root)], cwd=Path(files.__file__).parent, capture_output=True, text=True, timeout=5)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("ValueError: the directory links form a cycle", result.stderr)

    def test_separate_links_to_the_same_directory_are_copied(self):
        self.put("source/actual/file", b"data")
        first = self.put("source/one", b"actual")
        second = self.put("source/two", b"actual")
        files.copy(self.root / "source", self.root / "out", linked={first, second})
        for folder in ("actual", "one", "two"):
            self.assertEqual((self.root / "out" / folder / "file").read_bytes(), b"data")

    def test_overlapping_copy_directories_are_refused_before_writing(self):
        self.put("source/file", b"data")
        source = self.root / "source"
        for target in (source, source / "out", self.root):
            with self.subTest(target=target):
                result = subprocess.run(
                    [sys.executable, "-B", "-c",
                     "import sys; from pathlib import Path; import files; sys.setrecursionlimit(80); "
                     "root = Path(sys.argv[1]); files.copy(root / 'source', Path(sys.argv[2]))",
                     str(self.root), str(target)],
                    cwd=Path(files.__file__).parent, capture_output=True, text=True, timeout=5)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("ValueError: the source and destination directories overlap", result.stderr)
        self.assertEqual(list(source.iterdir()), [source / "file"])

    def test_windows_import_does_not_need_the_ios_checkout(self):
        with patch.object(sys, "platform", "win32"), patch.object(files, "links") as links:
            runpy.run_path(stage.__file__)
            links.assert_not_called()

    def test_staging_follows_its_links_and_exclusions(self):
        link = self.put("part/a.h", b"../shared/a.h")
        for name in ("shared/a.h", "part/b.h", "part/left out"):
            self.put(name, name.encode())
        with patch.object(stage, "linked_paths", return_value={link}), patch.dict(stage.EXCLUDED, {"part": ("left out",)}):
            stage.copy(self.root / "part", self.root / "to")
        self.assertEqual({name: (self.root / "to" / name).read_bytes() for name in files.listed(self.root / "to")}, {"a.h": b"shared/a.h", "b.h": b"part/b.h"})

    def test_links_come_from_the_index(self):
        self.git("init", "-q")
        blob = self.git("hash-object", "-w", str(self.put("target.txt", b"a.txt")))
        self.git("update-index", "--add", "--cacheinfo", f"120000,{blob},folder/link")
        self.assertEqual(files.links(self.root, self.root / "folder"), {self.root / "folder/link"})

    @unittest.skipIf(sys.platform == "win32", "POSIX raw bytes paths")
    def test_links_accept_non_utf8_paths(self):
        raw = b"folder/link-\xff"
        listed = b"120000 abcdef 0\t" + raw + b"\0"
        with patch.object(files, "git", return_value=listed):
            found = files.links(self.root, self.root / "folder")
        self.assertEqual({os.fsencode(path) for path in found}, {os.fsencode(self.root / os.fsdecode(raw))})

    def test_mirror_replaces_changed_files_and_keeps_build_folders(self):
        for name, data in {"new/a": b"1", "new/b/c": b"2", "new/d": b"3", "old/a": b"0", "old/b": b"file", "old/d/e": b"folder", "old/gone": b"", "old/native/target/lib": b"built", "new/native/src": b"4"}.items():
            self.put(name, data)
        same = self.put("old/same", b"5")
        self.put("new/same", b"5")
        os.utime(same, (1, 1))
        files.mirror(self.root / "new", self.root / "old", kept=files.BUILT)
        self.assertEqual({name: (self.root / "old" / name).read_bytes() for name in files.listed(self.root / "old")}, {"a": b"1", "b/c": b"2", "d": b"3", "native/src": b"4", "same": b"5"})
        self.assertEqual((self.root / "old/native/target/lib").read_bytes(), b"built")
        self.assertEqual(same.stat().st_mtime, 1)

    def test_mirror_skips_reading_files_of_different_sizes(self):
        self.put("new/a", b"new")
        destination = self.put("old/a", b"old content")
        with patch.object(Path, "read_bytes", side_effect=AssertionError("unexpected comparison read")):
            files.mirror(self.root / "new", self.root / "old")
        self.assertEqual(destination.read_bytes(), b"new")

    @unittest.skipIf(sys.platform == "win32", "links need a privilege on Windows")
    def test_mirror_leaves_the_target_of_a_link_alone(self):
        self.put("mine/notes")
        self.put("new/a/b", b"1")
        (self.root / "old").mkdir()
        (self.root / "old/a").symlink_to(self.root / "mine")
        files.mirror(self.root / "new", self.root / "old")
        self.assertEqual((files.listed(self.root / "mine"), files.listed(self.root / "old")), ({"notes"}, {"a/b"}))

    def test_mirror_detaches_only_a_changed_hard_link(self):
        changed = self.put("original/changed.swift", b"before")
        unchanged = self.put("original/unchanged.swift", b"same")
        self.put("new/changed.swift", b"after")
        self.put("new/unchanged.swift", b"same")
        changed.chmod(0o750)
        old = self.root / "old"
        old.mkdir()
        os.link(changed, old / changed.name)
        os.link(unchanged, old / unchanged.name)
        before = changed.stat()
        files.mirror(self.root / "new", old)
        self.assertEqual(changed.read_bytes(), b"before")
        self.assertEqual((old / changed.name).read_bytes(), b"after")
        self.assertFalse(os.path.samefile(changed, old / changed.name))
        self.assertEqual(changed.stat().st_mtime_ns, before.st_mtime_ns)
        self.assertEqual((old / changed.name).stat().st_mode, changed.stat().st_mode)
        self.assertTrue(os.path.samefile(unchanged, old / unchanged.name))

    def test_failed_copy_preserves_an_existing_regular_file(self):
        old = self.put("old/a", b"before")
        self.put("new/a", b"after")

        def incomplete(source, destination):
            Path(destination).write_bytes(b"partial")
            raise OSError("no space left")

        with patch.object(files.shutil, "copyfile", incomplete), self.assertRaisesRegex(OSError, "no space left"):
            files.mirror(self.root / "new", self.root / "old")
        self.assertEqual(old.read_bytes(), b"before")
        self.assertEqual(list(old.parent.iterdir()), [old])

    def test_failed_mirror_copy_does_not_change_a_hard_link(self):
        original = self.put("original/a.swift", b"before")
        self.put("new/a.swift", b"after")
        old = self.root / "old"
        old.mkdir()
        os.link(original, old / original.name)

        def incomplete(source, destination):
            Path(destination).write_bytes(b"partial")
            raise OSError("no space left")

        with patch.object(files.shutil, "copyfile", incomplete), self.assertRaisesRegex(OSError, "no space left"):
            files.mirror(self.root / "new", old)
        self.assertEqual(original.read_bytes(), b"before")
        self.assertEqual((old / original.name).read_bytes(), b"before")
        self.assertTrue(os.path.samefile(original, old / original.name))
        self.assertEqual(list(old.iterdir()), [old / original.name])

    def test_failed_mirror_replacement_leaves_the_hard_link_and_no_temporary_files(self):
        original = self.put("original/a.swift", b"before")
        self.put("new/a.swift", b"after")
        old = self.root / "old"
        old.mkdir()
        os.link(original, old / original.name)
        with patch.object(Path, "replace", side_effect=PermissionError("busy")), self.assertRaisesRegex(PermissionError, "busy"):
            files.mirror(self.root / "new", old)
        self.assertEqual(original.read_bytes(), b"before")
        self.assertEqual((old / original.name).read_bytes(), b"before")
        self.assertTrue(os.path.samefile(original, old / original.name))
        self.assertEqual(list(old.iterdir()), [old / original.name])

    @unittest.skipIf(sys.platform == "win32", "links need a privilege on Windows")
    def test_mirror_refuses_a_link_at_the_destination_root(self):
        for name in ("mine", "missing"):
            with self.subTest(name=name), tempfile.TemporaryDirectory(dir=self.root) as scratch, patch.object(self, "root", Path(scratch)):
                self.put("new/a.swift", b"new")
                external = self.put("mine/notes", b"mine").parent
                target = self.root / "old"
                target.symlink_to(self.root / name, target_is_directory=True)
                with self.assertRaisesRegex(ValueError, "symbolic link"):
                    files.mirror(self.root / "new", target)
                self.assertEqual(os.readlink(target), str(self.root / name))
                self.assertEqual(files.listed(external), {"notes"})
                self.assertEqual((external / "notes").read_bytes(), b"mine")
                self.assertFalse((self.root / "missing").exists())

    def test_paths_past_the_windows_limit(self):
        name = "/".join(["long folder name" * 5] * 5) + "/a.swift"
        self.put(f"from/{name}", b"x")
        files.copy(self.root / "from", self.root / "to")
        files.mirror(self.root / "to", self.root / "mirror")
        self.assertEqual(files.listed(self.root / "mirror"), {name})
        for folder in ("from", "to", "mirror"):
            files.remove(files.extended(self.root / folder))
        self.assertEqual(os.listdir(self.root), [])

    @unittest.skipUnless(sys.platform == "win32", "Windows paths")
    def test_extended_paths_on_windows(self):
        self.assertEqual(str(files.extended("C:/a/../b")), "\\\\?\\C:\\b")
        self.assertEqual(str(files.extended("//server/share/a")), "\\\\?\\UNC\\server\\share\\a")
        self.assertEqual(files.extended(files.extended("C:/a")), files.extended("C:/a"))


class ArchiveTests(FolderTests):
    def test_unpacked_history_ignores_the_checkout_settings(self):
        self.git("init", "-q")
        self.put("Sources/deep/a.swift", b"a\nb\n")
        self.put("Other/b.swift", b"b\n")
        self.git("add", "Sources", "Other")
        self.git("commit", "-q", "-m", "first")
        self.git("config", "core.autocrlf", "true")
        self.put("out/tree.partial/left over", b"")
        files.unpack(self.root, "HEAD", self.root / "out/tree", "Sources")
        self.assertEqual(files.listed(self.root / "out"), {"tree/Sources/deep/a.swift"})
        self.assertEqual((self.root / "out/tree/Sources/deep/a.swift").read_bytes(), b"a\nb\n")

    def test_rename_waits_for_a_scanner_on_windows(self):
        self.put("from/a", b"a")
        busy = [PermissionError(), PermissionError(), None]
        with patch.object(Path, "rename", side_effect=busy) as rename, patch("time.sleep") as sleep, patch("sys.platform", "win32"), patch.object(files, "extended", Path):
            files.rename(self.root / "from", self.root / "to")
        self.assertEqual((rename.call_count, sleep.call_count), (3, 2))
        with patch.object(Path, "rename", side_effect=PermissionError()), patch("sys.platform", "linux"), self.assertRaises(PermissionError):
            files.rename(self.root / "from", self.root / "to")


class PatchTests(FolderTests):
    def test_sections_are_read_with_either_newline(self):
        second = SECTION.replace(b"one.swift", b"two.swift")
        self.assertEqual(files.sections((SECTION + second).replace(b"\n", b"\r\n")), {"one.swift": SECTION, "two.swift": second})
        with self.assertRaises(ValueError):
            files.sections(b"@@ -1 +1 @@\n-a\n+b\n")

    def test_hunk_applies_in_place_shifted_and_with_changed_context(self):
        self.assertEqual(files.applied(NUMBERS, SECTION), CHANGED)
        self.assertEqual(files.applied(b"zero\n" * 9 + NUMBERS, SECTION), b"zero\n" * 9 + CHANGED)
        self.assertEqual(files.applied(NUMBERS.replace(b"three", b"3"), SECTION), CHANGED.replace(b"three", b"3"))

    def test_change_at_an_end_of_the_file_stays_there(self):
        for old, new, moved in ((NUMBERS, NUMBERS + b"nine\n", NUMBERS + b"end\n"), (NUMBERS, b"zero\n" + NUMBERS, b"start\n" + NUMBERS)):
            self.put("base/a", old)
            self.put("tree/a", new)
            section = files.difference(self.root, "a", old, new)
            self.assertEqual(files.applied(old, section), new)
            with self.assertRaises(ValueError):
                files.applied(moved, section)

    def test_hunk_that_does_not_fit_is_refused(self):
        for text in (NUMBERS.replace(b"five", b"5"), CHANGED, b""):
            with self.assertRaises(ValueError):
                files.applied(text, SECTION)
        with self.assertRaises(ValueError):
            files.applied(NUMBERS, SECTION[:-8])

    def test_creation_refuses_an_existing_file(self):
        section = files.difference(self.root, "photo.rs", None, b"a\nb\n")
        self.assertEqual(files.applied(None, section), b"a\nb\n")
        for content in (b"", b"a\nb\n", b"upstream\n"):
            with self.subTest(size=len(content)), self.assertRaises(ValueError):
                files.applied(content, section)

    def test_difference_applies_back(self):
        cases = {
            "edited": (NUMBERS, CHANGED),
            "added": (None, b"a\nb\n"),
            "removed": (b"a\nb\n", None),
            "added empty": (None, b""),
            "removed empty": (b"", None),
            "emptied": (b"a\n", b""),
            "filled": (b"", b"b\n"),
            "no final newline": (b"a\nb", b"a\nb\n"),
            "final newline dropped": (b"a\nb\n", b"a\nc"),
            "several hunks": (NUMBERS * 9, b"first\n" + (NUMBERS * 9).replace(b"seven", b"7", 8)),
            "words like headers": (b"-- a/x\n++ b/x\n", b"-- a/y\n++ b/y\n"),
            "adjacent header lines": (b"-- a/x\n", b"++ b/x\n"),
        }
        for name, (old, new) in cases.items():
            with self.subTest(name):
                for side, data in (("base", old), ("tree", new)):
                    if data is not None:
                        self.put(f"{side}/{name}", data)
                section = files.difference(self.root, name, old, new)
                self.assertEqual(files.applied(old, files.sections(section)[name]), new)

    def test_patch_finds_context_after_source_prefix_shrinks(self):
        prefix = b"unrelated\n" * 20
        before = b"one\ntwo\nthree\nfour\nfive\nsix\nseven\n"
        after = before.replace(b"four\n", b"changed\n")
        self.put("base/one.swift", prefix + before)
        section = files.difference(self.root, "one.swift", prefix + before, prefix + after)
        self.assertEqual(files.applied(before, section), after)

    def test_binary_changes_are_refused(self):
        with self.assertRaises(ValueError):
            files.difference(self.root, "a.png", b"\0", b"\0\1")


class SaveTests(FolderTests):
    ONE = SECTION.replace(b"one.swift", b"Sources/one.swift")

    def setUp(self):
        super().setUp()
        for side in ("base", "tree"):
            for part in stage.EDITED:
                (self.root / side / part).mkdir(parents=True)

    def save(self, recorded):
        target = self.put("engine.patch", recorded)
        with patch.object(stage, "PATCH", target), patch.object(stage, "REPO", self.root), contextlib.redirect_stdout(io.StringIO()):
            stage.save(self.root / "base", self.root / "tree")
        return target.read_bytes()

    def test_recorded_sections_stay_byte_for_byte(self):
        self.put("base/Sources/one.swift", b"zero\n" + NUMBERS)
        self.put("tree/Sources/one.swift", b"zero\n" + CHANGED)
        with patch.object(Path, "replace", side_effect=AssertionError("unchanged patch was replaced")):
            self.assertEqual(self.save(self.ONE), self.ONE)
        self.assertEqual(self.save(self.ONE.replace(b"\n", b"\r\n")), self.ONE)

    def test_duplicate_sections_leave_patch_and_sources_unchanged(self):
        recorded = self.ONE + self.ONE.replace(b"+FIVE", b"+V")
        target = self.put("engine.patch", recorded)
        source = self.put("base/Sources/one.swift", NUMBERS)
        staged = self.put("tree/Sources/one.swift", CHANGED)
        stamp = self.put("patch.stamp", stage.patch_stamp(recorded))
        diagnostic = "cannot read engine.patch: duplicate patch section for Sources/one.swift"
        with patch.object(stage, "PATCH", target), patch.object(stage, "REPO", self.root):
            with self.assertRaisesRegex(SystemExit, diagnostic):
                stage.save(self.root / "base", self.root / "tree", stamp=stamp)
            with self.assertRaisesRegex(SystemExit, diagnostic):
                stage.patch(self.root / "base")
        self.assertEqual(target.read_bytes(), recorded)
        self.assertEqual(stamp.read_bytes(), stage.patch_stamp(recorded))
        self.assertEqual(source.read_bytes(), NUMBERS)
        self.assertEqual(staged.read_bytes(), CHANGED)

    def test_new_edits_are_recorded_and_undone_ones_dropped(self):
        self.put("base/Sources/one.swift", NUMBERS)
        self.put("tree/Sources/one.swift", NUMBERS)
        self.put("base/engine/two.rs", NUMBERS)
        self.put("tree/engine/two.rs", CHANGED.replace(b"\n", b"\r\n"))
        self.put("tree/engine/empty.rs")
        self.put("tree/engine/.DS_Store", b"\0")
        found = files.sections(self.save(self.ONE))
        self.assertEqual(list(found), ["engine/empty.rs", "engine/two.rs"])
        self.assertEqual(found["engine/two.rs"].count(b"\n-"), 1)
        self.assertEqual(files.applied(NUMBERS, found["engine/two.rs"]), CHANGED)

    def test_failed_patch_write_leaves_the_previous_recording_and_no_temporary_files(self):
        target = self.put("engine.patch", self.ONE)
        self.put("base/Sources/one.swift", NUMBERS)
        self.put("tree/Sources/one.swift", CHANGED.replace(b"seven", b"SEVEN"))
        original = Path.write_bytes
        before = set(self.root.iterdir())

        def incomplete(path, data):
            original(path, data[:16])
            raise OSError("no space left")

        with patch.object(stage, "PATCH", target), patch.object(Path, "write_bytes", incomplete):
            with self.assertRaisesRegex(OSError, "no space left"):
                stage.save(self.root / "base", self.root / "tree")
        self.assertEqual(target.read_bytes(), self.ONE)
        self.assertEqual(set(self.root.iterdir()), before)

    def test_only_the_sources_of_telegram_ios_are_recorded(self):
        shim = next(path for path in (stage.HERE / "Shims").rglob("*.swift")).relative_to(stage.HERE / "Shims").as_posix()
        for name in ("Package.swift", ".cargo/config.toml", "native/src/lib.rs", "cache/api.stamp", "notes.txt", f"Sources/{shim}"):
            self.put(f"tree/{name}", b"ours")
        self.put("base/Sources/one.swift", NUMBERS)
        self.put("tree/Sources/one.swift", NUMBERS)
        self.assertEqual(self.save(b""), b"")

    def test_patch_restores_the_tree(self):
        for side in ("base", "copy"):
            self.put(f"{side}/Sources/one.swift", NUMBERS)
            self.put(f"{side}/Sources/gone.swift", b"a\n")
            self.put(f"{side}/Sources/remove-empty.swift")
            self.put(f"{side}/Sources/clear.swift", b"value\n")
            self.put(f"{side}/Sources/fill.swift")
        self.put("tree/Sources/one.swift", CHANGED)
        self.put("tree/Sources/new/two.swift", b"b\n")
        self.put("tree/engine/new/empty.rs")
        self.put("tree/Sources/clear.swift")
        self.put("tree/Sources/fill.swift", b"filled\n")
        recorded = self.save(b"")
        self.assertEqual(self.save(recorded), recorded)
        with patch.object(stage, "PATCH", self.root / "engine.patch"):
            stage.patch(self.root / "copy")
        tree, copy = self.root / "tree", self.root / "copy"
        self.assertEqual(files.listed(copy), files.listed(tree))
        for name in files.listed(tree):
            self.assertEqual((copy / name).read_bytes(), (tree / name).read_bytes(), name)

    def test_recorded_patch_is_readable(self):
        for name, section in files.sections(stage.PATCH.read_bytes()).items():
            with self.subTest(name):
                self.assertIn(name.split("/")[0], stage.EDITED)
                self.assertTrue(list(files.hunks(section)))


class EngineTests(FolderTests):
    NAMES = (".cargo/config.toml", "Sources/TelegramCore/a.swift", "Tests/EngineTests/a.swift", "engine/crates/a.rs", "native/src/lib.rs")

    def stage(self, *names, arguments=(), recorded=None, folder="out"):
        def build(base, cache, *, jobs=None):
            for name in names:
                (base / name).parent.mkdir(parents=True, exist_ok=True)
                (base / name).write_bytes(NUMBERS)

        target = self.root / "engine.patch"
        if recorded is not None or not target.exists():
            self.put("engine.patch", recorded or b"")
        with patch.object(stage, "PATCH", target), patch.object(stage, "REPO", self.root), patch.object(stage, "build_engine", build), patch("shutil.which", return_value="tool"), patch.object(sys, "argv", ["stage.py", *arguments, str(self.root / folder)]), contextlib.redirect_stdout(io.StringIO()) as printed:
            stage.main()
        return printed.getvalue().strip()

    def test_stage_accepts_and_validates_an_explicit_generation_job_limit(self):
        for value in ("0", "-1", "many"):
            result = subprocess.run([sys.executable, "-B", stage.__file__, "--jobs", value, str(self.root / "out")],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 2, result.stderr)
            self.assertIn("invalid int value" if value == "many" else "positive integer", result.stderr)
            self.assertFalse((self.root / "out").exists())
        with patch.object(stage, "check_tools"), patch.object(stage, "stage") as generate, \
                patch.object(sys, "argv", ["stage.py", "--jobs", "2", str(self.root / "out")]), contextlib.redirect_stdout(io.StringIO()):
            stage.main()
        generate.assert_called_once_with((self.root / "out").resolve(), (self.root / "out/cache").resolve(), jobs=2)

    def staged(self):
        return {name for name in files.listed(self.root / "out") if not name.startswith("cache/base/")}

    def test_engine_is_a_package_at_the_top_of_the_folder(self):
        for name in ("cache/generated.stamp", "tree/Package.swift", "notes.txt"):
            self.put(f"out/{name}", b"mine")
        self.assertEqual(self.stage(*self.NAMES, "Sources/TelegramCore/old.swift"), str((self.root / "out").resolve()))
        self.put("out/.build/debug/a.o", b"built")
        self.put("out/native/target/release/a.a", b"built")
        self.stage(*self.NAMES)
        self.assertEqual(self.staged(), {*self.NAMES, "Package.swift", "cache/generated.stamp", "cache/patch.stamp", "cache/stage.lock", "tree/Package.swift", "notes.txt"})
        self.assertEqual({(self.root / "out" / name).read_bytes() for name in (".build/debug/a.o", "native/target/release/a.a")}, {b"built"})
        self.assertEqual(files.read(self.root / "out/Package.swift"), stage.manifest())

    def test_marker_directory_does_not_change_the_staged_engine(self):
        source = self.NAMES[1]
        for marker in ("unfinished", "patch.stamp"):
            with self.subTest(marker=marker):
                folder = f"engine-{marker}"
                self.stage(*self.NAMES, folder=folder)
                path = self.put(f"{folder}/{source}", b"local edit")
                marker_path = self.root / folder / "cache" / marker
                if marker_path.is_file():
                    marker_path.unlink()
                marker_path.mkdir()
                kept = self.put(f"{folder}/cache/{marker}/keep", b"existing data")
                with self.assertRaisesRegex(SystemExit, "is a directory: choose another folder"):
                    self.stage(*self.NAMES, folder=folder)
                self.assertEqual(path.read_bytes(), b"local edit")
                self.assertEqual(kept.read_bytes(), b"existing data")

    def test_restaging_preserves_the_package_and_manifest_dates_until_the_manifest_changes(self):
        self.stage(*self.NAMES)
        output = self.root / "out"
        package = output / "Package.swift"
        stamp = output / "cache/patch.stamp"
        for path in (package, output, stamp):
            os.utime(path, (1, 1))
        self.stage(*self.NAMES)
        self.assertEqual(package.stat().st_mtime, 1)
        self.assertEqual(output.stat().st_mtime, 1)
        self.assertEqual(stamp.stat().st_mtime, 1)
        with patch.object(stage, "SERVICES", self.root / "other"):
            self.stage(*self.NAMES)
            self.assertEqual(package.read_bytes(), stage.manifest().encode())

    def interrupted_manifest_write(self, path, text):
        if path.name == "Package.swift":
            files.extended(path).write_bytes(text.encode("utf-8")[:20])
            raise OSError("manifest write interrupted")
        files.write(path, text)

    def test_interrupted_first_manifest_write_can_be_retried(self):
        output = self.root / "out"
        with patch.object(stage, "write", self.interrupted_manifest_write), self.assertRaisesRegex(OSError, "manifest write interrupted"):
            self.stage(*self.NAMES)
        self.assertTrue((output / "cache/unfinished").exists())
        self.assertFalse((output / "Package.swift").exists())
        self.assertFalse(list(output.glob(".stage-manifest-*")))
        self.stage(*self.NAMES)
        self.assertEqual((output / "Package.swift").read_bytes(), stage.manifest().encode())
        self.assertFalse((output / "cache/unfinished").exists())
        self.assertEqual(self.stage(arguments=("--save",)), "0 files in engine.patch")

    def test_interrupted_manifest_update_keeps_the_previous_package_and_retries(self):
        self.stage(*self.NAMES)
        output = self.root / "out"
        package = output / "Package.swift"
        original = package.read_bytes()
        if sys.platform != "win32":
            package.chmod(0o640)
        mode = package.stat().st_mode
        with patch.object(stage, "SERVICES", self.root / "other"):
            with patch.object(stage, "write", self.interrupted_manifest_write), self.assertRaisesRegex(OSError, "manifest write interrupted"):
                self.stage(*self.NAMES)
            self.assertTrue((output / "cache/unfinished").exists())
            self.assertEqual(package.read_bytes(), original)
            self.assertEqual(package.stat().st_mode, mode)
            self.assertFalse(list(output.glob(".stage-manifest-*")))
            self.stage(*self.NAMES)
            self.assertEqual(package.read_bytes(), stage.manifest().encode())
            self.assertEqual(package.stat().st_mode, mode)
            self.assertFalse((output / "cache/unfinished").exists())
            self.assertEqual(self.stage(arguments=("--save",)), "0 files in engine.patch")

    def test_manifest_escapes_quotes_and_backslashes_in_services_path(self):
        unusual = self.root / 'Telegram "next"' / r'sub\dir'
        with patch.object(stage, "SERVICES", unusual):
            rendered = stage.manifest()
        expected = unusual.resolve().as_posix().replace("\\", "\\\\").replace('"', '\\"')
        self.assertIn(stage.SERVICES_PACKAGE + expected + '"', rendered)

    def test_restaging_a_hardlinked_copy_preserves_the_original_stage(self):
        recorded = self.put("engine.patch")
        first, second = self.root / "first", self.root / "second"
        name = Path("Sources/TelegramCore/Version.swift")
        value = [b"let version = 1\n"]

        def build(base, cache, *, jobs=None):
            for part in stage.PARTS:
                (base / part).mkdir()
            (base / name).parent.mkdir(parents=True)
            (base / name).write_bytes(value[0])

        def run(output):
            with patch.object(stage, "PATCH", recorded), patch.object(stage, "build_engine", build), patch.object(stage, "check_tools"), \
                    patch.object(sys, "argv", ["stage.py", str(output)]), contextlib.redirect_stdout(io.StringIO()):
                stage.main()

        run(first)
        shutil.copytree(first, second, copy_function=os.link)
        value[0] = b"let version = 2\n"
        first_manifest = first / "Package.swift"
        second_manifest = second / "Package.swift"
        original = first_manifest.read_bytes()
        with patch.object(stage, "SERVICES", self.root / "other-checkout/PlatformServices"):
            run(second)
            self.assertEqual(files.read(second_manifest), stage.manifest())
        self.assertEqual(first_manifest.read_bytes(), original)
        self.assertFalse(os.path.samefile(first_manifest, second_manifest))
        for folder in (Path("."), Path("cache/base")):
            old, new = first / folder / name, second / folder / name
            self.assertEqual(old.read_bytes(), b"let version = 1\n")
            self.assertEqual(new.read_bytes(), value[0])
            self.assertFalse(os.path.samefile(old, new))
        self.assertFalse((second / "cache/unfinished").exists())

    @unittest.skipIf(sys.platform == "win32", "links need a privilege on Windows")
    def test_stage_refuses_linked_mirror_roots_before_changing_the_previous_stage(self):
        def snapshot(output):
            return {path.relative_to(output): os.readlink(path) if path.is_symlink() else path.read_bytes() if path.is_file() else None for path in output.rglob("*")}

        for name in (*stage.PARTS, "cache/base", "cache"):
            for linked in ("mine", "missing"):
                with self.subTest(name=name, destination=linked), tempfile.TemporaryDirectory(dir=self.root) as scratch, patch.object(self, "root", Path(scratch)):
                    output = self.root / "out"
                    external = self.put("mine/notes", b"mine").parent
                    self.put("mine/base/draft.swift", b"draft")
                    destination = self.root / linked
                    self.stage(*self.NAMES, "Sources/TelegramCore/old.swift")
                    self.put("out/native/target/release/a.a", b"built")
                    target = output / name
                    files.remove(target)
                    target.symlink_to(destination, target_is_directory=True)
                    before, outside = snapshot(output), snapshot(external)
                    with self.assertRaisesRegex(SystemExit, "symbolic link") as refused:
                        self.stage(*self.NAMES, "Sources/TelegramCore/new.swift")
                    self.assertIn(str(target), str(refused.exception))
                    self.assertEqual(snapshot(output), before)
                    self.assertEqual(os.readlink(target), str(destination))
                    self.assertEqual(snapshot(external), outside)
                    self.assertFalse((self.root / "missing").exists())

    def test_folder_with_another_package_is_refused_untouched(self):
        for name, data in (("Package.swift", b"let package = Package(name: \"Mine\")\n"), ("Package.swift", files.read(stage.HERE / "Package.swift").encode()), ("Sources/main.swift", b"mine")):
            with self.subTest(name=name, data=data):
                self.put(f"out/{name}", data)
                with self.assertRaisesRegex(SystemExit, "choose another folder"):
                    self.stage(*self.NAMES)
                self.assertEqual({name: (self.root / "out" / name).read_bytes() for name in files.listed(self.root / "out")}, {name: data})
                files.remove(self.root / "out")

    def test_an_edit_in_the_staged_folder_becomes_a_patch_that_the_next_run_applies(self):
        self.stage(*self.NAMES)
        self.put("out/Sources/TelegramCore/a.swift", CHANGED)
        self.assertEqual(self.stage(arguments=("--save",)), "1 files in engine.patch")
        recorded = (self.root / "engine.patch").read_bytes()
        self.stage(*self.NAMES, recorded=recorded)
        self.assertEqual((self.root / "out/Sources/TelegramCore/a.swift").read_bytes(), CHANGED)
        self.stage(arguments=("--save",), recorded=recorded)
        self.assertEqual((self.root / "engine.patch").read_bytes(), recorded)

    def test_saving_without_a_staged_engine_is_refused(self):
        with self.assertRaisesRegex(SystemExit, "no staged engine"):
            self.stage(arguments=("--save",))
        self.assertFalse((self.root / "out").exists())

    def test_a_stale_folder_cannot_remove_a_patch_saved_from_another_folder(self):
        self.stage(*self.NAMES)
        self.stage(*self.NAMES, folder="other")
        self.put("out/Sources/TelegramCore/a.swift", CHANGED)
        self.stage(arguments=("--save",))
        target = self.root / "engine.patch"
        recorded = target.read_bytes()
        for content in (NUMBERS, CHANGED):
            with self.subTest(content=content):
                source = self.put("other/engine/crates/a.rs", content)
                with self.assertRaisesRegex(SystemExit, "Back up your edits"):
                    self.stage(arguments=("--save",), folder="other")
                self.assertEqual(target.read_bytes(), recorded)
                self.assertEqual(source.read_bytes(), content)
        self.stage(*self.NAMES, folder="other")
        self.put("other/engine/crates/a.rs", CHANGED)
        self.stage(arguments=("--save",), folder="other")
        self.stage(arguments=("--save",), folder="other")
        self.stage(*self.NAMES)
        for name in ("Sources/TelegramCore/a.swift", "engine/crates/a.rs"):
            self.assertEqual((self.root / "out" / name).read_bytes(), CHANGED)

    def test_saving_requires_the_patch_record_from_staging(self):
        self.stage(*self.NAMES)
        source = self.put("out/Sources/TelegramCore/a.swift", CHANGED)
        stamp = self.root / "out/cache/patch.stamp"
        stamp.unlink()
        with self.assertRaisesRegex(SystemExit, "Back up your edits"):
            self.stage(arguments=("--save",))
        self.assertEqual(source.read_bytes(), CHANGED)
        self.assertEqual((self.root / "engine.patch").read_bytes(), b"")

    def test_saves_from_different_folders_lock_the_same_patch(self):
        self.stage(*self.NAMES)
        self.put("out/Sources/TelegramCore/a.swift", CHANGED)
        shared = self.root / ".build"
        shared.mkdir()
        with stage.stage_lock(shared):
            status, _, error = self.finish_stage(self.stage_process("save"))
            self.assertNotEqual(status, 0)
            self.assertIn("another stage.py process", error)
            self.assertEqual((self.root / "engine.patch").read_bytes(), b"")
        self.assertEqual(self.finish_stage(self.stage_process("save"))[0], 0)
        self.assertIn("Sources/TelegramCore/a.swift", files.sections((self.root / "engine.patch").read_bytes()))

    def test_saving_refuses_incomplete_source_listings_and_preserves_the_patch(self):
        self.stage(*self.NAMES)
        added = self.put("out/Sources/TelegramCore/Extra/New.swift", CHANGED)
        self.stage(arguments=("--save",))
        target = self.root / "engine.patch"
        recorded = target.read_bytes()
        scan = os.scandir

        def guarded(path):
            if path == blocked:
                raise PermissionError(f"cannot read {path}")
            return scan(path)

        for folder in ("Sources/TelegramCore/Extra", "engine/crates", "cache/base/Sources/TelegramCore", "cache/base/engine/crates"):
            blocked = str(files.extended((self.root / "out" / folder).resolve()))
            with self.subTest(folder=folder), patch("os.scandir", guarded):
                with self.assertRaisesRegex(SystemExit, "cannot read") as caught:
                    self.stage(arguments=("--save",), recorded=recorded)
                self.assertIn(blocked, str(caught.exception))
                self.assertEqual(target.read_bytes(), recorded)
        self.stage(arguments=("--save",), recorded=recorded)
        self.stage(*self.NAMES, recorded=target.read_bytes())
        self.assertEqual(added.read_bytes(), CHANGED)

    def test_saving_refuses_missing_source_roots(self):
        self.stage(*self.NAMES)
        for folder in ("cache/base/Sources", "cache/base/engine", "engine"):
            root = self.root / "out" / folder
            moved = root.rename(self.root / "missing")
            with self.subTest(folder=folder):
                with self.assertRaises(SystemExit) as caught:
                    self.stage(arguments=("--save",))
                self.assertIn(repr(str(files.extended(root.resolve()))), str(caught.exception))
                self.assertEqual((self.root / "engine.patch").read_bytes(), b"")
            moved.rename(root)

    def test_failed_patch_leaves_the_previous_engine_and_its_base_together(self):
        self.stage(*self.NAMES)
        self.put("out/Sources/TelegramCore/a.swift", CHANGED)
        self.stage(arguments=("--save",))
        recorded = (self.root / "engine.patch").read_bytes()
        with self.assertRaisesRegex(SystemExit, "engine.patch does not apply to Sources/TelegramCore/a.swift"):
            self.stage(*(name for name in self.NAMES if "TelegramCore" not in name), "Sources/TelegramCore/b.swift", recorded=recorded)
        self.stage(arguments=("--save",), recorded=recorded)
        self.assertEqual((self.root / "engine.patch").read_bytes(), recorded)

    def test_saving_after_a_stopped_run_is_refused(self):
        self.stage(*self.NAMES)
        mirror = files.mirror

        def stopped(source, target, kept=()):
            if Path(target).name == "Sources":
                raise KeyboardInterrupt
            mirror(source, target, kept)

        with patch.object(files, "mirror", stopped), self.assertRaises(KeyboardInterrupt):
            self.stage(*self.NAMES, "Sources/TelegramCore/new.swift")
        with self.assertRaisesRegex(SystemExit, "stopped before its end"):
            self.stage(arguments=("--save",))
        self.assertEqual((self.root / "engine.patch").read_bytes(), b"")
        self.stage(*self.NAMES)
        self.assertEqual(self.stage(arguments=("--save",)), "0 files in engine.patch")

    def stage_process(self, role):
        script = """
import sys, time
from pathlib import Path
from unittest.mock import patch
from contextlib import ExitStack
sys.path.insert(0, sys.argv[1])
import stage
root, role = Path(sys.argv[2]).resolve(), sys.argv[3]
output = root / "out"

def build(base, cache, *, jobs=None):
    for part in stage.PARTS:
        (base / part).mkdir()
    source = base / "Sources/Version.swift"
    source.write_bytes(f"let version = {role}\\n".encode("utf-8"))

mirror = stage.files.mirror
def interleave(source, target, kept=()):
    if role == "1" and target == output / "Sources":
        (root / "paused").touch()
        deadline = time.monotonic() + 15
        while not (root / "resume").exists():
            if time.monotonic() >= deadline:
                raise TimeoutError("test did not resume staging")
            time.sleep(0.01)
    mirror(source, target, kept)
with ExitStack() as stack:
    stack.enter_context(patch.object(stage, "REPO", root))
    stack.enter_context(patch.object(stage, "PATCH", root / "engine.patch"))
    stack.enter_context(patch.object(stage, "check_tools"))
    stack.enter_context(patch.object(stage, "build_engine", build))
    stack.enter_context(patch.object(stage.files, "mirror", interleave))
    stack.enter_context(patch.object(sys, "argv", [stage.__file__, *(["--save"] if role == "save" else []), str(output)]))
    stage.main()
"""
        return subprocess.Popen([sys.executable, "-B", "-c", script, str(stage.HERE), str(self.root), role],
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)

    def finish_stage(self, process):
        try:
            stdout, stderr = process.communicate(timeout=10)
        except subprocess.TimeoutExpired:
            process.kill()
            process.communicate()
            raise
        return process.returncode, stdout, stderr

    def paused_stage(self):
        self.put("engine.patch")
        self.assertEqual(self.finish_stage(self.stage_process("0"))[0], 0)
        first = self.stage_process("1")
        def cleanup():
            if first.poll() is None:
                first.kill()
                first.communicate()
        self.addCleanup(cleanup)
        deadline = time.monotonic() + 10
        while not (self.root / "paused").exists():
            if first.poll() is not None or time.monotonic() >= deadline:
                self.fail("first staging process never reached its mirror")
            time.sleep(0.01)
        return first

    def test_concurrent_staging_and_saving_are_refused(self):
        first = self.paused_stage()
        marker = self.root / "out/cache/unfinished"
        self.assertTrue(marker.exists())
        for role in ("2", "save"):
            status, _, error = self.finish_stage(self.stage_process(role))
            self.assertNotEqual(status, 0)
            self.assertIn("another stage.py process", error)
            self.assertTrue(marker.exists())
            self.assertEqual((self.root / "engine.patch").read_bytes(), b"")
        (self.root / "resume").touch()
        self.assertEqual(self.finish_stage(first)[0], 0)
        self.assertFalse(marker.exists())
        self.assertEqual(self.finish_stage(self.stage_process("2"))[0], 0)
        for parent in ("out", "out/cache/base"):
            self.assertEqual((self.root / parent / "Sources/Version.swift").read_text(), "let version = 2\n")
        self.assertEqual(self.finish_stage(self.stage_process("save"))[0], 0)
        self.assertEqual((self.root / "engine.patch").read_bytes(), b"")

    def test_killed_stage_releases_lock_but_keeps_marker(self):
        first = self.paused_stage()
        first.kill()
        self.finish_stage(first)
        marker = self.root / "out/cache/unfinished"
        self.assertTrue(marker.exists())
        status, _, error = self.finish_stage(self.stage_process("save"))
        self.assertNotEqual(status, 0)
        self.assertIn("stopped before its end", error)
        self.assertEqual(self.finish_stage(self.stage_process("2"))[0], 0)
        self.assertFalse(marker.exists())
        self.assertEqual(self.finish_stage(self.stage_process("save"))[0], 0)
        self.assertEqual((self.root / "engine.patch").read_bytes(), b"")

    def test_manifest_has_every_engine_module_the_packages_take(self):
        shims = {shim.name for shim in (stage.HERE / "Shims").iterdir() if shim.is_dir()}
        modules = shims | {suite.name for suite in (stage.HERE / "Tests").iterdir() if suite.is_dir()} | set(stage.SWIFT_SOURCES) | {Path(name).parts[1] for name in stage.FILES} | {Path(name).name for name in stage.TREES if name.startswith("Sources/")} | {"FlatSerialization", "LeanSyncCoreC", "TelegramApi"}
        text = stage.manifest()
        self.assertEqual(set(re.findall(r'^    (?:module\(|suite\(|\.target\(\s*name: )"(\w+)"', text, re.M)), modules)
        needed = {name for names in re.findall(r'^    module\("\w+", \[(.*?)\]', text, re.M | re.S) for name in re.findall(r'"(\w+)"', names)}
        self.assertEqual(needed - modules, {"PlatformServices", "BoundedInflate", "WalletBackupEnvelopes", "WalletEngine", "WalletEngineFFI"})
        self.assertIn(f'let servicesPackage = "{stage.SERVICES.resolve().as_posix()}"\n', text)
        found = 0
        for package in sorted((stage.REPO / "packages").glob("*/Package.swift")):
            manifest = files.read(package)
            listed = re.search(r"let engineModules = \[(.*?)\]", manifest, re.S)
            used = set(re.findall(r'name: "(\w+)", package: (?:portableOnly \? )?"TelegramEngine"', manifest)) | set(re.findall(r'"(\w+)"', listed.group(1) if listed else ""))
            found += bool(used)
            with self.subTest(package.parent.name):
                self.assertEqual(used - modules, set())
        self.assertGreater(found, 6)


@unittest.skipUnless(sys.platform == "linux" and shutil.which("swift"), "uses SwiftPM on Linux")
class ManifestPathTests(FolderTests):
    def test_swiftpm_reads_the_checkout_path(self):
        for index, name in enumerate(("checkout", "Telegram рабочее дерево", "checkout\nnext",
                                      'checkout\r\t\x1b\x85\u2028\u2029"\\(next)')):
            with self.subTest(path=name):
                checkout = self.root / name
                tools = checkout / "tools/engine"
                tools.mkdir(parents=True)
                for file in ("stage.py", "files.py", "generated.py", "swift_environment.py", "Package.swift"):
                    shutil.copy2(stage.HERE / file, tools / file)

                output = self.root / f"manifest-{index}"
                output.mkdir()
                manifest = subprocess.check_output(
                    [sys.executable, "-B", "-c", "import stage; print(stage.manifest(), end='')"],
                    cwd=tools,
                )
                (output / "Package.swift").write_bytes(manifest)
                result = subprocess.run(
                    ["swift", "package", "--package-path", str(output), "dump-package"],
                    capture_output=True, encoding="utf-8",
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                dependency = json.loads(result.stdout)["dependencies"][0]["fileSystem"][0]
                self.assertEqual(dependency["path"], (checkout / "packages/PlatformServices").as_posix())


@unittest.skipUnless(sys.platform in ("linux", "win32") and shutil.which("swift"), "builds a package on Linux or Windows")
class DependentTests(FolderTests):
    def output(self):
        return subprocess.run(["swift", "run", "--package-path", str(self.root), "App"], check=True, capture_output=True, encoding="utf-8").stdout.strip()

    def test_a_changed_engine_module_rebuilds_what_uses_it(self):
        setting = re.search(r'^    (\.unsafeFlags\(\[[^]]*"-disable-incremental-imports"].*\)),$', stage.manifest(), re.M).group(1)
        self.put("Package.swift", f'''// swift-tools-version:6.0
import PackageDescription
let package = Package(name: "Rebuild", targets: [.target(name: "Engine", swiftSettings: [{setting}]), .executableTarget(name: "App", dependencies: ["Engine"])])
'''.encode())
        engine = "public struct Unused {}\npublic struct Peer {\n%s    public var name = \"%s\"\n    public init() {}\n}\n"
        self.put("Sources/Engine/Engine.swift", (engine % ("", "old")).encode())
        self.put("Sources/App/Text.swift", b"import Engine\nfunc text(_ peer: Peer) -> String { peer.name }\n")
        self.put("Sources/App/main.swift", b"import Engine\nprint(text(Peer()))\n")
        self.assertEqual(self.output(), "old")
        kept = [path.read_bytes() for path in self.root.rglob("*.priors") if "App" in path.relative_to(self.root).as_posix()]
        self.assertTrue(kept)
        self.assertFalse(any(b"Unused" in data for data in kept))
        time.sleep(1.1)
        self.put("Sources/Engine/Engine.swift", (engine % ("    public var id = 7\n", "new")).encode())
        self.assertEqual(self.output(), "new")


class SchemeTests(FolderTests):
    def setUp(self):
        super().setUp()
        self.seen = []
        self.commands = []
        (self.root / "cache/generator").mkdir(parents=True)
        self.put("cache/generator/revision.stamp", stage.generator_stamp(b"fixture"))
        self.put("cache/generator/program.stamp", stage.generator_stamp(b"fixture"))
        self.put("cache/generator/build-system/SwiftTL/Package.swift", b"fixture")
        self.put("cache/generator/submodules/TelegramApi/Sources/DeserializeFunctionResponse.swift", b"fixture")
        self.program = self.put("SwiftTL.exe" if sys.platform == "win32" else "SwiftTL", b"fixture")
        self.program.chmod(0o755)

    def generate(self, emit=True, jobs=None, executable=True, empty=False):
        def run(*command, **options):
            if command[:2] == ("swift", "build"):
                self.commands.append(command)
            if "--show-bin-path" in command:
                return subprocess.CompletedProcess(command, 0, stdout=f"{self.root}\n")
            if command[:2] == ("swift", "build") and not os.path.lexists(self.program):
                self.program.write_bytes(b"" if empty else b"fixture")
                if executable:
                    self.program.chmod(0o755)
            if command[0] != "swift":
                self.seen.append(command[1].read_bytes())
                if emit:
                    (command[2] / "Api.swift").write_bytes(b"api")
                    (command[2] / "Api1.swift").write_bytes(b"types")

        with patch.object(stage, "SUB", self.root / "sources"), patch.object(stage, "run", run):
            return stage.generated_api(self.root / "cache", **({"jobs": jobs} if jobs is not None else {}))[0]

    def test_generator_gets_unix_newlines_and_runs_once_per_scheme(self):
        for data in (b"a = A;\r\nb = B;\r\n", b"a = A;\nb = B;\n", b"c = C;\n"):
            self.put("sources/TelegramApi/swift_scheme.tl", data)
            self.generate()
        self.assertEqual(self.seen, [b"a = A;\nb = B;\n", b"c = C;\n"])

    def test_stale_scheme_stamps_the_old_output_once(self):
        self.put("sources/TelegramApi/swift_scheme.tl", b"a = A;\n")
        self.generate()
        self.put("sources/TelegramApi/swift_scheme.tl", b"b = B;\n")
        with patch.object(stage, "source_stamp", wraps=stage.source_stamp) as stamped:
            self.generate()
        self.assertEqual(stamped.call_count, 2)

    def test_swifttl_build_passes_an_explicit_job_limit(self):
        self.put("sources/TelegramApi/swift_scheme.tl", b"a = A;\n")
        self.generate()
        self.assertNotIn("--jobs", self.commands[-1])
        self.program.unlink()
        self.commands.clear()
        self.assertEqual((self.generate(jobs=2) / "Api.swift").read_bytes(), b"api")
        self.assertEqual(self.commands, [])
        self.put("sources/TelegramApi/swift_scheme.tl", b"b = B;\n")
        self.generate(jobs=2)
        self.assertEqual(len(self.commands), 2)
        for command in self.commands:
            self.assertIn("--jobs", command)
            self.assertEqual(command[command.index("--jobs") + 1], 2)

    def test_empty_build_keeps_the_previous_api(self):
        self.put("sources/TelegramApi/swift_scheme.tl", b"a = A;\n")
        output = self.generate()
        stamp = self.root / "cache/api.stamp"
        saved = stamp.read_bytes()
        self.program.unlink()
        self.put("sources/TelegramApi/swift_scheme.tl", b"b = B;\n")
        with self.assertRaisesRegex(SystemExit, "SwiftTL did not build its program"):
            self.generate(empty=True)
        self.assertEqual(self.seen, [b"a = A;\n"])
        self.assertEqual(stamp.read_bytes(), saved)
        self.assertEqual((output / "Api.swift").read_bytes(), b"api")
        self.assertFalse((self.root / "cache/generator/revision.stamp").exists())

    def test_a_legacy_program_is_checked_only_when_the_api_needs_regenerating(self):
        self.put("sources/TelegramApi/swift_scheme.tl", b"a = A;\n")
        self.generate()
        stamp = self.root / "cache/generator/program.stamp"
        stamp.unlink()
        self.commands.clear()
        self.generate()
        self.assertEqual(self.commands, [])
        self.assertFalse(stamp.exists())
        self.put("sources/TelegramApi/swift_scheme.tl", b"b = B;\n")
        self.generate()
        self.assertEqual(len(self.commands), 2)
        self.assertEqual(stamp.read_bytes(), stage.generator_stamp(self.program.read_bytes()))

    def test_empty_restored_swifttl_is_rebuilt_only_when_needed(self):
        self.put("sources/TelegramApi/swift_scheme.tl", b"a = A;\n")
        self.generate()
        self.program.write_bytes(b"")
        self.commands.clear()
        self.generate()
        self.assertEqual(self.commands, [])
        self.put("sources/TelegramApi/swift_scheme.tl", b"b = B;\n")
        self.generate()
        self.assertEqual(len(self.commands), 2)
        self.assertGreater(self.program.stat().st_size, 0)
        self.assertEqual(self.seen, [b"a = A;\n", b"b = B;\n"])
        self.commands.clear()
        self.generate()
        self.assertEqual(self.commands, [])

    @unittest.skipIf(sys.platform == "win32", "needs POSIX execute bits")
    def test_restored_swifttl_is_rebuilt_only_when_the_scheme_changes(self):
        self.put("sources/TelegramApi/swift_scheme.tl", b"a = A;\n")
        self.generate()
        self.program.chmod(0o644)
        self.commands.clear()
        self.generate()
        self.assertEqual(self.commands, [])
        self.put("sources/TelegramApi/swift_scheme.tl", b"b = B;\n")
        self.generate(jobs=2)
        self.assertEqual(len(self.commands), 2)
        self.assertTrue(os.access(self.program, os.X_OK))
        self.assertEqual(self.seen, [b"a = A;\n", b"b = B;\n"])

    @unittest.skipIf(sys.platform == "win32", "needs POSIX execute bits")
    def test_non_executable_build_keeps_the_previous_api(self):
        self.put("sources/TelegramApi/swift_scheme.tl", b"a = A;\n")
        output = self.generate()
        stamp = self.root / "cache/api.stamp"
        saved = stamp.read_bytes()
        self.program.unlink()
        self.put("sources/TelegramApi/swift_scheme.tl", b"b = B;\n")
        with self.assertRaisesRegex(SystemExit, "SwiftTL"):
            self.generate(executable=False)
        self.assertEqual(self.seen, [b"a = A;\n"])
        self.assertEqual(stamp.read_bytes(), saved)
        self.assertEqual((output / "Api.swift").read_bytes(), b"api")
        self.assertFalse((self.root / "cache/generator/revision.stamp").exists())

    @unittest.skipIf(sys.platform == "win32", "needs symbolic links")
    def test_swifttl_link_is_replaced_without_touching_its_target(self):
        self.put("sources/TelegramApi/swift_scheme.tl", b"a = A;\n")
        outside = self.program.rename(self.root / "outside")
        outside.write_bytes(b"unchanged")
        self.program.symlink_to(outside)
        self.generate()
        self.assertFalse(self.program.is_symlink())
        self.assertEqual(outside.read_bytes(), b"unchanged")

    def test_directory_in_place_of_swifttl_is_left_alone(self):
        self.put("sources/TelegramApi/swift_scheme.tl", b"a = A;\n")
        self.program.unlink()
        keep = self.put(self.program / "keep", b"untouched")
        with self.assertRaisesRegex(SystemExit, "SwiftTL"):
            self.generate()
        self.assertEqual(keep.read_bytes(), b"untouched")
        self.assertEqual(len(self.commands), 1)

    def test_api_cache_rejects_same_size_modified_output(self):
        self.put("sources/TelegramApi/swift_scheme.tl", b"a = A;\n")
        output = self.generate()
        path = output / "Api.swift"
        path.write_bytes(b"bad")
        self.generate()
        self.assertEqual(path.read_bytes(), b"api")
        self.assertEqual(len(self.seen), 2)
        self.generate()
        self.assertEqual(len(self.seen), 2)

    def test_generator_without_output_is_retried(self):
        self.put("sources/TelegramApi/swift_scheme.tl", b"a = A;\n")
        with self.assertRaisesRegex(SystemExit, "SwiftTL"):
            self.generate(emit=False)
        self.assertEqual((self.generate() / "Api.swift").read_bytes(), b"api")

    def test_api_is_regenerated_when_cached_sources_are_missing_or_empty(self):
        self.put("sources/TelegramApi/swift_scheme.tl", b"a = A;\n")
        output = self.generate()
        for path in (output / "Api.swift", output):
            with self.subTest(path):
                files.remove(path)
                self.assertEqual(files.listed(self.generate()), {"Api.swift", "Api1.swift"})
        for contents in (b"", b"ap"):
            self.put("cache/api/Api.swift", contents)
            self.assertEqual((self.generate() / "Api.swift").read_bytes(), b"api")


class ToolTests(FolderTests):
    def test_marker_directory_is_reported_by_the_cli(self):
        for name in ("unfinished", "patch.stamp"):
            for arguments in ((), ("--save",)):
                with self.subTest(name=name, arguments=arguments):
                    folder = self.root / name
                    marker = self.put(f"{name}/cache/{name}/keep", b"existing data")
                    result = subprocess.run([sys.executable, "-B", stage.__file__, str(folder), *arguments],
                                            capture_output=True, text=True)
                    self.assertEqual(result.returncode, 1, result.stderr)
                    self.assertIn(f"{marker.parent} is a directory: choose another folder", result.stderr)
                    self.assertNotIn("Traceback", result.stderr)
                    self.assertEqual(marker.read_bytes(), b"existing data")

    def test_lock_directory_is_reported_before_saving(self):
        marker = self.put("engine/cache/stage.lock/marker", b"keep")
        result = subprocess.run([sys.executable, "-B", stage.__file__, str(self.root / "engine"), "--save"],
                                capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("cannot open", result.stderr)
        self.assertIn("stage.lock", result.stderr)
        self.assertNotIn("Traceback", result.stderr)
        self.assertEqual(marker.read_bytes(), b"keep")

    def test_existing_cache_file_is_rejected_without_traceback(self):
        cache = self.put("engine/cache", b"keep")
        result = subprocess.run([sys.executable, "-B", stage.__file__, str(cache.parent)],
                                capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("is not a directory: choose another folder", result.stderr)
        self.assertNotIn("Traceback", result.stderr)
        self.assertEqual(cache.read_bytes(), b"keep")

    def test_file_ancestor_is_rejected_without_traceback(self):
        parent = self.put("parent", b"existing file")
        for options in ((), ("--save",)):
            with self.subTest(options=options):
                result = subprocess.run([sys.executable, "-B", stage.__file__, str(parent / "engine"), *options],
                                        capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(f"{parent.resolve()} is not a directory: choose another folder", result.stderr)
                self.assertNotIn("Traceback", result.stderr)
        self.assertEqual(parent.read_bytes(), b"existing file")

    def test_existing_file_is_rejected_as_an_output_directory(self):
        output = self.put("out", b"existing file")
        for options in ((), ("--save",)):
            with self.subTest(options=options):
                result = subprocess.run([sys.executable, "-B", stage.__file__, *options, str(output)],
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertIn("is not a directory: choose another folder", result.stderr)
                self.assertNotIn("Traceback", result.stderr)
                self.assertEqual(output.read_bytes(), b"existing file")

    def test_invalid_engine_manifest_is_reported_without_traceback(self):
        manifest = self.put("engine/Package.swift", b"\xff")
        result = subprocess.run([sys.executable, "-B", stage.__file__, str(manifest.parent)],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 1)
        self.assertIn(f"cannot read staged engine manifest {manifest.resolve()}:", result.stderr)
        self.assertNotIn("Traceback", result.stderr)
        self.assertEqual(manifest.read_bytes(), b"\xff")
        self.assertFalse((manifest.parent / "cache").exists())

    def test_missing_checkout_is_named_with_its_command(self):
        for present, wanted in (((), "submodule update --init -- submodules/telegram-ios"), (("submodules/TelegramCore/Sources/a.swift",), "-C submodules/telegram-ios submodule update --init -- third-party/mtproto-engine")):
            for name in present:
                self.put(f"ios/{name}")
            with self.subTest(wanted), patch.object(stage, "IOS", self.root / "ios"), self.assertRaises(SystemExit) as refused:
                stage.build_engine(self.root / "base", self.root / "cache")
            self.assertIn(wanted, str(refused.exception))
            self.assertFalse((self.root / "base").exists())

    def test_missing_tool_is_named_before_any_work(self):
        with patch.object(sys, "argv", ["stage.py", str(self.root / "out")]), patch("shutil.which", side_effect=lambda name: name if name == "git" else None), self.assertRaises(SystemExit) as refused:
            stage.main()
        self.assertIn("swift is not on PATH", str(refused.exception))
        self.assertFalse((self.root / "out").exists())

    def test_incomplete_cached_generator_names_the_folder_to_replace(self):
        marker = self.put(f"flatc-{generated.FLATC}/partial", b"keep")
        with patch.object(generated, "__file__", self.root / "tools/engine/generated.py"), \
                patch("shutil.which", return_value=None), patch.object(generated, "download") as download:
            with self.assertRaises(SystemExit) as refused:
                generated.tool("flatc", self.root)
            self.assertIn(str(marker.parent), str(refused.exception))
            self.assertIn("move", str(refused.exception))
            download.assert_not_called()
        self.assertEqual(marker.read_bytes(), b"keep")

    @unittest.skipIf(sys.platform == "win32", "starts a shell script")
    def test_a_failed_version_probe_does_not_select_the_tool_on_path(self):
        program = f"#!/bin/sh\necho 'flatc version {generated.FLATC}'\n"
        broken = self.put("bin/flatc", (program + "exit 1\n").encode())
        broken.chmod(0o755)
        cached = self.put(f"flatc-{generated.FLATC}/flatc", program.encode())
        with patch.object(generated, "__file__", self.root / "tools/engine/generated.py"), \
                patch("shutil.which", return_value=str(broken)):
            self.assertEqual(generated.tool("flatc", self.root), cached)

    @unittest.skipIf(sys.platform == "win32", "starts a shell script")
    def test_downloaded_tool_is_the_program_and_not_a_folder_of_that_name(self):
        folder = f"lean-{generated.LEAN}/release"
        for name in ("include", "lib", "share", "src"):
            self.put(f"{folder}/{name}/lean/Init.lean")
        program = self.put(f"{folder}/bin/lean", f"#!/bin/sh\necho 'Lean (version {generated.LEAN}, x86_64, Release)'\n".encode())
        with patch.dict(os.environ, {"LEAN_TOOLCHAIN": ""}), patch("shutil.which", return_value=None), patch.object(Path, "home", return_value=self.root):
            self.assertEqual(generated.tool("lean", self.root), program)
            program.write_text(f"#!/bin/sh\necho 'Lean (version {generated.LEAN}-rc1, x86_64, Release)'\n")
            with self.assertRaises(SystemExit):
                generated.tool("lean", self.root)


class PublicSourcesTests(unittest.TestCase):
    def test_each_rename_checks_the_result_of_the_previous_one(self):
        absent = Mock()
        rules = [
            (("first",), re.compile("first"), "later"),
            (("first",), absent, "unused"),
            (("later",), re.compile("later"), "done"),
        ]
        self.assertEqual(stage.renamed("first", rules), "done")
        absent.sub.assert_not_called()

    def test_literal_checks_preserve_swift_matches_and_unicode_boundaries(self):
        rules = stage.COMMON_RENAMES + stage.RENAMES
        samples = [
            "import CryptoKit", "import LocalAuthentication\n", "import Security", "import Darwin", "import CoreGraphics",
            "let thread = pthread_self()", "clock_gettime_nsec_np(CLOCK_REALTIME)", "NSMutableString()", "options: .mappedRead",
            "#elseif os(macOS)\n    sound = desktopSound", "Darwin.open(path)", "éopen(path) 🐝open(path) .open(path)",
            "stat()", "statfs()", "tm()", "stat(path)", "statfs(path)", "a: stat,", "b: statfs)", "c: tm = now",
            "__darwin_ino64_t", "truncate(self.partialPath, size)", *stage.POSIX_TYPES, *stage.POSIX_ALIASES, *stage.POSIX_VALUES,
            *(name + "(fd)" for name in stage.POSIX_CALLS), "getpid()", "getuid()",
        ]
        for source in samples:
            with self.subTest(source=source):
                expected = source
                for _, pattern, replacement in rules:
                    expected = pattern.sub(replacement, expected)
                self.assertNotEqual(expected, source)
                self.assertEqual(stage.renamed(source, rules), expected)

    def test_a_writer_parameter_and_a_system_write_in_the_same_file(self):
        source = "func save(writtenBy write: @escaping (Transaction) -> Data) { let entry = write(transaction) }\nwrite(fd, bytes, count)"
        self.assertEqual(stage.renamed(source, stage.RENAMES), source.replace("write(fd", "posix_write(fd"))

    def test_a_closure_with_the_name_of_a_system_call_keeps_its_name(self):
        for source in ("signal { _ in read() |> deliverOn(queue) }", "let close = { }; close()"):
            with self.subTest(source=source):
                self.assertEqual(stage.renamed(source, stage.COMMON_RENAMES + stage.RENAMES), source)

    def test_open_files_are_listed_neither_by_the_pinned_nor_by_the_public_sources(self):
        for body in ("    for fd in 0 ..< maxFd {\n        errno = 0;\n    }\n", "    var fd: Int32 = 0\n    while fd < maxFd {\n        fd += 1\n    }\n"):
            text = f"public func printOpenFiles() {{\n{body}}}\n\nstruct FileIdentity {{\n}}\n"
            text = stage.renamed(text, stage.COMMON_RENAMES)
            self.assertEqual(text, "public func printOpenFiles() {\n}\n\nstruct FileIdentity {\n}\n")

    def test_account_list_is_saved_by_the_pinned_and_by_the_public_sources(self):
        write = "data.write(to: URL(fileURLWithPath: self.atomicStatePath), options: [.atomic])"
        saved = "(PlatformFiles.save([UInt8](data), to: URL(fileURLWithPath: self.atomicStatePath)) ? () : { throw CocoaError(.fileWriteUnknown) }())"
        for source in ("            try {}\n            self.currentAtomicStateUpdated = false\n", "            if let _ = try? {} {{\n            }} else {{\n"):
            text = source.format(write)
            text = stage.renamed(text, stage.COMMON_RENAMES)
            self.assertEqual(text, source.format(saved))


class GeneratedTests(FolderTests):
    def test_windows_missing_linker_preserves_the_previous_cache(self):
        for stale in (False, True):
            with self.subTest(stale=stale):
                cache = self.root / str(stale)
                cache.mkdir()
                if stale:
                    self.put(cache / "generated.stamp", b"old stamp")
                    self.put(cache / "generated/Core.swift", b"old output")
                before = {name: (cache / name).read_bytes() for name in files.listed(cache)}
                with patch("platform.system", return_value="Windows"), patch("shutil.which", return_value=None) as which, \
                        patch.object(generated, "flat_serialization") as flat, patch.object(generated, "SyncCore") as lean:
                    with self.assertRaisesRegex(SystemExit, "link.exe is not on PATH.*Developer PowerShell"):
                        generated.generated_sources(self.root, cache)
                    which.assert_called_once_with("link.exe")
                    flat.assert_not_called()
                    lean.assert_not_called()
                self.assertEqual({name: (cache / name).read_bytes() for name in files.listed(cache)}, before)

    def test_windows_checks_the_linker_only_when_lean_is_stale(self):
        cache = self.root / "cache"
        cache.mkdir()
        model = self.put("submodules/TelegramCore/FlatSerialization/Models/Model.fbs", b"flat")
        source = self.put("submodules/TelegramCore/SyncCore/Core.lean", b"lean")

        def flat(models, cache, output, *, jobs=None):
            (output / "Model_generated.swift").write_bytes(model.read_bytes())

        with patch("platform.system", return_value="Windows"), patch("shutil.which", return_value="link.exe") as which, \
                patch.object(generated, "flat_serialization", side_effect=flat) as flatc, patch.object(generated, "SyncCore") as lean:
            lean.return_value.generate.side_effect = lambda output: (output / "Core.swift").write_bytes(source.read_bytes())
            output = generated.generated_sources(self.root, cache)
            which.assert_called_once_with("link.exe")
            which.reset_mock()
            which.return_value = None
            generated.generated_sources(self.root, cache)
            model.write_bytes(b"new flat")
            generated.generated_sources(self.root, cache)
            which.assert_not_called()
            self.assertEqual((flatc.call_count, lean.call_count), (2, 1))
            for both in (False, True):
                with self.subTest(both=both):
                    source.write_bytes(b"new lean")
                    if both:
                        model.write_bytes(b"another flat")
                    before = {name: (cache / name).read_bytes() for name in files.listed(cache)}
                    flatc.reset_mock()
                    lean.reset_mock()
                    with self.assertRaisesRegex(SystemExit, "link.exe is not on PATH"):
                        generated.generated_sources(self.root, cache)
                    flatc.assert_not_called()
                    lean.assert_not_called()
                    self.assertEqual({name: (cache / name).read_bytes() for name in files.listed(cache)}, before)

    def test_windows_flat_only_never_needs_the_linker(self):
        cache = self.root / "cache"
        cache.mkdir()
        model = self.put("submodules/TelegramCore/FlatSerialization/Models/Model.fbs", b"flat")

        def flat(models, cache, output, *, jobs=None):
            (output / "Model_generated.swift").write_bytes(model.read_bytes())

        with patch("platform.system", return_value="Windows"), patch("shutil.which", side_effect=AssertionError("linker lookup")), \
                patch.object(generated, "flat_serialization", side_effect=flat) as flatc, patch.object(generated, "SyncCore", side_effect=AssertionError("Lean generation")):
            output = generated.generated_sources(self.root, cache, flat_only=True)
            generated.generated_sources(self.root, cache, flat_only=True)
            flatc.assert_called_once()
            model.write_bytes(b"new flat")
            stamp = (cache / "generated.stamp").read_bytes()
            with patch.object(generated, "flat_serialization", side_effect=SystemExit("failed")), self.assertRaisesRegex(SystemExit, "failed"):
                generated.generated_sources(self.root, cache, flat_only=True)
            self.assertEqual((cache / "generated.stamp").read_bytes(), stamp)
            self.assertEqual((output / "FlatSerialization/Model_generated.swift").read_bytes(), b"flat")
            generated.generated_sources(self.root, cache, flat_only=True)
            self.assertEqual((output / "FlatSerialization/Model_generated.swift").read_bytes(), b"new flat")

    def test_other_systems_do_not_check_for_the_windows_linker(self):
        for system in ("Linux", "Darwin"):
            with self.subTest(system=system):
                cache = self.root / system
                cache.mkdir()
                with patch("platform.system", return_value=system), patch("shutil.which", side_effect=AssertionError("linker lookup")), \
                        patch.object(generated, "flat_serialization") as flat, patch.object(generated, "SyncCore") as lean:
                    generated.generated_sources(self.root, cache)
                    flat.assert_called_once()
                    lean.assert_called_once()

    def test_windows_prepared_lean_skips_linker_until_invalidated(self):
        ios = self.root / "submodules/telegram-ios"
        source, core, swift, index, stamp = self.prepare_lean(ios)
        cache = self.root / "cache"
        cache.mkdir()
        with patch.object(stage, "REPO", self.root), patch.object(stage, "IOS", ios), patch.object(stage, "SUB", ios / "submodules"), \
                patch("platform.system", return_value="Windows"), patch("shutil.which", return_value=None) as which, \
                patch.object(generated, "flat_serialization") as flat, patch.object(generated, "SyncCore") as lean:
            stage.copy_generated(self.root / "base", cache)
            which.assert_not_called()
            lean.assert_not_called()
            for missing in (False, True):
                with self.subTest(missing=missing):
                    if missing:
                        stamp.unlink()
                    else:
                        core.write_bytes(b"changed")
                    flat.reset_mock()
                    before = {name: (cache / name).read_bytes() for name in files.listed(cache)}
                    with self.assertRaisesRegex(SystemExit, "link.exe is not on PATH"):
                        stage.copy_generated(self.root / "base", cache)
                    flat.assert_not_called()
                    lean.assert_not_called()
                    self.assertEqual({name: (cache / name).read_bytes() for name in files.listed(cache)}, before)

    def prepare_lean(self, ios):
        self.git("init", "-q")
        sub = ios / "submodules"
        package = sub / "TelegramCore/SyncCore"
        script = self.put("scripts/prepare-lean-sync-core.py", b"prepare")
        driver = self.put("submodules/telegram-ios/build-system/lean/lean_build.py", b"driver")
        exports = self.put("submodules/telegram-ios/third-party/lean-runtime/runtime_lean_exports.txt", b"exports")
        ignored = self.put(package / ".gitignore", b"SwiftPMGenerated/\n.swiftpm-work/\n")
        source = self.put(package / "Core.lean", b"old")
        core = self.put(package / "SwiftPMGenerated/src/core.c", b"core")
        other = self.put(core.parent / "other.c", b"other")
        swift = self.put(sub / "TelegramCore/Sources/State/Core/SwiftPMGenerated/SyncCoreBindings.swift", b"core swift")
        index = self.put(sub / "Postbox/Sources/SwiftPMGenerated/SyncIndexBindings.swift", b"index swift")

        def digest(path):
            return hashlib.sha256(path.read_bytes()).hexdigest()

        inputs = {"lean": f"Lean (version {generated.LEAN}, Release)", "toolchain": "/offline",
                  "package": {path.name: digest(path) for path in (source, ignored)}, "driver": {driver.name: digest(driver)},
                  "preparation": digest(script), "runtimeExports": digest(exports)}
        outputs = {path.relative_to(sub).as_posix(): digest(path) for path in (core, other, swift, index)}
        stamp = self.put(".build/lean-sync-core-generation/state.json", json.dumps({"inputs": inputs, "outputs": outputs}).encode())
        return source, core, swift, index, stamp

    def test_prepared_lean_is_reused_only_as_a_complete_matching_set(self):
        ios = self.root / "submodules/telegram-ios"
        sub = ios / "submodules"
        source, core, swift, index, stamp = self.prepare_lean(ios)
        script = self.root / "scripts/prepare-lean-sync-core.py"
        base, cache = self.root / "base", self.root / "cache"
        cache.mkdir()

        def generate(output):
            for name in ("SyncCore/src/core.c", "TelegramCore/SyncCoreBindings.swift", "Postbox/SyncIndexBindings.swift"):
                self.put(output / name, source.read_bytes())

        def check(expected):
            stage.copy_generated(base, cache, jobs=2)
            staged = ("LeanSyncCoreC/src/core.c", "TelegramCore/State/Core/SwiftPMGenerated/SyncCoreBindings.swift",
                      "Postbox/SwiftPMGenerated/SyncIndexBindings.swift")
            self.assertEqual([(base / "Sources" / name).read_bytes() for name in staged], expected)

        with patch.object(stage, "REPO", self.root), patch.object(stage, "IOS", ios), patch.object(stage, "SUB", sub), \
                patch("shutil.which", return_value="link.exe"), patch.object(generated, "flat_serialization"), patch.object(generated, "SyncCore") as lean, patch.object(generated, "tool", side_effect=AssertionError):
            lean.return_value.generate.side_effect = generate
            prepared = [path.read_bytes() for path in (core, swift, index)]
            check(prepared)
            lean.assert_not_called()
            for path, change in ((core, None), (swift, b"wrong"), (index, b""), (stamp, None), (stamp, b"{"), (stamp, b"[]"), (script, b"changed")):
                with self.subTest(path=path, change=change):
                    original = path.read_bytes()
                    if change is None:
                        path.unlink()
                    else:
                        path.write_bytes(change)
                    check([b"old"] * 3)
                    path.write_bytes(original)
            self.assertEqual(lean.call_count, 1)
            self.assertEqual(lean.call_args.kwargs, {"jobs": 2})
            self.put(source.parent / ".swiftpm-work/work", b"new")
            check(prepared)
            self.assertEqual(lean.call_count, 1)
            added = self.put(source.parent / "Added.lean", b"new")
            check([b"old"] * 3)
            added.unlink()
            source.write_bytes(b"new")
            check([b"new"] * 3)
            self.assertEqual(lean.call_count, 3)

    def test_lean_tool_finds_the_preparation_cache_without_path(self):
        with patch.dict(os.environ, {"LEAN_TOOLCHAIN": ""}), patch("shutil.which", return_value=None), patch.object(Path, "home", return_value=self.root), \
                patch("platform.system", return_value="Darwin"), patch("platform.machine", return_value="arm64"), patch.object(generated, "EXE", ""):
            lean = self.root / f"Library/Caches/TelegramBuild/Lean/lean-{generated.LEAN}-darwin_aarch64/bin/lean"
            with patch.object(generated, "version", side_effect=lambda path: generated.LEAN if path == lean else None):
                self.assertEqual(generated.tool("lean", self.root), lean)

    @unittest.skipUnless(platform.system() == "Darwin" and platform.machine() == "arm64", "uses scripts/flatc")
    def test_prepared_flat_sources_match_clean_generation_after_model_changes(self):
        prepare = runpy.run_path(str(stage.REPO / "scripts/prepare-flat-serialization.py"))["prepare"]
        ios = self.root / "submodules/telegram-ios"
        sub = ios / "submodules"
        self.prepare_lean(ios)
        (self.root / "scripts/flatc").symlink_to(stage.REPO / "scripts/flatc")
        flat = sub / "TelegramCore/FlatSerialization"
        models = flat / "Models"
        models.mkdir(parents=True)
        first = models / "First.fbs"
        first.write_text("table First { value:int (id: 0); }")
        cache, base = self.root / "cache", self.root / "base"
        cache.mkdir()

        def contents(folder):
            return {path.name: path.read_bytes() for path in folder.glob("*.swift")}

        def compare():
            stage.copy_generated(base, cache)
            prepare(self.root)
            self.assertEqual(contents(base / "Sources/FlatSerialization"), contents(flat / "Sources"))

        prepare(self.root)
        with patch.object(stage, "REPO", self.root), patch.object(stage, "IOS", ios), patch.object(stage, "SUB", sub), \
                patch.object(generated, "SyncCore", side_effect=AssertionError), patch("shutil.which", return_value=None):
            listing = files.git(sub / "TelegramCore/SyncCore", "ls-files", "-z", "--cached", "--others", "--exclude-standard")
            with patch.object(generated, "git", return_value=listing), patch.object(generated, "tool", side_effect=AssertionError), patch.object(subprocess, "run", side_effect=AssertionError):
                compare()
            (self.root / ".build/flat-serialization.stamp").unlink()
            compare()
            (flat / "Sources/First_generated.swift").write_bytes(b"bad")
            compare()
            first.write_text("table First { value:long (id: 0); }")
            compare()
            second = models / "Second.fbs"
            second.write_text("table Second { other:int (id: 0); }")
            compare()
            second.rename(models / "Other.fbs")
            compare()
            first.unlink()
            compare()
            previous = contents(base / "Sources/FlatSerialization")
            first.write_text("invalid")
            with self.assertRaises(SystemExit):
                stage.copy_generated(base, cache)
            self.assertEqual(contents(base / "Sources/FlatSerialization"), previous)
            first.unlink()
            (self.root / "scripts/flatc").unlink()
            with self.assertRaises(FileNotFoundError):
                prepare(self.root)

    def test_missing_outputs_invalidate_the_generated_sources_cache(self):
        cache = self.root / "cache"
        cache.mkdir()
        names = ("SyncCore/src/Core.c", "SyncCore/src/Other.c", "SyncCore/include/Core.h", "TelegramCore/SyncCoreBindings.swift", "Postbox/SyncIndexBindings.swift")

        def generate(output):
            for name in names:
                (output / name).parent.mkdir(parents=True, exist_ok=True)
                (output / name).write_bytes(b"core")

        def flat(models, cache, output, *, jobs=None):
            (output / "Model_generated.swift").write_bytes(b"flat")

        with patch("shutil.which", return_value="link.exe"), patch.object(generated, "flat_serialization", flat), patch.object(generated, "SyncCore") as core:
            core.return_value.generate.side_effect = generate
            output = generated.generated_sources(self.root, cache)
            generated.generated_sources(self.root, cache)
            core.assert_called_once()
            expected = {*names, "FlatSerialization/Model_generated.swift"}
            for name in ("FlatSerialization", *names, "."):
                with self.subTest(name):
                    files.remove(output / name)
                    generated.generated_sources(self.root, cache)
                    self.assertEqual(files.listed(output), expected)
            for name in sorted(expected):
                with self.subTest(empty=name):
                    self.put(f"cache/generated/{name}")
                    generated.generated_sources(self.root, cache)
                    self.assertTrue((output / name).read_bytes())

    def test_flat_and_lean_sources_are_reused_independently(self):
        cache = self.root / "cache"
        cache.mkdir()
        model = self.put("submodules/TelegramCore/FlatSerialization/Models/Model.fbs", b"one")
        lean = self.put("submodules/TelegramCore/SyncCore/Core.lean", b"two")

        def flat(models, cache, output, *, jobs=None):
            (output / "Model_generated.swift").write_bytes(model.read_bytes())

        def generate(output):
            (output / "Core.swift").write_bytes(lean.read_bytes())

        with patch("shutil.which", return_value="link.exe"), patch.object(generated, "flat_serialization", side_effect=flat) as flatc, patch.object(generated, "SyncCore") as core:
            core.return_value.generate.side_effect = generate
            output = generated.generated_sources(self.root, cache)
            swift = output / "FlatSerialization/Model_generated.swift"
            model.write_bytes(b"new")
            generated.generated_sources(self.root, cache)
            self.assertEqual(swift.read_bytes(), b"new")
            self.assertEqual((flatc.call_count, core.call_count), (2, 1))
            lean.write_bytes(b"too")
            generated.generated_sources(self.root, cache)
            self.assertEqual((output / "Core.swift").read_bytes(), b"too")
            self.assertEqual((flatc.call_count, core.call_count), (2, 2))
            swift.write_bytes(b"bad")
            generated.generated_sources(self.root, cache)
            self.assertEqual(swift.read_bytes(), b"new")
            self.assertEqual((flatc.call_count, core.call_count), (3, 2))
            extra = self.put("cache/generated/FlatSerialization/Old.swift")
            generated.generated_sources(self.root, cache)
            self.assertFalse(extra.exists())
            self.assertEqual((flatc.call_count, core.call_count), (4, 2))
            model.write_bytes(b"last")
            with patch.object(generated, "flat_serialization", side_effect=SystemExit("failed")), self.assertRaises(SystemExit):
                generated.generated_sources(self.root, cache, flat_only=True)
            self.assertEqual(swift.read_bytes(), b"new")
            generated.generated_sources(self.root, cache, flat_only=True)
            self.assertEqual(swift.read_bytes(), b"last")
            generated.generated_sources(self.root, cache)
            self.assertEqual((flatc.call_count, core.call_count), (5, 2))

    def test_only_the_runtime_exports_affect_lean_generation(self):
        cache = self.root / "cache"
        cache.mkdir()
        runtime = self.root / "third-party/lean-runtime"
        exports = self.put(runtime / "runtime_lean_exports.txt", b"one\ntwo\n")
        source = self.put(runtime / "lean/runtime/alloc.cpp", b"old")
        driver = self.put("build-system/lean/lean_build.py", b"old")

        def generate(output):
            (output / "Core.c").write_bytes(files.unix_newlines(exports.read_bytes()))

        with patch("shutil.which", return_value="link.exe"), patch.object(generated, "flat_serialization") as flat, patch.object(generated, "SyncCore") as core:
            core.return_value.generate.side_effect = generate
            output = generated.generated_sources(self.root, cache)
            source.write_bytes(b"new")
            self.put(runtime / "mimalloc/lean_static.cpp", b"added")
            exports.write_bytes(b"one\r\ntwo\r\n")
            generated.generated_sources(self.root, cache)
            core.assert_called_once()
            for roots in (b"one\nnew\n", b"one\n", b""):
                exports.write_bytes(roots)
                generated.generated_sources(self.root, cache)
                self.assertEqual((output / "Core.c").read_bytes(), roots)
            driver.write_bytes(b"new")
            generated.generated_sources(self.root, cache)
            self.assertEqual(core.call_count, 5)
            exports.unlink()
            with self.assertRaises(FileNotFoundError):
                generated.generated_sources(self.root, cache)
            flat.assert_called_once()

    def test_failed_generation_does_not_publish_partial_results_or_a_stamp(self):
        cache = self.root / "cache"
        cache.mkdir()
        stamp = self.put("cache/generated.stamp", b"0" * 64)
        previous = self.put("cache/generated/FlatSerialization/Old.swift", b"old")

        def flat(models, cache, output, *, jobs=None):
            (output / "New.swift").write_bytes(b"new")

        with patch("shutil.which", return_value="link.exe"), patch.object(generated, "flat_serialization", flat), patch.object(generated, "SyncCore") as core:
            core.return_value.generate.side_effect = SystemExit("failed")
            with self.assertRaises(SystemExit):
                generated.generated_sources(self.root, cache)
            self.assertFalse(stamp.exists())
            self.assertEqual(files.listed(cache / "generated"), {"FlatSerialization/Old.swift"})
            self.assertEqual(previous.read_bytes(), b"old")

    def test_generation_job_limit_reaches_flatc_and_lean(self):
        cache = self.root / "cache"
        cache.mkdir()
        def flat(models, cache, output, *, jobs=None):
            self.assertEqual(jobs, 2)
            (output / "Model_generated.swift").write_bytes(b"flat")
        def lean(output):
            (output / "Core.swift").write_bytes(b"core")
        with patch("shutil.which", return_value="link.exe"), patch.object(generated, "flat_serialization", flat), patch.object(generated, "SyncCore") as core:
            core.return_value.generate.side_effect = lean
            generated.generated_sources(self.root, cache, jobs=2)
            self.assertEqual(core.call_args.kwargs, {"jobs": 2})

    def test_flat_serialization_lists_models_once(self):
        models, output = self.root / "models", self.root / "output"
        output.mkdir()
        first = self.put("models/First.fbs", b"table First {}")
        second = self.put("models/Second.fbs", b"table Second {}")
        glob = Path.glob
        calls = []

        def record(path, pattern, *args, **kwargs):
            if path == models and pattern == "*.fbs":
                calls.append(pattern)
            return glob(path, pattern, *args, **kwargs)

        def fake_flatc(command, **kwargs):
            for name in ("First_generated.swift", "Second_generated.swift"):
                (output / name).write_bytes(b"swift")
            return subprocess.CompletedProcess(command, 0)

        with patch.object(generated, "tool", return_value=self.root / "flatc"), \
                patch.object(Path, "glob", record), \
                patch.object(subprocess, "run", side_effect=fake_flatc) as run:
            generated.flat_serialization(models, self.root / "cache", output)
        self.assertEqual(calls, ["*.fbs"])
        self.assertEqual(run.call_args.args[0][-2:], [str(first), str(second)])

    def test_sync_core_reuses_only_matching_standard_modules(self):
        cache = self.root / "cache"
        cache.mkdir()
        package = Path("submodules/TelegramCore/SyncCore")
        source = self.put(package / "SyncCore/Smoke.lean", b"one")
        self.put(package / "BUILD", b'name = "SyncCoreLean", srcs = ["SyncCore/Smoke.lean"]\nname = "BindingsLean", srcs = []')
        self.put(package / "Host/lean_sync_core_host.c")
        self.put(package / "Host/lean_sync_core_host.h")
        generator = self.put("generated.py", Path(generated.__file__).read_bytes())
        driver = self.put("build-system/lean/lean_build.py", b"driver")
        sysroot = self.root / "sysroot"
        lean = self.put(sysroot / "bin" / f"lean{generated.EXE}", b"lean")
        shared = self.put(sysroot / "lib/lean/libleanshared.so", b"library")
        library = ["Init", "Std.Map"]
        for module in library:
            relative = module.replace(".", "/")
            src = self.put(sysroot / f"src/lean/{relative}.lean", b"source")
            olean = self.put(sysroot / f"lib/lean/{relative}.olean", b"olean")

        def run(core, *args, **options):
            if "--print-prefix" in args:
                return str(sysroot)
            if "closure" in args:
                return " ".join(library)
            if "compile-module" in args and "--c" in args:
                args[args.index("--c") + 1].write_bytes(source.read_bytes())
            if "stdlib-module" in args:
                args[args.index("--c") + 1].write_bytes(b"standard\r\n")
            if "--out-list" in args:
                args[args.index("--out-c") + 1].write_bytes(source.read_bytes())

        def bind(core, name, *spec):
            (core.work / "gen" / f"{name}Bindings.swift").write_bytes(source.read_bytes())

        def generate():
            return generated.generated_sources(self.root, cache, jobs=1) / "SyncCore/src"

        def assert_recompiled():
            runner.reset_mock()
            generate()
            self.assertTrue(any("stdlib-module" in call.args for call in runner.call_args_list))
            self.assertEqual(standard.read_bytes(), b"standard\n")

        with patch.object(generated, "__file__", str(generator)), patch.object(generated, "tool", return_value=lean), \
                patch.object(generated, "flat_serialization"), \
                patch.object(generated.SyncCore, "run", autospec=True, side_effect=run) as runner, \
                patch.object(generated.SyncCore, "bind", bind), patch("shutil.which", return_value="link.exe"):
            output = generate()
            standard = output / "Std.Map.c"
            self.assertEqual(standard.read_bytes(), b"standard\n")
            runner.reset_mock()
            source.write_bytes(b"two")
            generate()
            for command in ("closure", "compile-module"):
                self.assertTrue(any(command in call.args for call in runner.call_args_list))
            self.assertFalse(any("stdlib-module" in call.args for call in runner.call_args_list))
            self.assertEqual((output / "lean_sync_core_stdlib_init.c").read_bytes(), b"two")
            for changed in (generator, driver, standard, lean, shared, src, olean, cache / "stdlib.stamp"):
                with self.subTest(path=changed):
                    changed.write_bytes(b"x" * changed.stat().st_size)
                    if changed in (lean, shared, src, olean, cache / "stdlib.stamp"):
                        source.write_bytes(source.read_bytes() + b"!")
                    assert_recompiled()
            standard.unlink()
            with patch.object(generated.SyncCore, "standard", side_effect=SystemExit("failed")):
                with self.assertRaisesRegex(SystemExit, "failed"):
                    generate()
            self.assertFalse((cache / "stdlib.stamp").exists())
            generate()
            self.assertEqual(standard.read_bytes(), b"standard\n")
            if sys.platform != "win32":
                other = standard.rename(self.root / "copy.c")
                standard.symlink_to(other)
                source.write_bytes(b"link")
                assert_recompiled()
                self.assertFalse(standard.is_symlink())
                self.assertEqual(other.read_bytes(), b"standard\n")
            library.pop()
            source.write_bytes(b"three")
            generate()
            self.assertFalse(standard.exists())

    def test_lean_standard_library_uses_the_explicit_job_pool(self):
        core = object.__new__(generated.SyncCore)
        core.jobs = 2
        core.cache = self.root
        core.package, core.work = self.root / "package", self.root / "work"
        core.exports, core.sysroot, core.lean = self.root / "exports", self.root / "sysroot", self.root / "lean"
        self.put("package/BUILD", b'name = "SyncCoreLean", srcs = []\nname = "BindingsLean", srcs = []\n')
        self.put("package/Host/lean_sync_core_host.c")
        self.put("package/Host/lean_sync_core_host.h")
        for folder in ("c", "gen", "stdlib"):
            (core.work / folder).mkdir(parents=True)
        def bind(name, *spec):
            self.put(f"work/gen/{name}Bindings.swift", b"binding")
        def standard(name):
            self.put(f"work/stdlib/{name}.c", b"stdlib")
        with patch.object(core, "drive", return_value="One Two Three Four"), patch.object(core, "compile"), \
                patch.object(core, "bind", side_effect=bind), patch.object(core, "standard", side_effect=standard) as worker, \
                patch.object(core, "run"), patch.object(generated, "ThreadPoolExecutor", wraps=generated.ThreadPoolExecutor) as pool:
            core.generate(self.root / "output")
            pool.assert_called_once_with(2)
            self.assertEqual(worker.call_count, 4)

    def test_generated_cache_rejects_same_size_modified_output(self):
        cache = self.root / "cache"
        cache.mkdir()

        def flat(models, cache, output, *, jobs=None):
            (output / "Model_generated.swift").write_bytes(b"flat")

        def generate(output):
            (output / "Core.swift").write_bytes(b"core")

        with patch("shutil.which", return_value="link.exe"), patch.object(generated, "flat_serialization", flat), patch.object(generated, "SyncCore") as core:
            core.return_value.generate.side_effect = generate
            output = generated.generated_sources(self.root, cache)
            path = output / "Core.swift"
            path.write_bytes(b"bad!")
            generated.generated_sources(self.root, cache)
            self.assertEqual(path.read_bytes(), b"core")
            self.assertEqual(core.call_count, 2)
            generated.generated_sources(self.root, cache)
            self.assertEqual(core.call_count, 2)

    def test_inputs_are_the_same_with_either_newline(self):
        self.put("unix/a.lean", b"a\nb\n")
        self.put("windows/a.lean", b"a\r\nb\r\n")
        self.assertEqual(generated.fingerprint(self.root / "unix"), generated.fingerprint(self.root / "windows"))
        self.put("windows/a.lean", b"a\r\nc\r\n")
        self.assertNotEqual(generated.fingerprint(self.root / "unix"), generated.fingerprint(self.root / "windows"))

    def test_download_with_another_checksum_is_refused(self):
        for host in ("Windows", "Linux-x86_64"):
            system, _, machine = host.partition("-")
            address = self.put("archive.zip", b"changed").as_uri()
            with patch.dict(generated.DOWNLOADS["flatc"], {host: (address, "0" * 64)}), patch("platform.system", return_value=system), patch("platform.machine", return_value=machine or "AMD64"):
                with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as refused:
                    generated.download("flatc", self.root / "cache")
                self.assertIn("checksum", str(refused.exception))
                self.assertEqual(files.listed(self.root / "cache"), set())

    @unittest.skipIf(sys.platform == "win32", "starts a shell script")
    def test_flatc_is_compiled_where_it_has_no_release(self):
        names = ["src/flatc.cpp", "src/flathash.cpp", "grpc/src/compiler/swift_generator.cc", "include/codegen/python.cc"]
        archive = self.root / "v.zip"
        with zipfile.ZipFile(archive, "w") as contents:
            for name in names:
                contents.writestr(f"flatbuffers-{generated.FLATC}/{name}", "")
        compiler = self.put("bin/clang++", b"""#!/bin/sh
echo "$@" >> "$0.log"
for last; do :; done
printf '#!/bin/sh\necho flatc version %s\n' "$FLATC" > "$last"
""")
        compiler.chmod(0o755)
        host = {"Linux-aarch64": (archive.as_uri(), hashlib.sha256(archive.read_bytes()).hexdigest())}
        with patch.dict(generated.DOWNLOADS["flatc"], host), patch("platform.system", return_value="Linux"), patch("platform.machine", return_value="aarch64"):
            with patch.dict(os.environ, {"FLATC": generated.FLATC}), patch("shutil.which", side_effect=lambda name: str(compiler) if name == "clang++" else None), contextlib.redirect_stderr(io.StringIO()):
                with patch.object(generated, "ThreadPoolExecutor", wraps=generated.ThreadPoolExecutor) as pool:
                    self.assertEqual(generated.tool("flatc", self.root / "cache", jobs=2).name, "flatc")
                    pool.assert_called_once_with(2)
        commands = (self.root / "bin/clang++.log").read_text().splitlines()
        self.assertEqual(len(commands), len(names))
        self.assertFalse([command for command in commands if "flathash" in command])
        self.assertEqual(files.listed(self.root / "cache"), {f"flatc-{generated.FLATC}/flatc"})

    def test_download_that_stalls_or_has_no_server_is_named(self):
        with socket.socket() as server:
            server.bind(("127.0.0.1", 0))
            address = f"http://127.0.0.1:{server.getsockname()[1]}/flatc.zip"
            for listening in (False, True):
                if listening:
                    server.listen()
                with self.subTest(listening=listening), patch.dict(generated.DOWNLOADS["flatc"], {"Windows": (address, "0" * 64)}), patch("platform.system", return_value="Windows"):
                    with patch.object(generated, "LONGEST_PAUSE", 0.5), contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as refused:
                        generated.download("flatc", self.root / "cache")
                    self.assertIn(f"{address} could not be downloaded", str(refused.exception))
                    self.assertIn("on PATH", str(refused.exception))
                    self.assertEqual(files.listed(self.root / "cache"), set())

    def test_interrupted_generator_download_resumes_only_at_the_requested_byte(self):
        archive = io.BytesIO()
        with zipfile.ZipFile(archive, "w") as contents:
            contents.writestr("flatc", b"compiler")
        data = archive.getvalue()
        requests = []

        class Interrupted(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                offset = self.headers.get("Range")
                requests.append(offset)
                self.send_response(status if offset else 200)
                self.send_header("Accept-Ranges", "bytes")
                self.send_header("Content-Length", str(len(data) - (7 if offset else 0)))
                if offset:
                    self.send_header("Content-Range", f"bytes {start}-{len(data) - 1}/{len(data)}")
                self.end_headers()
                self.wfile.write(data[7:] if offset else data[:7])

            def log_message(self, *_):
                pass

        with http.server.HTTPServer(("127.0.0.1", 0), Interrupted) as server:
            worker = threading.Thread(target=server.serve_forever)
            worker.start()
            try:
                address = f"http://127.0.0.1:{server.server_port}/flatc.zip"
                host = {"Linux-x86_64": (address, hashlib.sha256(data).hexdigest())}
                cache = self.root / "cache"
                for status, start in ((200, 7), (206, 6), (206, 7)):
                    requests.clear()
                    with self.subTest(status=status, start=start), patch.dict(generated.DOWNLOADS["flatc"], host), \
                            patch("platform.system", return_value="Linux"), patch("platform.machine", return_value="x86_64"), contextlib.redirect_stderr(io.StringIO()):
                        if status == 206 and start == 7:
                            generated.download("flatc", cache)
                            self.assertEqual((cache / f"flatc-{generated.FLATC}/flatc").read_bytes(), b"compiler")
                        else:
                            with self.assertRaisesRegex(SystemExit, "did not resume at byte 7"):
                                generated.download("flatc", cache)
                            self.assertEqual(files.listed(cache), set())
                        self.assertEqual(requests, [None, "bytes=7-"])
            finally:
                server.shutdown()
                worker.join()

    def test_read_timeout_resumes_after_written_blocks(self):
        import hashlib
        from unittest.mock import MagicMock
        first, second = MagicMock(), MagicMock()
        first.__enter__.return_value = first
        first.length = 6
        first.headers = {"Accept-Ranges": "bytes"}
        first.read.side_effect = [b"abc", TimeoutError("stalled")]
        second.__enter__.return_value = second
        second.status = 206
        second.headers = {"Content-Range": "bytes 3-5/6"}
        second.read.side_effect = [b"def", b""]
        target, digest = io.BytesIO(), hashlib.sha256()
        with patch.object(generated.urllib.request, "urlopen", side_effect=[first, second]) as opened:
            generated.download_archive("https://example.invalid/tool", target, digest)
        self.assertEqual(opened.call_args.args[0].get_header("Range"), "bytes=3-")
        self.assertEqual(target.getvalue(), b"abcdef")
        self.assertEqual(digest.digest(), hashlib.sha256(b"abcdef").digest())

    def test_short_download_reports_interruption_before_checksum_check(self):
        class ShortResponse(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(200)
                self.send_header("Content-Length", "14")
                self.end_headers()
                self.wfile.write(b"partial")

            def log_message(self, *_):
                pass

        with http.server.HTTPServer(("127.0.0.1", 0), ShortResponse) as server:
            server.timeout = 2
            worker = threading.Thread(target=server.handle_request)
            worker.start()
            try:
                address = f"http://127.0.0.1:{server.server_port}/flatc.zip"
                with patch.dict(generated.DOWNLOADS["flatc"], {"Windows": (address, "0" * 64)}), patch("platform.system", return_value="Windows"):
                    with contextlib.redirect_stderr(io.StringIO()), self.assertRaisesRegex(SystemExit, "7 bytes still expected") as refused:
                        generated.download("flatc", self.root / "cache")
                self.assertIn("Run the command again", str(refused.exception))
                self.assertEqual(files.listed(self.root / "cache"), set())
            finally:
                worker.join()

    def test_missing_download_names_the_tool(self):
        with patch("platform.system", return_value="Darwin"), self.assertRaises(SystemExit) as refused:
            generated.download("lean", self.root)
        self.assertIn("put it on PATH", str(refused.exception))


if __name__ == "__main__":
    unittest.main()
